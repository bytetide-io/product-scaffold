#!/bin/sh
# Pipe new.sh to sh in a terminal, as the README does, with a stand-in for
# Claude Code that waits for keyboard input the way its runtime does on macOS.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/claude" <<'PY'
#!/usr/bin/env python3
import os, select, sys
assert os.isatty(0), "stdin is not a terminal"
if hasattr(select, "kqueue"):
    event = select.kevent(0, select.KQ_FILTER_READ, select.KQ_EV_ADD)
    select.kqueue().control([event], 0)
print("claude opened with", sys.argv[1:])
PY
chmod +x "$tmp/bin/claude"
cat > "$tmp/run.sh" <<RUN
cd "$tmp"
export PATH="$tmp/bin:\$PATH"
cat "$root/new.sh" | sh -s -- my-product "a booking app"
RUN
if [ "$(uname)" = Darwin ]; then
  script -q /dev/null sh "$tmp/run.sh" </dev/null >"$tmp/out" 2>&1 || true
else
  script -qec "sh '$tmp/run.sh'" /dev/null </dev/null >"$tmp/out" 2>&1 || true
fi
cat "$tmp/out"
grep -qF "claude opened with ['/new-project a booking app']" "$tmp/out"
