package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"testing"
)

func TestMerges(t *testing.T) {
	for _, command := range []string{
		"ls", "git log --merges", "echo merge", "git merge origin/main", "git merge-base a b",
		"gh pr view 20", "gh api repos/o/r/pulls/20", `git commit -m "Don't merge yet"`,
		"echo 'unclosed", "# don't\nls",
		"gh api repos/o/r/pulls/5/files --jq '.[].filename' | grep cli/merge.go",
		"cat $(pwd)/merge.go", "git switch feature/merge", "gh api repos/o/r/contents/cli/merge.go",
		"gh api repos/o/r/pulls/5 > /tmp/a; git show origin/main:cli/merge.go",
	} {
		if got, err := merges(command); err != nil || len(got) != 0 {
			t.Errorf("%s: got %v, %v", command, got, err)
		}
	}

	const sha = "0123456789abcdef0123456789abcdef01234567"
	pr, other := pullRequest{"o/r", "20", sha}, pullRequest{"a/b", "21", sha}
	// PIN stands for the flag that ties the merge to the reviewed commit.
	pin := func(command string) string {
		return strings.NewReplacer("PIN", "--match-head-commit "+sha, "SHA", "sha="+sha).Replace(command)
	}
	for command, want := range map[string][]pullRequest{
		"gh api -X PUT repos/o/r/pulls/20/merge -f merge_method=squash -f SHA":     {pr},
		"gh api -X PUT https://api.github.com/repos/o/r/pulls/20/merge -f SHA":     {pr},
		"gh api -X PUT repos/o/r/pulls/20/\\\nmerge -f SHA":                        {pr},
		"gh pr merge 20 -R o/r PIN":                                                {pr},
		"gh pr merge --squash 20 -Ro/r PIN":                                        {pr},
		"/usr/bin/gh pr merge 20 --repo=o/r PIN":                                   {pr},
		"gh pr merge 20 -R o/r --match-head-commit=" + sha:                         {pr},
		"gh pr merge https://github.com/o/r/pull/20 PIN":                           {pr},
		"gh -R o/r pr merge 20 --squash PIN":                                       {pr},
		"gh --repo o/r pr merge 20 PIN":                                            {pr},
		"gh pr -R o/r merge 20 PIN":                                                {pr},
		"gh pr --repo=o/r merge 20 PIN":                                            {pr},
		`gh pr merge 20 -R o/r PIN --subject "A-1: a; b && c | d"`:                 {pr},
		`gh pr merge 20 -R o/r -sd PIN --body 'it is "ready"' `:                    {pr},
		"echo merge && gh pr merge 20 -R o/r PIN":                                  {pr},
		"gh pr merge 20 -R o/r PIN && gh pr merge 21 -R a/b PIN":                   {pr, other},
		"gh pr merge 20 -R o/r PIN; gh api -X PUT repos/a/b/pulls/21/merge -f SHA": {pr, other},
		"gh pr checks 20 --watch\ngh pr merge 20 -R o/r PIN":                       {pr},
		"gh pr merge 20 \\\n  -R o/r PIN":                                          {pr},
		"(gh pr merge 20 -R o/r PIN)":                                              {pr},
		"echo $(gh pr merge 20 -R o/r PIN)":                                        {pr},
		"# don't wait\ngh pr merge 20 -R o/r PIN 2>&1 | tail":                      {pr},
	} {
		if got, err := merges(pin(command)); err != nil || !slices.Equal(got, want) {
			t.Errorf("%s: got %v, %v", command, got, err)
		}
	}

	for _, command := range []string{
		"gh pr merge 20 -R o/r PIN --auto", "gh pr merge 20 PIN -R", "gh pr merge --squash -R o/r PIN",
		"gh pr merge a-branch -R o/r PIN", "cd /x && gh pr merge", "gh pr merge 20 PIN", "gh pr merge $N -R o/r PIN",
		"GH_REPO=a/b gh pr merge 20 PIN", "gh pr merge 20 -R $REPO PIN", "gh pr merge -st 19 20 -R o/r PIN",
		"git push && gh pr merge 20 -R o/r", "gh pr merge 20 -R o/r --match-head-commit $(git rev-parse HEAD)",
		"gh api -X PUT repos/o/r/pulls/20/merge", "gh api -X PUT repos/o/r/pulls/20/merge -f sha=$SHA",
		"gh api graphql -f query='mutation { mergePullRequest(input: {}) { clientMutationId } }'",
		"gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {}) { clientMutationId } }'",
		"gh api repos/o/r/merges -f base=main -f head=b",
		"gh api -X PUT repos/{owner}/{repo}/pulls/20/merge -f SHA",
		"gh api -X PUT repos/o/r/pulls/$(cat n)/merge -f SHA",
		"PR=repos/o/r/pulls/20\ngh api $PR\ngh api -X PUT $PR/merge -f SHA",
		`URL=$(gh api 'repos/o/r/pulls?head=o:b' --jq '.[0].url'); gh api -X PUT "$URL/merge" -f SHA`,
		"gh api -X PUT repos/o/r/pulls/20/merge -f SHA; gh api -X PUT repos/o/r/pulls/$N/merge -f SHA",
		"URL=repos/o/r/pulls/5\nRESP=\"$(gh api -X PUT \"$URL/merge\" -f merge_method=squash)\"",
		`echo "merged: $(gh api -X PUT $URL/merge --jq .merged)"`,
		`if [ "$(gh api -X PUT "$URL/merge" --jq .merged)" = true ]; then echo ok; fi`,
		`echo "$(gh api -X PUT "$P/5/merge")"`,
		`timeout 60 bash -c 'gh api -X PUT "$URL/merge"'`,
		"URL=repos/o/r/pulls/20\ngh api -X PUT -f sha=$(git rev-parse HEAD) \"$URL/merge\"",
		"gh api -X PUT -f sha=`git rev-parse HEAD` $URL/merge",
		`gh api -X PUT -f sha=$(gh pr view 20 --json headRefOid -q .headRefOid) "$URL/merge"`,
		`R="$(gh api -X PUT -f sha="$(git rev-parse HEAD)" "$URL/merge")"`,
		"gh pr -R $(gh repo view --json nameWithOwner -q .nameWithOwner) merge 20",
		"gh -R $(cat repo) pr merge 20 PIN",
		"gh api -X PUT $(cat url)/\\\nmerge -f SHA",
		`gh pr comment 5 --body "$(printf "Fixes #12")"; gh pr merge 5 -R o/r PIN`,
		`T="$(printf "%s (#5)" x)"; gh pr merge 5 -R o/r PIN --subject "$T"`,
		"# wait for checks \\\ngh pr merge 5 -R o/r PIN",
		`gh api -X POST "$BASE/merges" -f base=main -f head=x`,
		"curl -X PUT https://api.github.com/repos/o/r/pulls/20/merge",
		`sh -c "gh api -X PUT repos/o/r/pulls/20/merge -f SHA"`,
		`gh pr merge 20 -R o/r PIN --body "unclosed`,
		`sh -c "gh pr merge 20 -R o/r PIN"`,
		`gh pr merge 20 -R o/r PIN; sh -c "gh pr merge 21 -R o/r PIN"`,
		`gh pr merge 20 -R o/r PIN --body "$(gh pr merge 21 -R o/r PIN)"`,
	} {
		if got, err := merges(pin(command)); err == nil {
			t.Errorf("allowed %s as %v", command, got)
		}
	}
}

