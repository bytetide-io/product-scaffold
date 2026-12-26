package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os/exec"
	"regexp"
	"slices"
	"strings"
	"time"
)

// The merge guard refuses a pull request merge unless every check on the head
// is green and the newest review marker for that exact head says pass.
// Whatever it cannot parse, resolve or read is refused too.

type pullRequest struct{ repo, number string }

var (
	mergePath    = regexp.MustCompile(`repos/([\w.-]+/[\w.-]+)/pulls/(\d+)/merge\b`)
	anyMergePath = regexp.MustCompile(`pulls/[^\n]*?/merge\b`)
	// These merge later, when the head may have moved, or hide the pull request.
	unsafeMerge = regexp.MustCompile(`mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|/auto_merge\b`)
	prMerge     = regexp.MustCompile(`\bpr\s+(?:-\S+\s+(?:[^-\s]\S*\s+)?)*merge\b`)
	maybeMerge  = regexp.MustCompile(`(?s)\b(?:gh|pr|pulls)\b.*merge`)
	prURL       = regexp.MustCompile(`^https://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)$`)
	repoName    = regexp.MustCompile(`^[\w.-]+/[\w.-]+$`)
	number      = regexp.MustCompile(`^\d+$`)
)

var valueFlags = []string{"-R", "--repo", "-b", "--body", "-F", "--body-file", "-t", "--subject",
	"-A", "--author-email", "--match-head-commit"}

func guardMerge(command string) error {
	found, err := merges(command)
	if err == nil && len(found) > 0 {
		// Stay below the hook timeout, because a hook that times out blocks nothing.
		ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
		defer cancel()
		get := func(path string) ([]byte, error) {
			out, err := exec.CommandContext(ctx, "gh", "api", path).Output()
			if err != nil {
				return nil, fmt.Errorf("could not read %s from GitHub: %w", path, err)
			}
			return out, nil
		}
		for _, pr := range found {
			if err = mergeable(get, pr); err != nil {
				break
			}
		}
	}
	if err != nil {
		return fmt.Errorf("merge blocked: %w", err)
	}
	return nil
}

// merges lists the pull requests a shell command would merge.
func merges(command string) ([]pullRequest, error) {
	if unsafeMerge.MatchString(command) {
		return nil, errors.New("merge now, with gh api -X PUT repos/OWNER/REPO/pulls/NUMBER/merge, not through GraphQL, auto-merge or a queue")
	}
	var found []pullRequest
	for _, m := range mergePath.FindAllStringSubmatch(command, -1) {
		found = append(found, pullRequest{m[1], m[2]})
	}
	if len(anyMergePath.FindAllString(command, -1)) > len(found) {
		return nil, errors.New("write the path literally, as repos/OWNER/REPO/pulls/NUMBER/merge")
	}
	commands, err := splitCommands(command)
	if err != nil {
		if maybeMerge.MatchString(command) {
			return nil, fmt.Errorf("could not parse the command (%w). Put long text in a file", err)
		}
		return nil, nil
	}
	for _, words := range commands {
		pr, ok, err := ghMerge(words)
		if err != nil {
			return nil, err
		}
		parsed := 0
		if ok {
			parsed = 1
			found = append(found, pr)
		}
		// Catches merges inside quotes, such as sh -c "gh pr merge 1".
		if len(prMerge.FindAllString(strings.Join(words, " "), -1)) > parsed {
			return nil, errors.New("run gh pr merge as a plain command. If this only mentions a merge, put the text in a file")
		}
	}
	return found, nil
}

// ghMerge reads one simple command. ok is false when it is not a gh pr merge.
func ghMerge(words []string) (pr pullRequest, ok bool, err error) {
	at := slices.IndexFunc(words, func(w string) bool { return w == "gh" || strings.HasSuffix(w, "/gh") })
	if at < 0 {
		return pr, false, nil
	}
	var args []string
	auto := false
	for rest := words[at+1:]; len(rest) > 0; rest = rest[1:] {
		word := rest[0]
		switch {
		case slices.Contains(valueFlags, word):
			if len(rest) < 2 {
				// A command that is not a merge fails on its own.
				rest = append(rest, "")
			}
			if word == "-R" || word == "--repo" {
				pr.repo = rest[1]
			}
			rest = rest[1:]
		case strings.HasPrefix(word, "--repo="):
			pr.repo = strings.TrimPrefix(word, "--repo=")
		case strings.HasPrefix(word, "-R"):
			pr.repo = strings.TrimPrefix(word[2:], "=")
		case word == "--auto" || strings.HasPrefix(word, "--auto="):
			auto = true
		case !strings.HasPrefix(word, "-"):
			args = append(args, word)
		}
	}
	if len(args) < 2 || args[0] != "pr" || args[1] != "merge" {
		return pr, false, nil
	}
	if auto {
		return pr, true, errors.New("auto-merge could merge a later commit than the one reviewed")
	}
	if len(args) > 2 {
		pr.number = args[2]
		if m := prURL.FindStringSubmatch(args[2]); m != nil {
			pr = pullRequest{m[1], m[2]}
		}
	}
	// The directory or GH_REPO may point gh elsewhere, so never guess the repository.
	if !number.MatchString(pr.number) || !repoName.MatchString(pr.repo) {
		return pr, true, errors.New("name the pull request and repository, as gh pr merge NUMBER -R OWNER/REPO")
	}
	return pr, true, nil
}

