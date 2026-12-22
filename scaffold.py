#!/usr/bin/env python3
"""Create a project or prepare a reviewable scaffold update from a Git release."""

import argparse
import fcntl
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import tempfile
import tarfile

SOURCE = Path(__file__).resolve().parent
LOCK = "scaffold.lock"
RELEASE = re.compile(r"v[0-9]+\.[0-9]+\.[0-9]+")


def git(root, *args):
    result = subprocess.run(["git", "-C", str(root), *args], capture_output=True, check=True)
    return result.stdout


def release(tag, include_starter=False):
    if not RELEASE.fullmatch(tag):
        raise ValueError("Choose a release tag such as v0.1.0.")
    commit = git(SOURCE, "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}").decode().strip()
    trees = ["managed", "starter"] if include_starter else ["managed"]
    archive = git(SOURCE, "archive", commit, *trees)
    files = {}
    with tarfile.open(fileobj=io.BytesIO(archive)) as bundle:
        for item in bundle:
            if item.isdir():
                continue
            tree, _, name = item.name.partition("/")
            path = PurePosixPath(name)
            if (not item.isfile() or path.is_absolute() or ".." in path.parts
                    or not path.parts or path.parts[0] in {".git", LOCK}
                    or name in files or (tree == "managed" and not name.startswith(".scaffold/"))):
                raise ValueError(f"Invalid release file: {item.name}")
            files[name] = (bundle.extractfile(item).read(), bool(item.mode & 0o100))
    return commit, files


def fingerprint(file):
    if file is None:
        return None
    data, executable = file
    return {"sha256": hashlib.sha256(data).hexdigest(), "executable": executable}


def destination(root, name):
    path = PurePosixPath(name)
    if not path.parts or path.is_absolute() or ".." in path.parts or path.parts[0] == ".git":
        raise ValueError(f"Unsafe destination: {name}")
    target = root
    for part in path.parts:
        if target.exists() and not target.is_dir():
            raise ValueError(f"Expected a directory: {target}")
        target = target / part
        if target.is_symlink():
            raise ValueError(f"Refusing to follow a symlink: {target}")
    if target.exists() and not target.is_file():
        raise ValueError(f"Expected a regular file: {target}")
    return target


def write(path, file):
    if file is None:
        path.unlink(missing_ok=True)
        return
    data, executable = file
    path.parent.mkdir(parents=True, exist_ok=True)
    # Replace the directory entry, so updating a hardlinked file cannot mutate another file.
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(data)
            stream.close()
            temporary.chmod(0o755 if executable else 0o644)
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def write_release(args, root, commit, files):
    lock = destination(root, LOCK)
    old = {}
    if args.command == "update":
        old = json.loads(lock.read_text())
        if old["format"] != 1 or not re.fullmatch(r"[a-f0-9]{40,64}", old["commit"]):
            raise ValueError("Unsupported or invalid scaffold.lock.")
        ancestor = subprocess.run(["git", "-C", str(SOURCE), "merge-base", "--is-ancestor",
                                   old["commit"], commit], capture_output=True)
        if ancestor.returncode:
            raise ValueError("Choose a release descended from the installed commit. "
                             "Fetch the full scaffold history if it is missing locally.")
    elif lock.exists():
        raise ValueError("This project already has a scaffold lock. Use update.")

    baseline = old.get("files", {})
    managed = {name: fingerprint(file) for name, file in files.items() if name.startswith(".scaffold/")}
    names = set(baseline) | files.keys()
    if any(not name.startswith(".scaffold/") for name in baseline):
        raise ValueError("Invalid managed path in scaffold.lock.")
    if any(name not in names or not name.startswith(".scaffold/") for name in args.keep):
        raise ValueError("--keep must name a scaffold-managed file.")
    overrides = set(old.get("overrides", [])) | set(args.keep)
    plan, conflicts = [], []
    for name in sorted(names - overrides):
        path = destination(root, name)
        current = fingerprint((path.read_bytes(), bool(path.stat().st_mode & 0o100))) if path.exists() else None
        incoming = fingerprint(files.get(name))
        if current == incoming or (name in baseline and incoming == baseline[name]):
            continue
        if current != baseline.get(name):
            conflicts.append(name)
        else:
            plan.append((path, files.get(name)))
    if conflicts:
        raise ValueError("Local edits overlap this release. No files changed.\n"
                         + "\n".join(f"  {name}" for name in conflicts)
                         + "\nRestore the installed version before applying your edits separately, "
                           "or use --keep PATH to take ownership of that file.")

    for path, file in plan:
        write(path, file)
    data = {"format": 1, "version": args.version, "commit": commit,
            "files": {name: state for name, state in managed.items() if name not in overrides},
            "overrides": sorted(overrides)}
    write(lock, ((json.dumps(data, indent=2, sort_keys=True) + "\n").encode(), False))
    return len(plan)


def run(args):
    root = Path(args.project).resolve()
    commit, files = release(args.version, args.command == "new")
    if args.command == "new":
        if root.exists() and (not root.is_dir() or any(root.iterdir())):
            raise ValueError("Choose an empty destination for a new project.")
        root.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=root.parent) as temporary:
            staged = Path(temporary) / "project"
            staged.mkdir()
            count = write_release(args, staged, commit, files)
            git(staged, "init", "-b", "main")
            staged.replace(root)
    else:
        repo = Path(git(root, "rev-parse", "--show-toplevel").decode().strip()).resolve()
        if repo != root:
            raise ValueError("Use the root of the product Git repository.")
        git_dir = Path(git(root, "rev-parse", "--absolute-git-dir").decode().strip())
        with (git_dir / "scaffold-updater.lock").open("a") as updater:
            fcntl.flock(updater, fcntl.LOCK_EX)
            count = write_release(args, root, commit, files)
    print(f"{args.command}: {root} uses {args.version} ({count} files changed).")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["new", "adopt", "update"])
    parser.add_argument("project")
    parser.add_argument("version")
    parser.add_argument("--keep", action="append", default=[], metavar="PATH")
    args = parser.parse_args()
    try:
        run(args)
    except subprocess.CalledProcessError as error:
        details = error.stderr.decode().strip()
        parser.exit(1, f"Git command failed: {' '.join(error.cmd[3:])}. {details}\n")
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
