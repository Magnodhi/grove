package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestParsePRList(t *testing.T) {
	pr := func(n int, branch, state string, draft bool, decision string) string {
		d := "false"
		if draft {
			d = "true"
		}
		return `{"number":` + strconv.Itoa(n) + `,"headRefName":"` + branch + `","state":"` + state +
			`","isDraft":` + d + `,"reviewDecision":"` + decision + `","url":"u` + strconv.Itoa(n) +
			`","headRefOid":"h` + strconv.Itoa(n) + `"}`
	}
	list := func(prs ...string) []byte {
		s := "["
		for i, p := range prs {
			if i > 0 {
				s += ","
			}
			s += p
		}
		return []byte(s + "]")
	}
	for _, c := range []struct {
		name string
		in   []byte
		want map[string]PRRef
	}{
		{"draft", list(pr(1, "a", "OPEN", true, "")), map[string]PRRef{"a": {1, "draft", "u1", "h1"}}},
		{"open, no decision", list(pr(1, "a", "OPEN", false, "")), map[string]PRRef{"a": {1, "open", "u1", "h1"}}},
		{"open, review required", list(pr(1, "a", "OPEN", false, "REVIEW_REQUIRED")), map[string]PRRef{"a": {1, "open", "u1", "h1"}}},
		{"approved", list(pr(1, "a", "OPEN", false, "APPROVED")), map[string]PRRef{"a": {1, "approved", "u1", "h1"}}},
		{"changes", list(pr(1, "a", "OPEN", false, "CHANGES_REQUESTED")), map[string]PRRef{"a": {1, "changes", "u1", "h1"}}},
		{"merged", list(pr(1, "a", "MERGED", false, "")), map[string]PRRef{"a": {1, "merged", "u1", "h1"}}},
		{"closed is no PR", list(pr(1, "a", "CLOSED", false, "")), map[string]PRRef{}},
		{"open beats merged", list(pr(5, "a", "MERGED", false, ""), pr(9, "a", "OPEN", false, "")), map[string]PRRef{"a": {9, "open", "u9", "h9"}}},
		{"open beats merged, reversed", list(pr(9, "a", "OPEN", false, ""), pr(5, "a", "MERGED", false, "")), map[string]PRRef{"a": {9, "open", "u9", "h9"}}},
		{"newer merged wins", list(pr(5, "a", "MERGED", false, ""), pr(7, "a", "MERGED", false, "")), map[string]PRRef{"a": {7, "merged", "u7", "h7"}}},
		{"not json", []byte("not json"), map[string]PRRef{}},
	} {
		got := parsePRList(c.in)
		if len(got) != len(c.want) {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
			continue
		}
		for k, v := range c.want {
			if got[k] != v {
				t.Errorf("%s: %s = %v, want %v", c.name, k, got[k], v)
			}
		}
	}
}

func TestLocalStatus(t *testing.T) {
	origin, clone, dir := syncRepo(t)
	const base = "origin/trunk"
	check := func(what string, got, want RowStatus) {
		t.Helper()
		if got.Dirty != want.Dirty || got.Ahead != want.Ahead || got.Behind != want.Behind || got.Base != want.Base || got.PR != nil {
			t.Fatalf("%s: got %+v, want %+v", what, got, want)
		}
	}
	check("fresh", localStatus(dir, "feat", base), RowStatus{Base: base})

	writeT(t, filepath.Join(dir, "new.txt"), "x")
	writeT(t, filepath.Join(dir, "a.txt"), "changed")
	check("dirty", localStatus(dir, "feat", base), RowStatus{Dirty: 2, Base: base})
	gitT(t, dir, "checkout", "--", "a.txt")
	if err := os.Remove(filepath.Join(dir, "new.txt")); err != nil {
		t.Fatal(err)
	}

	commitT(t, dir, "b.txt", "1")
	check("never pushed", localStatus(dir, "feat", base), RowStatus{Ahead: 1, Base: base})
	gitT(t, dir, "push", "-qu", "origin", "feat")
	check("pushed", localStatus(dir, "feat", base), RowStatus{Base: base})
	commitT(t, dir, "c.txt", "1")
	check("one more", localStatus(dir, "feat", base), RowStatus{Ahead: 1, Base: base})

	commitT(t, origin, "o.txt", "1")
	gitT(t, clone, "fetch", "-q", "origin")
	check("base moved", localStatus(dir, "feat", base), RowStatus{Ahead: 1, Behind: 1, Base: base})
	check("base branch", localStatus(clone, "trunk", base), RowStatus{Behind: 1, Base: "origin/trunk"})

	gitT(t, dir, "checkout", "-q", "--detach")
	writeT(t, filepath.Join(dir, "z.txt"), "z")
	check("detached", localStatus(dir, "", base), RowStatus{Dirty: 1, Base: base})
}

