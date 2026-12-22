package main

import (
	"archive/tar"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"syscall"
)

const lockName = "scaffold.lock"

type file struct {
	data       []byte
	executable bool
}
type fingerprint struct {
	Hash       string `json:"sha256"`
	Executable bool   `json:"executable"`
}

func (f *file) state() fingerprint {
	if f == nil {
		return fingerprint{}
	}
	return fingerprint{fmt.Sprintf("%x", sha256.Sum256(f.data)), f.executable}
}

type manifest struct {
	Format    int                    `json:"format"`
	Version   string                 `json:"version"`
	Commit    string                 `json:"commit"`
	Files     map[string]fingerprint `json:"files"`
	Overrides []string               `json:"overrides"`
}

func safe(name string) bool {
	if !fs.ValidPath(name) || name == "." {
		return false
	}
	for _, part := range strings.Split(name, "/") {
		if strings.EqualFold(part, ".git") {
			return false
		}
	}
	return true
}

func release(source, tag string, starter bool) (manifest, map[string]*file, error) {
	m := manifest{1, tag, "", map[string]fingerprint{}, []string{}}
	if !regexp.MustCompile(`^v[0-9]+\.[0-9]+\.[0-9]+$`).MatchString(tag) {
		return m, nil, errors.New("expected a release tag such as v0.1.0")
	}
	id, err := git(source, "rev-parse", "--verify", "refs/tags/"+tag+"^{commit}")
	if err != nil {
		return m, nil, err
	}
	m.Commit = strings.TrimSpace(string(id))
	args := []string{"archive", m.Commit, "managed"}
	if starter {
		args = append(args, "starter")
	}
	data, err := git(source, args...)
	if err != nil {
		return m, nil, err
	}
	archive := tar.NewReader(bytes.NewReader(data))
	files := map[string]*file{}
	for {
		h, err := archive.Next()
		if err == io.EOF {
			return m, files, nil
		}
		if err != nil {
			return m, nil, err
		}
		if h.Typeflag == tar.TypeDir || h.Typeflag == tar.TypeXGlobalHeader {
			continue
		}
		tree, name, _ := strings.Cut(h.Name, "/")
		if h.Typeflag != tar.TypeReg || !safe(name) || strings.Split(name, "/")[0] == lockName || files[name] != nil || tree == "managed" && !strings.HasPrefix(name, ".scaffold/") {
			return m, nil, fmt.Errorf("invalid release file %s", h.Name)
		}
		content, err := io.ReadAll(archive)
		if err != nil {
			return m, nil, err
		}
		files[name] = &file{content, h.Mode&0100 != 0}
	}
}

// Reject links in every component before planning any writes.
func current(root, name string) (*file, error) {
	path := root
	parts := strings.Split(name, "/")
	for i, part := range parts {
		path = filepath.Join(path, part)
		info, err := os.Lstat(path)
		if os.IsNotExist(err) {
			return nil, nil
		}
		if err != nil {
			return nil, err
		}
		if i == len(parts)-1 && info.Mode().IsRegular() {
			data, err := os.ReadFile(path)
			return &file{data, info.Mode()&0100 != 0}, err
		}
		if !info.IsDir() || i == len(parts)-1 {
			return nil, fmt.Errorf("unsafe destination %s", path)
		}
	}
	return nil, nil
}

