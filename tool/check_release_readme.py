"""Verify that the README describes the version being built from a release tag."""

import argparse
from pathlib import Path
import re


def matches_release(readme, version, tag, repository):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+", version):
        return False
    if tag != f"v{version.split('+')[0]}":
        return False
    status = f"[Terbit](https://github.com/{repository}/releases/tag/{tag})"
    rows = [line.strip().strip("|").split("|") for line in readme.splitlines()
            if line.lstrip().startswith("|")]
    versions = [row for row in rows if len(row) >= 3 and row[1].strip() == f"`v{version}`"]
    return len(versions) == 1 and versions[0][2].strip() == status


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("repository")
    args = parser.parse_args()
    pubspec = Path("pubspec.yaml").read_text(encoding="utf-8")
    match = re.search(r"^version:\s*(\S+)", pubspec, re.MULTILINE)
    if not match or not matches_release(
        Path("README.md").read_text(encoding="utf-8"), match[1], args.tag, args.repository,
    ):
        parser.exit(1, f"README harus mencatat {args.tag} sebagai Terbit dengan tautan rilisnya.\n")


if __name__ == "__main__":
    main()
