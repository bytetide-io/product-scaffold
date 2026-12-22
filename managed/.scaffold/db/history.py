"""Ensure an existing Sqitch plan and its recorded scripts stay append-only."""
import subprocess
import sys


def git(*args):
    return subprocess.check_output(["git", *args])


base = sys.argv[1]
plan_path = "database/sqitch.plan"
previous = git("show", f"{base}:{plan_path}")
current = git("show", f"HEAD:{plan_path}")
if not current.startswith(previous):
    raise SystemExit("Existing Sqitch plan entries changed. Append a new change.")
paths = ["database/deploy", "database/revert", "database/verify", "database/vendor"]
changed = git("diff", "--no-renames", "--name-only", "--diff-filter=MDT", base, "HEAD", "--", *paths)
if changed:
    raise SystemExit("Files from existing migrations changed:\n" + changed.decode())
