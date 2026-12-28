#!/usr/bin/env python3
"""Check the Markdown docs: relative links resolve, `make` targets exist, nothing private.

Exit 0 when clean, 1 when anything is wrong. Pass --json for a machine-readable result.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".build", "build", "research", ".git", ".swiftpm"}

LINK = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
MAKE = re.compile(r"\bmake ([a-z][a-z0-9-]*)")
PRIVATE = [
    (re.compile(r"/Users/[A-Za-z0-9._-]+/"), "a personal absolute path"),
    (re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[a-z]{2,}"), "an email address"),
]


def markdown_files():
    for path in sorted(ROOT.rglob("*.md")):
        if not SKIP_DIRS & set(path.relative_to(ROOT).parts):
            yield path


def make_targets():
    makefile = ROOT / "Makefile"
    if not makefile.exists():
        return set()
    return set(re.findall(r"^([a-z][a-z0-9-]*):", makefile.read_text(), re.MULTILINE))


def main():
    problems = []
    targets = make_targets()
    files = list(markdown_files())
    for path in files:
        name = str(path.relative_to(ROOT))
        body = path.read_text(encoding="utf-8")
        prose = re.sub(r"```.*?```", "", body, flags=re.DOTALL)
        for target in LINK.findall(prose):
            if re.match(r"[a-z]+:", target) or target.startswith("#"):
                continue
            if not (path.parent / target.split("#")[0]).exists():
                problems.append(f"{name}: broken link {target}")
        for target in set(MAKE.findall(body)):
            if targets and target not in targets:
                problems.append(f"{name}: `make {target}` is not a Makefile target")
        if name != "THIRD_PARTY_NOTICES.md":
            for pattern, what in PRIVATE:
                found = pattern.search(body)
                if found:
                    problems.append(f"{name}: contains {what}: {found.group(0)}")

    summary = {"ok": not problems, "files": len(files), "problems": problems}
    if "--json" in sys.argv:
        print(json.dumps(summary, indent=2))
    else:
        for line in problems:
            print(line)
        print(f"docs: {len(files)} files: {'ok' if summary['ok'] else str(len(problems)) + ' problems'}")
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
