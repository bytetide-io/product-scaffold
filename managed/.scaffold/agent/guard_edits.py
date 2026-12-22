"""Block agent edits to secrets and migrations already tracked on the base branch."""
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path(os.environ.get("CLAUDE_PROJECT_DIR", ".")).resolve()
event = json.load(sys.stdin)
name = event.get("tool_input", {}).get("file_path")
if name:
    path = (root / name).resolve()
    if path.name == ".env" or (path.name.startswith(".env.") and path.name != ".env.example"):
        print("Keep secrets out of agent edits.", file=sys.stderr)
        sys.exit(2)
    if path.is_relative_to(root):
        relative = path.relative_to(root).as_posix()
        if relative.startswith(("database/deploy/", "database/revert/", "database/verify/")):
            for branch in ("origin/main", "main"):
                check = subprocess.run(
                    ["git", "-C", str(root), "cat-file", "-e", f"{branch}:{relative}"],
                    capture_output=True,
                )
                if check.returncode == 0:
                    print("Add a new migration to change a script already on main.", file=sys.stderr)
                    sys.exit(2)