func TestLocalStatusMissingDir(t *testing.T) {
	got := localStatus(filepath.Join(t.TempDir(), "gone"), "x", "origin/trunk")
	if got != (RowStatus{Base: "origin/trunk"}) {
		t.Fatalf("got %+v", got)
	}
}

func TestOnBase(t *testing.T) {
	for _, c := range []struct {
		branch, base string
		want         bool
	}{
		{"main", "origin/main", true},
		{"feat", "origin/main", false},
		{"main", "main", true},
	} {
		if got := onBase(c.branch, c.base); got != c.want {
			t.Errorf("onBase(%q, %q) = %v", c.branch, c.base, got)
		}
	}
}

func TestRefresherCoalesces(t *testing.T) {
	f := newRefresher()
	f.request(statusReq{dirs: map[string]bool{"a": true}})
	f.request(statusReq{dirs: map[string]bool{"b": true}})
	f.request(statusReq{all: true})
	if len(f.wake) != 1 {
		t.Fatalf("wake has %d signals, want 1", len(f.wake))
	}
	r, ok := f.take()
	if !ok || !r.all || r.remote || !r.dirs["a"] || !r.dirs["b"] || len(r.dirs) != 2 {
		t.Fatalf("take = %+v, %v", r, ok)
	}
	if _, ok := f.take(); ok {
		t.Fatal("second take found a request")
	}
	var nilF *refresher
	nilF.request(statusReq{all: true}) // an App built without one: no-op, no panic
}

func TestAllowRemote(t *testing.T) {
	f := newRefresher()
	t0 := time.Now()
	if !f.allowRemote(t0) {
		t.Fatal("first remote refused")
	}
	if f.allowRemote(t0.Add(29 * time.Second)) {
		t.Fatal("remote allowed after 29s")
	}
	if !f.allowRemote(t0.Add(30 * time.Second)) {
		t.Fatal("remote refused after 30s")
	}
}

// statusWs lists syncRepo's main checkout (on trunk) and its feat worktree.
func statusWs(t *testing.T) (clone, dir string, ws []Workspace) {
	t.Helper()
	_, clone, dir = syncRepo(t)
	return clone, dir, []Workspace{
		{Name: "clone", Dir: clone, Branch: "trunk", RepoPath: clone},
		{Name: "feat", Dir: dir, Branch: "feat", RepoPath: clone},
	}
}

func trunkBase(Workspace) string { return "origin/trunk" }

func TestStatusForNoPROnBase(t *testing.T) {
	clone, dir, ws := statusWs(t)
	prs := map[string]map[string]PRRef{clone: {"trunk": {1, "open", "u1", ""}, "feat": {2, "approved", "u2", ""}}}
	got := statusFor(ws, trunkBase, prs, nil, nil)
	if got[clone].PR != nil {
		t.Fatalf("base branch shows PR %+v", got[clone].PR)
	}
	if p := got[dir].PR; p == nil || p.Number != 2 || p.State != "approved" {
		t.Fatalf("feat PR = %+v", p)
	}
}

func TestStatusForDropsUnlisted(t *testing.T) {
	clone, dir, ws := statusWs(t)
	ws = append(ws, Workspace{Name: "notes", Dir: t.TempDir()}) // manual: no RepoPath
	got := statusFor(ws, trunkBase, nil, nil, map[string]RowStatus{"/gone": {Dirty: 1}})
	if len(got) != 2 || !hasKey(got, clone) || !hasKey(got, dir) {
		t.Fatalf("got keys %v", got)
	}
}

