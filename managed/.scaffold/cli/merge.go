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

type pullRequest struct{ repo, number, sha string }

const (
	apiForm = "gh api -X PUT repos/OWNER/REPO/pulls/NUMBER/merge -f sha=FULL_SHA"
	prForm  = "gh pr merge NUMBER -R OWNER/REPO --match-head-commit FULL_SHA"
	hint    = ". If the command only mentions a merge, put that text in a file with the Write tool"
)

var (
	mergePath = regexp.MustCompile(`^(?:https://api\.github\.com)?/?repos/([\w.-]+/[\w.-]+)/pulls/(\d+)/merge$`)
	// In text that calls the API, every path ending in /merge must be a merge we parsed.
	callsAPI = regexp.MustCompile(`(?s)\bgh\b.*\bapi\b|pulls/`)
	apiPath  = regexp.MustCompile(`/merge(?:$|[^\w.-])`)
	// These skip the pull request, or merge later when its head may have moved.
	unsafeMerge = regexp.MustCompile(`mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|/auto_merge\b|repos/\S+/merges\b`)
	prMerge     = regexp.MustCompile(`\bpr\s+(?:-\S+\s+(?:[^-\s]\S*\s+)?)*merge\b`)
	maybeMerge  = regexp.MustCompile(`(?s)\b(?:gh|pr|pulls)\b.*merge`)
	prURL       = regexp.MustCompile(`^https://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)$`)
	repoName    = regexp.MustCompile(`^[\w.-]+/[\w.-]+$`)
	number      = regexp.MustCompile(`^\d+$`)
	fullSHA     = regexp.MustCompile(`^[0-9a-f]{40}$`)
	// Combined short flags such as -st hide that the next word is a value.
	hiddenValue = regexp.MustCompile(`^-[^-RbFtA][^-]*[RbFtA]`)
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
				var exit *exec.ExitError
				if errors.As(err, &exit) {
					err = fmt.Errorf("%w %s", err, exit.Stderr)
				}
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
	command = strings.ReplaceAll(command, "\\\n", "") // the shell joins these lines
	if unsafeMerge.MatchString(command) {
		return nil, errors.New("merge one reviewed pull request, as " + prForm + hint)
	}
	commands, err := splitCommands(command)
	if err != nil {
		if maybeMerge.MatchString(command) {
			return nil, fmt.Errorf("could not parse the command (%w)%s", err, hint)
		}
		return nil, nil
	}
	var found []pullRequest
	apiMerges := 0
	for _, words := range commands {
		pr, kind, err := ghMerge(words)
		if err != nil {
			return nil, err
		}
		prMerges := 0
		switch kind {
		case "api":
			apiMerges++
		case "pr":
			prMerges++
		}
		if kind != "" {
			found = append(found, pr)
		}
		// Catches merges inside quotes, such as sh -c "gh pr merge 1".
		if len(prMerge.FindAllString(strings.Join(words, " "), -1)) > prMerges {
			return nil, errors.New("run the merge as a plain command, as " + prForm + hint)
		}
	}
	if callsAPI.MatchString(command) && len(apiPath.FindAllString(command, -1)) > apiMerges {
		return nil, errors.New("write the merge literally, as " + apiForm + hint)
	}
	return found, nil
}

// ghMerge reads one simple command. kind is "api" or "pr" for a merge, else empty.
func ghMerge(words []string) (pr pullRequest, kind string, err error) {
	at := slices.IndexFunc(words, func(w string) bool { return w == "gh" || strings.HasSuffix(w, "/gh") })
	if at < 0 {
		return pr, "", nil
	}
	words = words[at+1:]
	if slices.Contains(words, "api") {
		return apiMerge(words)
	}
	var args []string
	unsafe := false
	for i := 0; i < len(words); i++ {
		word := words[i]
		switch {
		case slices.Contains(valueFlags, word):
			i++
			if i == len(words) {
				break // gh refuses a flag without its value.
			}
			switch word {
			case "-R", "--repo":
				pr.repo = words[i]
			case "--match-head-commit":
				pr.sha = words[i]
			}
		case strings.HasPrefix(word, "--repo="):
			pr.repo = strings.TrimPrefix(word, "--repo=")
		case strings.HasPrefix(word, "--match-head-commit="):
			pr.sha = strings.TrimPrefix(word, "--match-head-commit=")
		case strings.HasPrefix(word, "-R"):
			pr.repo = strings.TrimPrefix(word[2:], "=")
		case word == "--auto" || strings.HasPrefix(word, "--auto=") || hiddenValue.MatchString(word):
			unsafe = true
		case !strings.HasPrefix(word, "-"):
			args = append(args, word)
		}
	}
	if len(args) == 1 && args[0] == "pr" {
		// A $(command) cut the rest off, so this may be a merge.
		return pr, "", errors.New("put the pr subcommand right after gh pr" + hint)
	}
	if len(args) < 2 || args[0] != "pr" || args[1] != "merge" {
		return pr, "", nil
	}
	if len(args) > 2 {
		pr.number = args[2]
		if m := prURL.FindStringSubmatch(args[2]); m != nil {
			pr.repo, pr.number = m[1], m[2]
		}
	}
	// The directory or GH_REPO may point gh elsewhere, so never guess the repository.
	// The commit makes GitHub refuse a head that moved after this check.
	if unsafe || !number.MatchString(pr.number) || !repoName.MatchString(pr.repo) || !fullSHA.MatchString(pr.sha) {
		return pr, "pr", errors.New("write the merge literally, without --auto or combined flags, as " + prForm + hint)
	}
	return pr, "pr", nil
}

func apiMerge(words []string) (pr pullRequest, kind string, err error) {
	for _, word := range words {
		if path, _, _ := strings.Cut(word, "?"); strings.HasSuffix(path, "/merge") {
			kind = "api"
			if m := mergePath.FindStringSubmatch(word); m != nil {
				pr.repo, pr.number = m[1], m[2]
			}
		}
		if sha, ok := strings.CutPrefix(word, "sha="); ok {
			pr.sha = sha
		}
	}
	if kind != "" && (pr.number == "" || !fullSHA.MatchString(pr.sha)) {
		return pr, kind, errors.New("write the merge literally, as " + apiForm)
	}
	return pr, kind, nil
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
	if head != pr.sha {
		return fmt.Errorf("the head of pull request %s is %q, not %s", pr.number, head, pr.sha)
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