// splitCommands splits shell text into simple commands and their unquoted words.
func splitCommands(text string) ([][]string, error) {
	var commands [][]string
	var words []string
	var word strings.Builder
	inWord := false
	endWord := func() {
		if inWord {
			words = append(words, word.String())
			word.Reset()
			inWord = false
		}
	}
	var quote byte
	for i := 0; i < len(text); i++ {
		c := text[i]
		switch {
		case c == '\\' && quote != '\'':
			i++
			if i == len(text) {
				return nil, errors.New("trailing backslash")
			}
			if text[i] != '\n' {
				word.WriteByte(text[i])
				inWord = true
			}
		case quote != 0:
			if c == quote {
				quote = 0
			} else {
				word.WriteByte(c)
			}
		case c == '\'' || c == '"':
			quote = c
			inWord = true
		case c == '#' && !inWord:
			for i+1 < len(text) && text[i+1] != '\n' {
				i++
			}
		case c == ' ' || c == '\t':
			endWord()
		case strings.IndexByte("\n;&|()`", c) >= 0:
			endWord()
			commands = append(commands, words)
			words = nil
		default:
			word.WriteByte(c)
			inWord = true
		}
	}
	if quote != 0 {
		return nil, errors.New("unclosed quote")
	}
	endWord()
	return append(commands, words), nil
}

// mergeable refuses a pull request whose current head is not green and reviewed.
func mergeable(get func(path string) ([]byte, error), pr pullRequest) error {
	base := "repos/" + pr.repo
	var pull struct{ Head struct{ SHA string } }
	if err := readJSON(get, base+"/pulls/"+pr.number, &pull); err != nil {
		return err
	}
	head := pull.Head.SHA
	if head == "" {
		return fmt.Errorf("could not find the head of pull request %s", pr.number)
	}

	type checkRun struct {
		Name, Status, Conclusion string
		App                      struct{ Slug string }
	}
	runs, err := list[checkRun](get, base+"/commits/"+head+"/check-runs", "check_runs")
	if err != nil {
		return err
	}
	ci := false
	for _, run := range runs {
		if run.Status != "completed" || !slices.Contains([]string{"success", "skipped", "neutral"}, run.Conclusion) {
			return fmt.Errorf("check %q on %s is not green", run.Name, head)
		}
		ci = ci || run.App.Slug == "github-actions" && run.Conclusion == "success"
	}
	// Other apps can report before GitHub Actions has registered its jobs.
	if !ci {
		return fmt.Errorf("GitHub Actions has not passed a check on %s", head)
	}
	var status struct {
		State string
		Total int `json:"total_count"`
	}
	if err := readJSON(get, base+"/commits/"+head+"/status", &status); err != nil {
		return err
	}
	if status.Total > 0 && status.State != "success" {
		return fmt.Errorf("the commit status of %s is %s", head, status.State)
	}

	comments, err := list[struct{ Body string }](get, base+"/issues/"+pr.number+"/comments", "")
	if err != nil {
		return err
	}
	marker := regexp.MustCompile(`<!-- scaffold-review verdict=(pass|fail) sha=` + regexp.QuoteMeta(head) + ` -->`)
	verdict := "missing"
	for _, comment := range comments {
		for _, m := range marker.FindAllStringSubmatch(comment.Body, -1) {
			verdict = m[1]
		}
	}
	if verdict != "pass" {
		return fmt.Errorf("the newest review of %s is %s. Run the stack-reviewer on it and post its report as a pull request comment", head, verdict)
	}
	return nil
}

func readJSON(get func(string) ([]byte, error), path string, into any) error {
	data, err := get(path)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, into)
}

// list reads every page of a GitHub list, which some endpoints nest under key.
func list[T any](get func(string) ([]byte, error), path, key string) ([]T, error) {
	const size = 100
	var all []T
	for page := 1; ; page++ {
		var data json.RawMessage
		if err := readJSON(get, fmt.Sprintf("%s?per_page=%d&page=%d", path, size, page), &data); err != nil {
			return nil, err
		}
		if key != "" {
			var object map[string]json.RawMessage
			if err := json.Unmarshal(data, &object); err != nil {
				return nil, err
			}
			data = object[key]
		}
		var items []T
		if err := json.Unmarshal(data, &items); err != nil {
			return nil, err
		}
		all = append(all, items...)
		if len(items) < size {
			return all, nil
		}
	}
}