func TestStatusForOnly(t *testing.T) {
	clone, dir, ws := statusWs(t)
	writeT(t, filepath.Join(dir, "new.txt"), "x")
	prev := map[string]RowStatus{clone: {Dirty: 99}}
	got := statusFor(ws, trunkBase, nil, map[string]bool{dir: true}, prev)
	if got[clone].Dirty != 99 {
		t.Fatalf("clone recomputed: %+v", got[clone])
	}
	if got[dir].Dirty != 1 {
		t.Fatalf("dir not recomputed: %+v", got[dir])
	}
}

func hasKey(m map[string]RowStatus, k string) bool { _, ok := m[k]; return ok }

// stubPRList stands in for gh for the test.
func stubPRList(t *testing.T, f func(repoPath string) ([]byte, error)) {
	t.Helper()
	old := prList
	prList = f
	t.Cleanup(func() { prList = old })
}

func TestRemoteRefreshKeepsPRsOnError(t *testing.T) {
	_, a1, _ := startRepo(t)
	_, b1, _ := startRepo(t)
	a, b := a1.Path, b1.Path
	app := &App{
		cfg: &Config{Repo: []Repo{a1, b1}},
		ws: []Workspace{
			{Name: "a", Dir: a, Branch: "trunk", RepoPath: a},
			{Name: "b", Dir: b, Branch: "trunk", RepoPath: b},
		},
		stat: newRefresher(),
		prs:  map[string]map[string]PRRef{a: {"x": {1, "open", "u1", ""}}},
	}
	stubPRList(t, func(repo string) ([]byte, error) {
		if repo == a {
			return nil, errors.New("not a GitHub repo")
		}
		return []byte(`[{"number":3,"headRefName":"y","state":"OPEN","isDraft":false,"reviewDecision":"","url":"u3"}]`), nil
	})
	app.remoteRefresh()
	if got := app.prs[a]["x"]; got.Number != 1 {
		t.Fatalf("repo a's PRs lost: %v", app.prs[a])
	}
	if got := app.prs[b]["y"]; got.Number != 3 {
		t.Fatalf("repo b's PRs not set: %v", app.prs[b])
	}
	if r, ok := app.stat.take(); !ok || !r.all {
		t.Fatalf("no local refresh requested after remote: %+v %v", r, ok)
	}
}

func TestSlowGhDoesNotBlockLocal(t *testing.T) {
	clone, dir, ws := statusWs(t)
	release, entered := make(chan struct{}), make(chan struct{}, 1)
	stubPRList(t, func(string) ([]byte, error) { entered <- struct{}{}; <-release; return []byte("[]"), nil })
	app := &App{cfg: &Config{Repo: []Repo{{Path: clone, Base: "origin/trunk"}}}, ws: ws, stat: newRefresher()}
	published := make(chan map[string]RowStatus, 10)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	defer close(release)
	go app.runStatus(ctx, func(m map[string]RowStatus) { published <- m })

	app.stat.request(statusReq{all: true, remote: true})
	waitPublish(t, published)
	writeT(t, filepath.Join(dir, "new.txt"), "x")
	app.stat.request(statusReq{dirs: map[string]bool{dir: true}})
	if m := waitPublish(t, published); m[dir].Dirty != 1 {
		t.Fatalf("local refresh while gh hangs: %+v", m[dir])
	}
	select { // gh really was hanging, and has read prList before Cleanup restores it
	case <-entered:
	case <-time.After(5 * time.Second):
		t.Fatal("remote refresh never reached gh")
	}
}

func waitPublish(t *testing.T, c chan map[string]RowStatus) map[string]RowStatus {
	t.Helper()
	select {
	case m := <-c:
		return m
	case <-time.After(2 * time.Second):
		t.Fatal("no status published within 2s")
		return nil
	}
}

