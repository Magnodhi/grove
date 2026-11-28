package main

import (
	"context"
	"encoding/json"
	"maps"
	"os"
	"os/exec"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// PRRef is the PR a sidebar row shows for its branch.
type PRRef struct {
	Number int    `json:"number"`
	State  string `json:"state"` // "draft" | "open" | "approved" | "changes" | "merged"
	URL    string `json:"url"`
	// HeadOID is the commit the PR's branch was at: for a merged PR, what it
	// merged. Not sent to the frontend.
	HeadOID string `json:"-"`
}

// RowStatus is what a sidebar row shows about its worktree beside the branch.
type RowStatus struct {
	Dir    string `json:"dir"`    // the worktree, its key
	Dirty  int    `json:"dirty"`  // uncommitted files, untracked included
	Ahead  int    `json:"ahead"`  // commits not pushed
	Behind int    `json:"behind"` // commits on Base the worktree doesn't have
	Base   string `json:"base"`   // what Behind counts against
	PR     *PRRef `json:"pr"`
}

// remoteTimeout bounds a fetch or gh call, so a dead network or a prompt
// never wedges the refresher.
var remoteTimeout = 20 * time.Second // a var so tests can shorten it

// localStatus counts dir's uncommitted files and how far its branch is from
// where it should be. Local git only: Behind is as fresh as the last fetch.
func localStatus(dir, branch, base string) RowStatus {
	s := RowStatus{Dirty: len(gitLines(dir, "--no-optional-locks", "status", "--porcelain")), Base: base}
	if branch == "" {
		return s
	}
	if onBase(branch, base) {
		// The base branch's own worktree: compare it with its upstream.
		up := upstreamName(dir)
		if up == "" {
			return s
		}
		s.Base, s.Ahead, s.Behind = up, count(dir, up+"..HEAD"), count(dir, "HEAD.."+up)
		return s
	}
	if up := ownUpstream(dir, branch); up != "" {
		s.Ahead = count(dir, up+"..HEAD")
	} else {
		s.Ahead = count(dir, base+"..HEAD") // never pushed: all of it
	}
	s.Behind = count(dir, "HEAD.."+base)
	return s
}

// onBase reports whether branch is base's branch: "main" for "origin/main".
func onBase(branch, base string) bool {
	_, name, ok := strings.Cut(base, "/")
	if !ok {
		name = base
	}
	return branch == name
}

// parsePRList reads prList's JSON into the PR each branch shows: an open one
// over a merged one, else the newest. A closed one is no PR.
// Known limitation: a reused branch name shows its old merged PR; compare headRefOid if that bites.
func parsePRList(out []byte) map[string]PRRef {
	var prs []struct {
		Number         int
		HeadRefName    string
		State          string
		IsDraft        bool
		ReviewDecision string
		URL            string
		HeadRefOid     string
	}
	m := map[string]PRRef{}
	if json.Unmarshal(out, &prs) != nil {
		return m
	}
	for _, p := range prs {
		r := PRRef{Number: p.Number, URL: p.URL, HeadOID: p.HeadRefOid}
		switch {
		case p.State == "MERGED":
			r.State = "merged"
		case p.State != "OPEN":
			continue
		case p.IsDraft:
			r.State = "draft"
		case p.ReviewDecision == "APPROVED":
			r.State = "approved"
		case p.ReviewDecision == "CHANGES_REQUESTED":
			r.State = "changes"
		default:
			r.State = "open"
		}
		if cur, ok := m[p.HeadRefName]; ok {
			curOpen, newOpen := cur.State != "merged", r.State != "merged"
			if curOpen && !newOpen || curOpen == newOpen && cur.Number > r.Number {
				continue
			}
		}
		m[p.HeadRefName] = r
	}
	return m
}

// prList asks gh for the repo's PRs. A var so tests stand in for gh.
// ponytail: newest 200 PRs; an older open PR loses its badge.
var prList = func(repoPath string) ([]byte, error) {
	return remote(repoPath, "gh", "pr", "list", "--state", "all", "--limit", "200",
		"--json", "number,headRefName,headRefOid,state,isDraft,reviewDecision,url")
}

// fetchRemote fetches the remote base lives on, so Behind can see new commits.
// A local base has nothing to fetch.
func fetchRemote(repoPath, base string) error {
	name, _, ok := strings.Cut(base, "/")
	if !ok {
		return nil
	}
	_, err := remote(repoPath, "git", "fetch", "--quiet", name)
	return err
}

// remote runs a networked command in dir, bounded by remoteTimeout and never
// prompting for credentials.
func remote(dir, name string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), remoteTimeout)
	defer cancel()
	c := exec.CommandContext(ctx, name, args...)
	c.Dir = dir
	c.Env = append(os.Environ(), "GIT_TERMINAL_PROMPT=0", "GH_PROMPT_DISABLED=1")
	// The kill reaches git, not its ssh or https helper, which can hold the
	// output open for minutes: stop waiting on it.
	c.WaitDelay = time.Second
	return c.Output()
}

// statusReq is what a refresh covers. Requests made while one is pending merge.
type statusReq struct {
	dirs   map[string]bool // local refresh of these worktrees
	all    bool            // local refresh of every worktree
	remote bool            // fetch and ask gh, per repo, first
}

// refresher collects refresh requests for runStatus: a burst of them (several
// Claudes finishing, focus and ⌘R together) becomes one refresh.
type refresher struct {
	mu         sync.Mutex
	pending    statusReq
	has        bool
	wake       chan struct{}
	lastRemote time.Time
	remoteBusy atomic.Bool // a remote refresh is running: don't start another beside it
}

// remoteEvery is the least time between remote refreshes, so switching windows
// back and forth doesn't hammer gh.
const remoteEvery = 30 * time.Second