// Replace directory entries so hard links never modify another file.
func write(path string, f *file) error {
	if f == nil {
		return os.Remove(path)
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".scaffold-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	mode := fs.FileMode(0644)
	if f.executable {
		mode = 0755
	}
	_, err = tmp.Write(f.data)
	if err == nil {
		err = tmp.Chmod(mode)
	}
	closeErr := tmp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(tmp.Name(), path)
}

func apply(source, root string, update bool, next manifest, files map[string]*file, keep []string) (int, error) {
	lock, err := current(root, lockName)
	if err != nil {
		return 0, err
	}
	var old manifest
	if update {
		if lock == nil || json.Unmarshal(lock.data, &old) != nil || old.Format != 1 || old.Files == nil || !regexp.MustCompile("^[a-f0-9]{40,64}$").MatchString(old.Commit) {
			return 0, errors.New("invalid scaffold.lock")
		}
		if _, err := git(source, "merge-base", "--is-ancestor", old.Commit, next.Commit); err != nil {
			return 0, fmt.Errorf("expected a descendant of the installed release: %w", err)
		}
	} else if lock != nil {
		return 0, errors.New("already installed, use update")
	}

	// Include removed files in the three-way comparison.
	for name := range old.Files {
		if !safe(name) || !strings.HasPrefix(name, ".scaffold/") {
			return 0, errors.New("invalid managed path")
		}
		if files[name] == nil {
			files[name] = nil
		}
	}
	for _, name := range keep {
		if _, ok := files[name]; !ok || !strings.HasPrefix(name, ".scaffold/") {
			return 0, errors.New("--keep requires a managed file")
		}
		if !update {
			local, err := current(root, name)
			if err != nil {
				return 0, err
			}
			if local == nil {
				return 0, fmt.Errorf("cannot keep missing local file %s during adoption", name)
			}
		}
	}
	next.Overrides = append(next.Overrides, old.Overrides...)
	next.Overrides = append(next.Overrides, keep...)
	slices.Sort(next.Overrides)
	next.Overrides = slices.Compact(next.Overrides)
	var conflicts, plan []string
	for name, f := range files {
		if slices.Contains(next.Overrides, name) {
			continue
		}
		local, err := current(root, name)
		if err != nil {
			return 0, err
		}
		incoming, actual := f.state(), local.state()
		if f != nil && strings.HasPrefix(name, ".scaffold/") {
			next.Files[name] = incoming
		}
		baseline := old.Files[name]
		if actual == incoming || incoming == baseline {
			continue
		}
		if actual != baseline {
			conflicts = append(conflicts, name)
		} else {
			plan = append(plan, name)
		}
	}
	if len(conflicts) > 0 {
		slices.Sort(conflicts)
		return 0, fmt.Errorf("local edits overlap this release. No files changed. Restore or use --keep PATH for:\n%s", strings.Join(conflicts, "\n"))
	}
	slices.Sort(plan)
	for _, name := range plan {
		if err := write(filepath.Join(root, name), files[name]); err != nil {
			return 0, err
		}
	}
	data, err := json.MarshalIndent(next, "", "  ")
	if err != nil {
		return 0, err
	}
	return len(plan), write(filepath.Join(root, lockName), &file{append(data, '\n'), false})
}

func install(source, cmd, root, tag string, keep []string) (int, error) {
	if cmd == "new" && len(keep) != 0 {
		return 0, errors.New("--keep is only available for adopt and update")
	}
	m, files, err := release(source, tag, cmd == "new")
	if err != nil {
		return 0, err
	}
	root, err = filepath.Abs(root)
	if err != nil {
		return 0, err
	}
	if cmd == "new" {
		entries, e := os.ReadDir(root)
		if len(entries) > 0 || e != nil && !os.IsNotExist(e) {
			return 0, errors.New("choose an empty destination")
		}
		parent := filepath.Dir(root)
		if err := os.MkdirAll(parent, 0755); err != nil {
			return 0, err
		}
		tmp, err := os.MkdirTemp(parent, ".new-*")
		if err != nil {
			return 0, err
		}
		defer os.RemoveAll(tmp)
		stage := filepath.Join(tmp, "project")
		n, err := apply(source, stage, false, m, files, keep)
		if err != nil {
			return 0, err
		}
		if _, err := git(stage, "init", "-b", "main"); err != nil {
			return 0, err
		}
		// POSIX rename also permits replacing an empty directory.
		return n, syscall.Rename(stage, root)
	}
	root, err = filepath.EvalSymlinks(root)
	if err != nil {
		return 0, err
	}
	repo, err := git(root, "rev-parse", "--show-toplevel")
	if err != nil {
		return 0, err
	}
	if strings.TrimSpace(string(repo)) != root {
		return 0, errors.New("use the product repository root")
	}
	dir, err := git(root, "rev-parse", "--absolute-git-dir")
	if err != nil {
		return 0, err
	}
	lock, err := os.OpenFile(filepath.Join(strings.TrimSpace(string(dir)), "scaffold-updater.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return 0, err
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return 0, err
	}
	return apply(source, root, cmd == "update", m, files, keep)
}
