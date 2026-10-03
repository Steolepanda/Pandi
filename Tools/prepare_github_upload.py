#!/usr/bin/env python3
"""Prepare a source snapshot with fresh, anonymous Git history; never upload it.

Run from anywhere: python3 Tools/prepare_github_upload.py
Review the output before publishing. This exporter is not a secret scanner.
"""

import argparse
from datetime import datetime, timezone
import os
from pathlib import Path
import shutil
import subprocess
import zipfile


ROOT = Path(__file__).resolve().parents[1]


def git_env() -> dict:
    # Do not inherit hooks, identity, signing, templates, or repository overrides.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    return env


def git(directory: Path, *args: str, env=None) -> bytes:
    return subprocess.check_output(
        ["git", "-C", str(directory), *args], env=env or git_env()
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/github-upload/Pandi")
    args = parser.parse_args()
    destination = args.output.resolve()
    archive = destination.with_name(destination.name + "-source.zip")
    if destination.exists() or archive.exists():
        parser.error("Output already exists; choose a new --output path.")

    candidates = sorted(set(filter(None, git(
        ROOT, "ls-files", "--cached", "--others", "--exclude-standard", "-z"
    ).split(b"\0"))))
    ignored = subprocess.run(
        ["git", "-C", str(ROOT), "check-ignore", "--no-index", "-z", "--stdin"],
        input=b"\0".join(candidates) + b"\0", stdout=subprocess.PIPE,
        check=False, env=git_env(),
    )
    if ignored.returncode not in (0, 1):
        raise RuntimeError("Could not verify Git ignore rules.")
    excluded = set(ignored.stdout.split(b"\0"))
    files = []
    for raw in candidates:
        if raw in excluded:
            continue
        relative = Path(os.fsdecode(raw))
        source = ROOT / relative
        if source.is_symlink() or not source.resolve().is_relative_to(ROOT):
            raise ValueError("Refusing to export a symlink or external path.")
        if not source.is_file():
            continue
        if source.stat().st_size >= 100_000_000:
            raise ValueError("A source file exceeds the exporter's 100 MB limit.")
        files.append(relative)

    destination.mkdir(parents=True)
    for relative in files:
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        # copyfile avoids transferring Finder tags, resource forks, or xattrs.
        shutil.copyfile(ROOT / relative, target)

    git(destination, "-c", "init.templateDir=", "init", "-b", "main")
    git(destination, "config", "core.hooksPath", os.devnull)
    git(destination, "config", "user.name", "Pandi Contributors")
    git(destination, "config", "user.email", "contributors@example.invalid")
    git(destination, "config", "commit.gpgsign", "false")
    git(destination, "add", "--all")
    env = git_env()
    timestamp = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S +0000")
    env.update(GIT_AUTHOR_DATE=timestamp, GIT_COMMITTER_DATE=timestamp)
    git(destination, "commit", "-m", "Initial Pandi source release", env=env)

    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as handle:
        for relative in files:
            # Fixed archive metadata, with no original filesystem timestamps.
            info = zipfile.ZipInfo((Path(destination.name) / relative).as_posix())
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            handle.writestr(info, (destination / relative).read_bytes())
    print(f"Prepared {len(files)} files with one anonymous commit on main.")
    print(f"Repository: {destination}")
    print(f"Source ZIP (no Git history): {archive}")
    print("Review this copy before publishing; nothing has been uploaded.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