func newRefresher() *refresher { return &refresher{wake: make(chan struct{}, 1)} }

// request queues r. A nil refresher (an App built without one, in tests)
// ignores it.
func (f *refresher) request(r statusReq) {
	if f == nil {
		return
	}
	f.mu.Lock()
	p := &f.pending
	if p.dirs == nil {
		p.dirs = map[string]bool{}
	}
	for d := range r.dirs {
		p.dirs[d] = true
	}
	p.all, p.remote, f.has = p.all || r.all, p.remote || r.remote, true
	f.mu.Unlock()
	select {
	case f.wake <- struct{}{}:
	default: // already signalled
	}
}

// take returns the pending request and clears it; false if there is none.
func (f *refresher) take() (statusReq, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	r, ok := f.pending, f.has
	f.pending, f.has = statusReq{}, false
	return r, ok
}

// allowRemote reports whether a remote refresh may start at now, and if so
// counts it as started.
func (f *refresher) allowRemote(now time.Time) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	if !f.lastRemote.IsZero() && now.Sub(f.lastRemote) < remoteEvery {
		return false
	}
	f.lastRemote = now
	return true
}

// statusFor is the status of every git worktree in ws: recomputed for those in
// only (all of them when only is nil), carried from prev for the rest, each
// with its branch's PR from prs (repo path -> branch -> PR). Rows on the base
// branch never show one. Manual entries and dirs no longer listed are left out.
func statusFor(ws []Workspace, baseOf func(Workspace) string, prs map[string]map[string]PRRef, only map[string]bool, prev map[string]RowStatus) map[string]RowStatus {
	m := map[string]RowStatus{}
	for _, w := range ws {
		if w.RepoPath == "" {
			continue
		}
		base := baseOf(w)
		s, ok := prev[w.Dir]
		if only == nil || only[w.Dir] || !ok {
			s = localStatus(w.Dir, w.Branch, base)
		}
		s.PR = nil
		if pr, ok := prs[w.RepoPath][w.Branch]; ok && w.Branch != "" && !onBase(w.Branch, base) {
			s.PR = &pr
		}
		s.Dir = w.Dir
		m[w.Dir] = s
	}
	return m
}

// runStatus serves refresh requests until ctx ends, handing each new status
// map to publish. Timers add a local refresh every minute and a remote one
// every two.
func (a *App) runStatus(ctx context.Context, publish func(map[string]RowStatus)) {
	local, remote := time.NewTicker(time.Minute), time.NewTicker(2*time.Minute)
	defer local.Stop()
	defer remote.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-local.C:
			a.stat.request(statusReq{all: true})
		case <-remote.C:
			a.stat.request(statusReq{all: true, remote: true})
		case <-a.stat.wake:
			if r, ok := a.stat.take(); ok {
				if m := a.refreshStatus(r); m != nil {
					publish(m)
				}
			}
		}
	}
}

// refreshStatus runs r and returns the new status map, or nil if r had no
// local part. Its remote part runs in its own goroutine, so a hung gh never
// holds up local refreshes; that requests a local refresh when it's done.
func (a *App) refreshStatus(r statusReq) map[string]RowStatus {
	if r.remote && a.stat.allowRemote(time.Now()) && a.stat.remoteBusy.CompareAndSwap(false, true) {
		go func() {
			defer a.stat.remoteBusy.Store(false)
			a.remoteRefresh()
		}()
	}
	if !r.all && len(r.dirs) == 0 {
		return nil
	}
	only := r.dirs
	if r.all {
		only = nil
	}
	a.mu.Lock()
	ws, prs, prev := a.ws, a.prs, a.status
	a.mu.Unlock()
	m := statusFor(ws, a.baseOf, prs, only, prev) // runs git: outside the lock
	a.mu.Lock()
	a.status = m
	a.mu.Unlock()
	return m
}

// remoteRefresh fetches each repo in the window and asks gh for its PRs, then
// requests a local refresh to show them. A repo whose gh call fails (no gh,
// logged out, not on GitHub, offline) keeps the PRs it had.
func (a *App) remoteRefresh() {
	a.mu.Lock()
	ws := a.ws
	a.mu.Unlock()
	done := map[string]bool{}
	for _, w := range ws {
		if w.RepoPath == "" || done[w.RepoPath] {
			continue
		}
		done[w.RepoPath] = true
		_ = fetchRemote(w.RepoPath, a.baseOf(w)) // failed (offline, ⌘U holds the lock): Behind waits for the next one
		out, err := prList(w.RepoPath)
		if err != nil {
			continue
		}
		prs := parsePRList(out)
		// Replaced, never mutated: refreshStatus reads its snapshot outside the lock.
		a.mu.Lock()
		next := maps.Clone(a.prs)
		if next == nil {
			next = map[string]map[string]PRRef{}
		}
		next[w.RepoPath] = prs
		a.prs = next
		a.mu.Unlock()
	}
	a.stat.request(statusReq{all: true})
}

// baseOf is the base a worktree's branch is compared with.
func (a *App) baseOf(w Workspace) string { return defaultBase(a.repoFor(w)) }

// Status is the current status of every worktree: the frontend's first paint,
// before a "status" event arrives. A slice, not the map, because Wails only
// generates TypeScript for struct types it meets in fields and slices.
func (a *App) Status() []RowStatus {
	a.mu.Lock()
	defer a.mu.Unlock()
	return statusRows(a.status)
}

// statusRows is m as the slice the frontend gets.
func statusRows(m map[string]RowStatus) []RowStatus {
	return slices.Collect(maps.Values(m))
}

// refreshDir asks for a local refresh of the worktree at dir.
func (a *App) refreshDir(dir string) { a.stat.request(statusReq{dirs: map[string]bool{dir: true}}) }
