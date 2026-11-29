package main

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestExpandPath(t *testing.T) {
	home, _ := os.UserHomeDir()
	cases := map[string]string{
		"~":        home,
		"~/x":      filepath.Join(home, "x"),
		"/abs/dir": "/abs/dir",
		"rel/dir":  "rel/dir",
	}
	for in, want := range cases {
		if got := expandPath(in); got != want {
			t.Errorf("expandPath(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestGitRoot(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".git"), 0o755); err != nil {
		t.Fatal(err)
	}
	child := filepath.Join(root, "a", "b")
	if err := os.MkdirAll(child, 0o755); err != nil {
		t.Fatal(err)
	}
	if got := gitRoot(child); got != root {
		t.Errorf("gitRoot(child) = %q, want %q", got, root)
	}
	if got := gitRoot(t.TempDir()); got != "" {
		t.Errorf("gitRoot(non-repo) = %q, want empty", got)
	}
}

func TestFindLocalConfig(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".git"), 0o755); err != nil {
		t.Fatal(err)
	}
	cfg := filepath.Join(root, localConfigName)
	if err := os.WriteFile(cfg, []byte("terminal=\"\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	child := filepath.Join(root, "sub")
	if err := os.MkdirAll(child, 0o755); err != nil {
		t.Fatal(err)
	}

	got := findLocalConfig(child)
	// macOS /var -> /private/var symlink: compare resolved paths.
	gotR, _ := filepath.EvalSymlinks(got)
	wantR, _ := filepath.EvalSymlinks(cfg)
	if gotR != wantR {
		t.Errorf("findLocalConfig() = %q, want %q", got, cfg)
	}
}

func TestFindLocalConfigStopsAtRepoRoot(t *testing.T) {
	// A .grove.toml above the repo root must NOT be found.
	outer := t.TempDir()
	if err := os.WriteFile(filepath.Join(outer, localConfigName), []byte(""), 0o644); err != nil {
		t.Fatal(err)
	}
	repo := filepath.Join(outer, "repo")
	if err := os.MkdirAll(filepath.Join(repo, ".git"), 0o755); err != nil {
		t.Fatal(err)
	}
	if got := findLocalConfig(repo); got != "" {
		t.Errorf("findLocalConfig() = %q, want empty (must not climb past repo root)", got)
	}
}

func TestSocketDirHonoursStateDir(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("GROVE_STATE_DIR", dir)
	c := &Config{Path: filepath.Join(t.TempDir(), localConfigName)}
	if got := filepath.Dir(c.socketPath()); got != dir {
		t.Errorf("socketPath() dir = %q, want GROVE_STATE_DIR %q", got, dir)
	}
	t.Setenv("GROVE_STATE_DIR", "")
	if got := filepath.Dir(c.socketPath()); got == dir {
		t.Errorf("socketPath() still in %q with GROVE_STATE_DIR unset", got)
	}
}

func TestMergePrompts(t *testing.T) {
	a, b, c := Prompt{Name: "a", Text: "1"}, Prompt{Name: "B", Text: "2"}, Prompt{Name: "c", Text: "3"}
	b2 := Prompt{Name: "b", Text: "override"}
	cases := []struct {
		name         string
		global, repo []Prompt
		want         []Prompt
	}{
		{"global only", []Prompt{a, b}, nil, []Prompt{a, b}},
		{"repo only", nil, []Prompt{c}, []Prompt{c}},
		{"repo overrides by name, case-insensitively, in place", []Prompt{a, b}, []Prompt{b2, c}, []Prompt{a, b2, c}},
		{"names compare trimmed", []Prompt{{Name: " Fix ", Text: "1"}}, []Prompt{{Name: "fix", Text: "2"}}, []Prompt{{Name: "fix", Text: "2"}}},
		{"both empty", nil, nil, nil},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := mergePrompts(tc.global, tc.repo); !reflect.DeepEqual(got, tc.want) {
				t.Errorf("got %+v, want %+v", got, tc.want)
			}
		})
	}
}

func TestReadConfigRejectsBadMode(t *testing.T) {
	path := filepath.Join(t.TempDir(), ".grove.toml")
	body := "[[repo]]\n\n[[prompt]]\nname = \"x\"\nmode = \"yolo\"\ntext = \"t\"\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := readConfig(path); err == nil || !strings.Contains(err.Error(), "yolo") {
		t.Fatalf("want an error naming the bad mode, got %v", err)
	}
}

