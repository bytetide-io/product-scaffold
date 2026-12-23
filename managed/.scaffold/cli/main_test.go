package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func require(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}
func repo(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	_, err := git(dir, "init", "-b", "main")
	require(t, err)
	return dir
}
func put(t *testing.T, path, data string) {
	t.Helper()
	require(t, os.MkdirAll(filepath.Dir(path), 0755))
	require(t, os.WriteFile(path, []byte(data), 0644))
}
func read(t *testing.T, path string) string {
	t.Helper()
	b, e := os.ReadFile(path)
	require(t, e)
	return string(b)
}
func commit(t *testing.T, root, tag string) {
	t.Helper()
	_, err := git(root, "add", "-A")
	require(t, err)
	_, err = git(root, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", tag)
	require(t, err)
	_, err = git(root, "tag", tag)
	require(t, err)
}

func TestRelease(t *testing.T) {
	src := repo(t)
	const rules = "/.scaffold/agent/engineering.md"
	const hook = "/.scaffold/cli/main.go"
	for _, v := range []string{"v1.0.0", "v1.1.0"} {
		for _, path := range []string{"/managed" + rules, "/managed" + hook, "/starter/README.md"} {
			put(t, src+path, v)
		}
		commit(t, src, v)
	}
	t.Setenv("SCAFFOLD_SOURCE", src)
	p := t.TempDir()
	if err := run([]string{"new", p, "v1.0.0", "--keep", hook[1:]}); err == nil || !strings.Contains(err.Error(), "--keep") {
		t.Fatalf("expected new to reject --keep, got %v", err)
	}
	require(t, run([]string{"new", p, "v1.0.0"}))
	put(t, p+"/README.md", "local")
	require(t, run([]string{"update", p, "v1.1.0"}))
	n, err := install(src, "update", p, "v1.1.0", nil)
	require(t, err)
	if n != 0 || read(t, p+"/README.md") != "local" || read(t, p+rules) != "v1.1.0" {
		t.Fatal("incorrect retry or starter overwrite")
	}
	if run([]string{"update", p, "v1.0.0"}) == nil {
		t.Fatal("accepted downgrade")
	}

	p = repo(t)
	put(t, p+"/Makefile", "existing")
	require(t, run([]string{"adopt", p, "v1.0.0"}))
	if _, err := os.Stat(p + "/README.md"); !os.IsNotExist(err) {
		t.Fatal("adoption copied starter")
	}
	put(t, p+rules, "local")
	before := read(t, p+"/scaffold.lock")
	args := []string{"update", p, "v1.1.0"}
	if err := run(args); err == nil || !strings.Contains(err.Error(), rules[1:]) {
		t.Fatalf("expected conflict, got %v", err)
	}
	if before != read(t, p+"/scaffold.lock") || read(t, p+hook) != "v1.0.0" {
		t.Fatal("partial update")
	}
	require(t, run(append(args, "--keep", rules[1:])))
	require(t, run(args))
	if read(t, p+rules) != "local" || read(t, p+"/Makefile") != "existing" || read(t, p+hook) != "v1.1.0" {
		t.Fatal("incorrect override")
	}

	p = repo(t)
	if run([]string{"adopt", p, "v1.0.0", "--keep", hook[1:]}) == nil {
		t.Fatal("adopt allowed keeping a missing file")
	}
	put(t, p+hook, "owned")
	require(t, run([]string{"adopt", p, "v1.0.0", "--keep", hook[1:]}))
	if read(t, p+hook) != "owned" {
		t.Fatal("adopt replaced an existing override")
	}

	p = repo(t)
	outside := t.TempDir()
	require(t, os.Symlink(outside, p+"/.scaffold"))
	if run([]string{"adopt", p, "v1.0.0"}) == nil {
		t.Fatal("accepted symlink")
	}
	entries, err := os.ReadDir(outside)
	require(t, err)
	if len(entries) != 0 {
		t.Fatal("escaped project")
	}
	if _, err := os.Stat(p + "/scaffold.lock"); !os.IsNotExist(err) {
		t.Fatal("unexpected lock")
	}
}

func TestGuards(t *testing.T) {
	root := repo(t)
	t.Chdir(root)
	const script = "database/deploy/one.sql"
	const plan = "database/sqitch.plan"
	put(t, plan, "one\n")
	put(t, script, "original")
	put(t, "charts/review-1.0.0.scxml", "published")
	commit(t, root, "base")
	for _, name := range []string{".env", "sub/.env.local", script, "charts/review-1.0.0.scxml"} {
		if checkEdit(root, name) == nil {
			t.Errorf("allowed %s", name)
		}
	}
	require(t, checkEdit(root, ".env.example"))
	require(t, checkEdit(root, "database/deploy/two.sql"))
	put(t, plan, "one\ntwo\n")
	put(t, "database/deploy/two.sql", "new")
	commit(t, root, "append")
	require(t, history("base"))
	put(t, script, "edited")
	commit(t, root, "edit")
	if history("base") == nil {
		t.Fatal("allowed script edit")
	}
	put(t, plan, "two\n")
	commit(t, root, "rewrite")
	if history("edit") == nil {
		t.Fatal("allowed plan rewrite")
	}
}
