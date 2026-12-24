package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"slices"
	"strings"
)

func parseLock(data []byte) (manifest, error) {
	var m manifest
	if json.Unmarshal(data, &m) != nil || m.Format != 1 || m.Files == nil {
		return m, errors.New("invalid scaffold.lock")
	}
	return m, nil
}

func managed(name string) bool {
	return name == lockName || strings.HasPrefix(name, ".scaffold/")
}

// Compare the shared files on disk with the release recorded in the lock.
// Files the product took over with --keep are exempt.
func integrity(root string) error {
	f, err := current(root, lockName)
	if err != nil {
		return err
	}
	if f == nil {
		return errors.New("missing scaffold.lock")
	}
	lock, err := parseLock(f.data)
	if err != nil {
		return err
	}
	var bad []string
	for name, want := range lock.Files {
		if !safe(name) || !managed(name) {
			return errors.New("invalid managed path")
		}
		actual, err := current(root, name)
		if err != nil {
			return err
		}
		if actual.state() != want && !slices.Contains(lock.Overrides, name) {
			bad = append(bad, name)
		}
	}
	// An extra file can change the checks too, for example a new Go source.
	out, err := git(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", ".scaffold")
	if err != nil {
		return err
	}
	for _, name := range strings.Split(strings.TrimRight(string(out), "\x00"), "\x00") {
		if _, ok := lock.Files[name]; name != "" && !ok && !slices.Contains(lock.Overrides, name) {
			bad = append(bad, name)
		}
	}
	if len(bad) > 0 {
		slices.Sort(bad)
		return fmt.Errorf("shared files differ from scaffold.lock. Restore them, or change them upstream:\n%s", strings.Join(slices.Compact(bad), "\n"))
	}
	return nil
}

// Refuse a lock edited to match changed files. Report what a person must confirm.
func lockHistory(base string) ([]string, error) {
	data, err := git(".", "show", "HEAD:"+lockName)
	if err != nil {
		return nil, err
	}
	next, err := parseLock(data)
	if err != nil {
		return nil, err
	}
	listed, err := git(".", "ls-tree", "--name-only", base, "--", lockName)
	if err != nil {
		return nil, err
	}
	if len(listed) == 0 {
		return []string{fmt.Sprintf("Scaffold %s adopted at %s. Confirm that commit upstream.", next.Version, next.Commit)}, nil
	}
	data, err = git(".", "show", base+":"+lockName)
	if err != nil {
		return nil, err
	}
	old, err := parseLock(data)
	if err != nil {
		return nil, err
	}
	var notes []string
	for _, name := range next.Overrides {
		if !slices.Contains(old.Overrides, name) {
			notes = append(notes, name+" is no longer checked against the scaffold. Confirm this product should own it.")
		}
	}
	if next.Commit != old.Commit {
		return append(notes, fmt.Sprintf("Scaffold changed from %s to %s at %s. Confirm that commit upstream.", old.Version, next.Version, next.Commit)), nil
	}
	if next.Version != old.Version {
		return nil, errors.New("scaffold.lock changed its version without changing its commit")
	}
	for name, was := range old.Files {
		if now, ok := next.Files[name]; now != was && (ok || !slices.Contains(next.Overrides, name)) {
			return nil, fmt.Errorf("scaffold.lock changed the fingerprint of %s without a new release", name)
		}
	}
	for name := range next.Files {
		if _, ok := old.Files[name]; !ok {
			return nil, fmt.Errorf("scaffold.lock added %s without a new release", name)
		}
	}
	return notes, nil
}

func checkManagedEdit(root, rel string) error {
	rel = filepath.ToSlash(rel)
	if !managed(rel) {
		return nil
	}
	f, err := current(root, lockName)
	if err != nil {
		return err
	}
	if f == nil {
		return nil
	}
	lock, err := parseLock(f.data)
	if err != nil {
		return err
	}
	if slices.Contains(lock.Overrides, rel) {
		return nil
	}
	return errors.New("shared scaffold files change upstream. Use scaffold update to install a release")
}