func TestCheckPromptsRejectsBadFor(t *testing.T) {
	err := checkPrompts([]Prompt{{Name: "x", For: "team"}}, "f.toml")
	if err == nil || !strings.Contains(err.Error(), "team") {
		t.Fatalf("want an error naming the bad for, got %v", err)
	}
	if err := checkPrompts([]Prompt{{Name: "a"}, {Name: "b", Mode: "plan", For: "issue"}, {Name: "c", For: "project"}}, "f.toml"); err != nil {
		t.Fatalf("valid prompts rejected: %v", err)
	}
}

func TestCheckPromptsNames(t *testing.T) {
	for _, tc := range []struct {
		name string
		ps   []Prompt
		want string // substring of the error; "" = valid
	}{
		{"empty name", []Prompt{{Name: "a"}, {Name: ""}}, "prompt 2 in f.toml has no name"},
		{"whitespace name", []Prompt{{Name: "  "}}, "prompt 1 in f.toml has no name"},
		{"duplicate", []Prompt{{Name: "Fix it"}, {Name: "fix IT"}}, `two prompts named "fix IT" in f.toml`},
		{"duplicate after trimming", []Prompt{{Name: "Fix"}, {Name: " fix "}}, `two prompts named "fix" in f.toml`},
		{"distinct", []Prompt{{Name: "Fix"}, {Name: "Fix it"}}, ""},
		{"none", nil, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			err := checkPrompts(tc.ps, "f.toml")
			if tc.want == "" {
				if err != nil {
					t.Fatalf("want valid, got %v", err)
				}
			} else if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("want error containing %q, got %v", tc.want, err)
			}
		})
	}
}

const promptsOnlyGlobal = "[[prompt]]\nname = \"one\"\ntext = \"t1\"\n\n[[prompt]]\nname = \"two\"\ntext = \"t2\"\n"

func writePromptsOnlyGlobal(t *testing.T) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	if err := os.MkdirAll(filepath.Dir(configPath()), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(configPath(), []byte(promptsOnlyGlobal), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestReadGlobalPrompts(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	if got, err := readGlobalPrompts(); got != nil || err != nil {
		t.Fatalf("no file: got %v, %v; want nil, nil", got, err)
	}
	writePromptsOnlyGlobal(t)
	got, err := readGlobalPrompts()
	if err != nil || len(got) != 2 || got[0].Name != "one" || got[1].Name != "two" {
		t.Fatalf("got %+v, %v", got, err)
	}
}

func TestLoadConfigIgnoresPromptsOnlyGlobal(t *testing.T) {
	writePromptsOnlyGlobal(t)
	repo := t.TempDir()
	gitT(t, "", "init", "-q", repo)
	t.Chdir(repo)
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	real, _ := filepath.EvalSymlinks(repo)
	if !cfg.Missing || cfg.Path != filepath.Join(real, localConfigName) {
		t.Fatalf("want Missing at %s/.grove.toml, got Missing=%v Path=%s", real, cfg.Missing, cfg.Path)
	}
}

func TestUsableConfigAndNote(t *testing.T) {
	writePromptsOnlyGlobal(t)
	g := configPath()
	if usableConfig(g, false) {
		t.Error("a prompts-only global file must not count as a workspace config")
	}
	if !usableConfig(g, true) {
		t.Error("a local file is always usable")
	}
	if usableConfig(filepath.Join(t.TempDir(), "none.toml"), false) {
		t.Error("a missing file is not usable")
	}
	if promptsOnlyNote(g, false) == "" || promptsOnlyNote(g, true) != "" {
		t.Error("the note belongs to a global prompts-only file only")
	}
}

func TestLoadConfigErrorNotesPromptsOnlyGlobal(t *testing.T) {
	writePromptsOnlyGlobal(t)
	t.Chdir(t.TempDir()) // not a git repo
	_, err := loadConfig()
	if err == nil || !strings.Contains(err.Error(), "only prompts") {
		t.Fatalf("want an error noting the prompts-only file, got %v", err)
	}
}