func TestMergeable(t *testing.T) {
	const passed = `{"name":"check","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}`
	review := func(verdict, sha string) string {
		return fmt.Sprintf("report\n<!-- scaffold-review verdict=%s sha=%s -->", verdict, sha)
	}
	pass, fail := review("pass", "abc"), review("fail", "abc")
	many := slices.Repeat([]string{passed}, 100)
	for name, c := range map[string]struct {
		runs, comments []string
		status         string
		want           string
	}{
		"green and reviewed":      {runs: []string{passed}, comments: []string{pass}},
		"later review passed":     {runs: []string{passed}, comments: []string{fail, pass}},
		"skipped check":           {runs: []string{passed, `{"name":"x","status":"completed","conclusion":"skipped"}`}, comments: []string{pass}},
		"green status":            {runs: []string{passed}, comments: []string{pass}, status: `{"state":"success","total_count":1}`},
		"no review":               {runs: []string{passed}, want: "missing"},
		"review of another head":  {runs: []string{passed}, comments: []string{review("pass", "old")}, want: "missing"},
		"newest review failed":    {runs: []string{passed}, comments: []string{pass, fail}, want: "is fail"},
		"failure on second page":  {runs: []string{passed}, comments: append(slices.Repeat([]string{pass}, 100), fail), want: "is fail"},
		"no checks":               {comments: []string{pass}, want: "GitHub Actions"},
		"only another app":        {runs: []string{`{"name":"x","status":"completed","conclusion":"success","app":{"slug":"other"}}`}, comments: []string{pass}, want: "GitHub Actions"},
		"running":                 {runs: []string{passed, `{"name":"x","status":"in_progress","conclusion":null}`}, comments: []string{pass}, want: "not green"},
		"red":                     {runs: []string{passed, `{"name":"x","status":"completed","conclusion":"failure"}`}, comments: []string{pass}, want: "not green"},
		"red on second page":      {runs: append(many, `{"name":"x","status":"completed","conclusion":"failure"}`), comments: []string{pass}, want: "not green"},
		"red status":              {runs: []string{passed}, comments: []string{pass}, status: `{"state":"failure","total_count":1}`, want: "commit status"},
		"unreadable check status": {runs: []string{passed}, comments: []string{pass}, status: "unavailable", want: "unavailable"},
	} {
		page := func(items []string, path string) string {
			start := 0
			if strings.HasSuffix(path, "&page=2") {
				start = min(100, len(items))
			}
			return "[" + strings.Join(items[start:min(start+100, len(items))], ",") + "]"
		}
		get := func(path string) ([]byte, error) {
			switch endpoint, _, _ := strings.Cut(path, "?"); endpoint {
			case "repos/o/r/pulls/7":
				return []byte(`{"head":{"sha":"abc"}}`), nil
			case "repos/o/r/commits/abc/check-runs":
				return []byte(`{"check_runs":` + page(c.runs, path) + `}`), nil
			case "repos/o/r/commits/abc/status":
				if c.status == "unavailable" {
					return nil, errors.New(c.status)
				}
				if c.status == "" {
					return []byte(`{"state":"pending","total_count":0}`), nil
				}
				return []byte(c.status), nil
			case "repos/o/r/issues/7/comments":
				var bodies []string
				for _, comment := range c.comments {
					body, err := json.Marshal(map[string]string{"body": comment})
					require(t, err)
					bodies = append(bodies, string(body))
				}
				return []byte(page(bodies, path)), nil
			}
			return nil, fmt.Errorf("unexpected path %s", path)
		}
		err := mergeable(get, pullRequest{"o/r", "7", "abc"})
		if c.want == "" && err != nil || c.want != "" && (err == nil || !strings.Contains(err.Error(), c.want)) {
			t.Errorf("%s: expected %q, got %v", name, c.want, err)
		}
		if mergeable(get, pullRequest{"o/r", "7", "old"}) == nil {
			t.Errorf("%s: allowed a commit that is not the head", name)
		}
	}
}