// A Claude finishing and every ⌘U step change a worktree: each asks for a
// local refresh of it.
func TestRequestsLocalRefresh(t *testing.T) {
	for name, call := range map[string]func(a *App){
		"alerted": func(a *App) {
			a.att.focused.Store(true) // focused: no notification, but still a refresh
			a.alerted(Pane{}, "ws", "/d")
		},
		"RunUpdate":      func(a *App) { _, _ = a.RunUpdate("/d", "", "") },
		"ContinueUpdate": func(a *App) { _, _ = a.ContinueUpdate("/d") },
		"AbortUpdate":    func(a *App) { _ = a.AbortUpdate("/d") },
		"PushUpdate":     func(a *App) { _ = a.PushUpdate("/d", "push") },
	} {
		a := &App{stat: newRefresher(), cfg: &Config{}}
		call(a)
		if r, ok := a.stat.take(); !ok || !r.dirs["/d"] {
			t.Errorf("%s: request %+v, %v", name, r, ok)
		}
	}
}

func TestStatusRowsCarryDir(t *testing.T) {
	_, dir, ws := statusWs(t)
	a := &App{stat: newRefresher()}
	a.status = statusFor(ws, trunkBase, nil, nil, nil)
	rows := a.Status()
	if len(rows) != 2 {
		t.Fatalf("rows = %+v", rows)
	}
	found := false
	for _, r := range rows {
		found = found || r.Dir == dir
	}
	if !found {
		t.Fatalf("no row for %s in %+v", dir, rows)
	}
}

// A killed command's child (git's ssh or https helper) can hold its output open
// long after the timeout; remote must still return.
func TestRemoteTimeoutWithLingeringChild(t *testing.T) {
	old := remoteTimeout
	remoteTimeout = 200 * time.Millisecond
	t.Cleanup(func() { remoteTimeout = old })
	start := time.Now()
	_, err := remote(t.TempDir(), "sh", "-c", "sleep 10 & wait")
	if err == nil {
		t.Fatal("no error from a timed-out command")
	}
	if d := time.Since(start); d > 5*time.Second {
		t.Fatalf("remote took %v", d)
	}
}

// A remote refresh still running (a slow fetch or gh) is not started again,
// even once the throttle allows it.
func TestRemoteRefreshNotOverlapped(t *testing.T) {
	clone, _, ws := statusWs(t)
	calls, release := make(chan struct{}, 10), make(chan struct{})
	stubPRList(t, func(string) ([]byte, error) { calls <- struct{}{}; <-release; return []byte("[]"), nil })
	app := &App{cfg: &Config{Repo: []Repo{{Path: clone, Base: "origin/trunk"}}}, ws: ws, stat: newRefresher()}
	app.refreshStatus(statusReq{remote: true})
	<-calls                           // the first is in gh
	app.stat.lastRemote = time.Time{} // throttle passed
	app.refreshStatus(statusReq{remote: true})
	select {
	case <-calls:
		t.Fatal("a second remote refresh started while the first was running")
	case <-time.After(300 * time.Millisecond):
	}
	close(release)
}

// The background `git status` must not take index.lock, or a user's or
// Claude's own git command in that worktree can fail on it.
func TestLocalStatusTakesNoIndexLock(t *testing.T) {
	_, _, dir := syncRepo(t)
	real, err := exec.LookPath("git")
	if err != nil {
		t.Skip("git not installed")
	}
	bin, log := t.TempDir(), filepath.Join(t.TempDir(), "args")
	writeT(t, filepath.Join(bin, "git"), "#!/bin/sh\necho \"$*\" >> "+log+"\nexec "+real+" \"$@\"\n")
	if err := os.Chmod(filepath.Join(bin, "git"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	localStatus(dir, "feat", "origin/trunk")
	b, err := os.ReadFile(log)
	if err != nil {
		t.Fatal(err)
	}
	for _, l := range strings.Split(string(b), "\n") {
		if strings.Contains(l, " status") && !strings.Contains(l, "--no-optional-locks") {
			t.Fatalf("git status without --no-optional-locks: %q", l)
		}
	}
	if !strings.Contains(string(b), "status") {
		t.Fatalf("no git status run: %q", b)
	}
}
