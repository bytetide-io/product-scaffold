package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

func main() {
	args := os.Args[1:]
	if err := run(args); err != nil {
		fmt.Fprintln(os.Stderr, err)
		if len(args) > 0 && args[0] == "guard" {
			os.Exit(2)
		}
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) > 0 {
		switch args[0] {
		case "health", "failures", "trace":
			return diagnose(args)
		case "inspect":
			if len(args) > 1 {
				return diagnose(args)
			}
		}
	}
	if len(args) == 1 {
		switch args[0] {
		case "guard":
			return guard()
		case "verify":
			return integrity(".")
		case "api-test":
			return apiTest(os.Getenv("API_URL"))
		case "check", "test", "inspect", "diagrams":
			target := args[0]
			if args[0] == "test" {
				target = "ci"
			} else if args[0] == "diagrams" {
				target = "charts-preview"
			}
			c := exec.Command("make", target)
			c.Stdout = os.Stdout
			c.Stderr = os.Stderr
			return c.Run()
		}
	}
	if len(args) == 2 && args[0] == "verify" {
		if err := history(args[1]); err != nil {
			return err
		}
		if err := integrity("."); err != nil {
			return err
		}
		notes, err := lockHistory(args[1])
		for _, note := range notes {
			if os.Getenv("GITHUB_ACTIONS") == "true" {
				note = "::warning file=" + lockName + "::" + note
			}
			fmt.Println(note)
		}
		return err
	}
	if len(args) >= 3 && (args[0] == "new" || args[0] == "adopt" || args[0] == "update") {
		var keep []string
		for rest := args[3:]; len(rest) > 0; {
			if len(rest) < 2 || rest[0] != "--keep" {
				return errors.New("expected --keep PATH")
			}
			keep = append(keep, rest[1])
			rest = rest[2:]
		}
		source := os.Getenv("SCAFFOLD_SOURCE")
		if source == "" {
			source = "."
		}
		n, err := install(source, args[0], args[1], args[2], keep)
		if err == nil {
			fmt.Printf("%s: %s uses %s (%d files changed)\n", args[0], args[1], args[2], n)
		}
		return err
	}
	return errors.New("usage: scaffold new PROJECT TAG | {adopt|update} PROJECT TAG [--keep PATH]... | verify [BASE] | guard | api-test | check | test | inspect [WORKFLOW --json] | health | failures | trace --machine ID --shard ID | diagrams")
}

func git(root string, args ...string) ([]byte, error) {
	c := exec.Command("git", args...)
	c.Dir = root
	var stderr bytes.Buffer
	c.Stderr = &stderr
	out, err := c.Output()
	if err != nil {
		return nil, fmt.Errorf("git %s: %w %s", args[0], err, stderr.String())
	}
	return out, nil
}

var scripts = []string{"database/deploy", "database/revert", "database/verify", "database/vendor", "charts"}

func history(base string) error {
	if base == "" || strings.HasPrefix(base, "-") {
		return errors.New("invalid base")
	}
	const plan = ":database/sqitch.plan"
	prior, err := git(".", "show", base+plan)
	if err != nil {
		return err
	}
	current, err := git(".", "show", "HEAD"+plan)
	if err != nil {
		return err
	}
	if !bytes.HasPrefix(current, prior) {
		return errors.New("existing Sqitch plan entries changed. Append a new change")
	}
	diff, err := git(".", append([]string{"diff", "--no-renames", "--name-only", "--diff-filter=MDT", base, "HEAD", "--"}, scripts...)...)
	if err != nil {
		return err
	}
	if len(diff) > 0 {
		return fmt.Errorf("existing migrations changed:\n%s", diff)
	}
	return nil
}

func guard() error {
	var event struct {
		Input struct {
			Path    string `json:"file_path"`
			Command string `json:"command"`
		} `json:"tool_input"`
	}
	if err := json.NewDecoder(os.Stdin).Decode(&event); err != nil {
		return err
	}
	if event.Input.Command != "" {
		return guardMerge(event.Input.Command)
	}
	root := os.Getenv("CLAUDE_PROJECT_DIR")
	if root == "" {
		root = "."
	}
	return checkEdit(root, event.Input.Path)
}

func checkEdit(root, name string) error {
	root, err := filepath.Abs(root)
	if err != nil {
		return err
	}
	root, err = filepath.EvalSymlinks(root)
	if err != nil {
		return err
	}
	if !filepath.IsAbs(name) {
		name = filepath.Join(root, name)
	}
	// Resolve existing ancestors even for a new file.
	path := filepath.Clean(name)
	var suffix string
	for {
		resolved, e := filepath.EvalSymlinks(path)
		if e == nil {
			path = filepath.Join(resolved, suffix)
			break
		}
		if !os.IsNotExist(e) {
			return e
		}
		if _, e := os.Lstat(path); e == nil {
			return errors.New("unresolved symlink")
		}
		suffix = filepath.Join(filepath.Base(path), suffix)
		path = filepath.Dir(path)
	}
	file := filepath.Base(path)
	if file == ".env" || strings.HasPrefix(file, ".env.") && file != ".env.example" {
		return errors.New("keep secrets out of agent edits")
	}
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return err
	}
	if err := checkManagedEdit(root, rel); err != nil {
		return err
	}
	for _, dir := range scripts {
		if strings.HasPrefix(rel, dir+"/") {
			for _, branch := range []string{"origin/main", "main"} {
				if _, err := git(root, "cat-file", "-e", branch+":"+rel); err == nil {
					return errors.New("add a new migration to change a script already on main")
				}
			}
		}
	}
	return nil
}
