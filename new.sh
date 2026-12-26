#!/bin/sh
# Create a project from the newest scaffold release and start planning it.
#   curl -fsSL https://raw.githubusercontent.com/bytetide-io/product-scaffold/main/new.sh | sh -s -- my-product "your idea"
# SCAFFOLD_VERSION selects another release. SCAFFOLD_REPO selects another copy of the scaffold.
set -eu

fail() { echo "$*" >&2; exit 1; }

# Run from a function, so a download that stops halfway executes nothing.
main() {
  [ $# -ge 1 ] && [ -n "$1" ] || fail 'usage: new.sh PROJECT [IDEA]'
  case $1 in -*) fail 'usage: new.sh PROJECT [IDEA]' ;; esac
  project=$1
  shift
  idea=$*
  repo=${SCAFFOLD_REPO:-https://github.com/bytetide-io/product-scaffold}

  for tool in git go; do
    command -v "$tool" >/dev/null || fail "Install $tool first, then run this again."
  done
  if [ -e "$project" ] && { [ ! -d "$project" ] || [ -n "$(ls -A "$project")" ]; }; then
    fail "$project already exists. Choose another name."
  fi

  version=${SCAFFOLD_VERSION:-}
  if [ -z "$version" ]; then
    tags=$(git ls-remote --tags --refs --sort=-v:refname "$repo") || fail "Cannot read releases from $repo"
    version=$(printf '%s\n' "$tags" | sed -n 's|.*refs/tags/\(v[0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | head -n 1)
    [ -n "$version" ] || fail "No release found in $repo"
  fi

  echo "Creating $project from Product Scaffold $version"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' HUP INT TERM
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$version" "$repo" "$tmp/source"
  # Releases before the Go CLI cannot be created this way.
  [ -d "$tmp/source/managed/.scaffold/cli" ] || fail "$version is too old for this script. Use v0.2.0 or later."
  go -C "$tmp/source/managed/.scaffold/cli" build -o "$tmp/scaffold" .
  SCAFFOLD_SOURCE="$tmp/source" "$tmp/scaffold" new "$project" "$version"
  rm -rf "$tmp"

  cd -- "$project"
  # The migration checks compare against main, so give it a first commit.
  git add -A
  git commit --quiet -m "Start from Product Scaffold $version" ||
    echo 'The first commit failed. Fix the Git error above, then run: git commit -m "Start from Product Scaffold"' >&2

  missing=
  for tool in docker make node npm; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
  done
  [ -z "$missing" ] || echo "Planning works now. Before running the app, install:$missing"
  echo "To run the sample app: cd \"$project\" && make setup && make up && make web-dev"

  prompt="/new-project${idea:+ $idea}"
  # Claude needs the terminal, because stdin is this script when it is piped to sh.
  # Reuse the terminal behind stdout. macOS cannot wait for input on /dev/tty.
  if command -v claude >/dev/null && [ -t 1 ]; then
    echo 'Opening Claude Code to plan the product'
    claude "$prompt" <&1 ||
      echo "If Claude Code did not open: cd \"$project\", run claude and type: $prompt" >&2
  else
    echo "To plan the product: cd \"$project\", run claude and type: $prompt"
  fi
}

main "$@"
