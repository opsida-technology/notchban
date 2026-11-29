#!/usr/bin/env python3
"""Lists Human Review cards that name no human need and, with --apply, moves them to Agent Review.

Walks the KANBAN.md at the root of every trunk checkout under ~/development (a folder whose `.git` is a directory;
worktrees, whose `.git` is a file, are skipped). A Human Review card names a human need when it has a `Needs:` line,
a `needs` metadata key, an "Özgün" mention anywhere, or `"source":"human"`; those are never touched. Dry run by
default. --apply rewrites the files (adding `## Agent Review` before `## Human Review` when missing) and commits
nothing: the board's next agent commits it.

    scripts/kanban-agent-review.py [--root ~/development] [--apply]
"""
import argparse
import json
import os
import re
import sys
from pathlib import Path

SKIP = {"node_modules", ".build", "build", "DerivedData", ".venv", "venv", "dist", "target", ".next", "Pods", "worktrees"}
OWNER = re.compile(r"[ÖO]zg[üu]n", re.IGNORECASE)


def boards(root: Path, depth: int = 4):
    for here, dirs, files in os.walk(root):
        level = len(Path(here).relative_to(root).parts)
        dirs[:] = [] if level >= depth else sorted(d for d in dirs if d not in SKIP and not d.startswith("."))
        if "KANBAN.md" in files and (Path(here) / ".git").is_dir():
            yield Path(here) / "KANBAN.md"


def names_a_human(card: list[str]) -> bool:
    for line in card:
        l = line.strip()
        if l.startswith("Needs:") or OWNER.search(l):
            return True
        if l.startswith("<!-- squawk:") and l.endswith("-->"):
            try:
                meta = json.loads(l[len("<!-- squawk:"):-3])
            except ValueError:
                return True  # unreadable metadata: leave the card to a person
            if meta.get("needs") or meta.get("source") == "human":
                return True
    return False


def split(lines: list[str]):
    """Section name → its cards, each a list of lines with the heading first."""
    sections, current = {}, None
    for line in lines:
        if line.startswith("## "):
            current = line[3:].strip()
            sections.setdefault(current, [])
        elif line.startswith("### ") and current is not None:
            sections[current].append([line])
        elif current is not None and sections[current]:
            sections[current][-1].append(line)
    return sections


def move(lines: list[str], ids: set[str]) -> list[str]:
    out, moving, card = [], [], None
    section = None
    for line in lines:
        if line.startswith("## "):
            section, card = line[3:].strip(), None
        elif line.startswith("### "):
            card = line[4:].split(" — ")[0].strip() if section == "Human Review" else None
        (moving if card in ids else out).append(line)
    while moving and not moving[-1].strip():
        moving.pop()
    if "## Agent Review" not in out:
        at = out.index("## Human Review")
        out[at:at] = ["## Agent Review", ""]
    # end of the Agent Review section: the next "## " heading
    at = out.index("## Agent Review") + 1
    while at < len(out) and not out[at].startswith("## "):
        at += 1
    while at > 0 and not out[at - 1].strip():
        at -= 1
    out[at:at] = [""] + moving + ([""] if at < len(out) and out[at].strip() else [])
    return out


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--root", type=Path, default=Path.home() / "development")
    p.add_argument("--apply", action="store_true", help="move the listed cards (default: list only)")
    args = p.parse_args()
    total = 0
    for path in boards(args.root.expanduser()):
        lines = path.read_text(encoding="utf-8").split("\n")
        if not lines or lines[0].strip() != "# Kanban" or "## Human Review" not in lines:
            continue
        sections = split(lines)
        found = [c for c in sections.get("Human Review", []) if not names_a_human(c)]
        if not found:
            continue
        print(f"{path}")
        for c in found:
            print(f"  {c[0][4:].strip()}")
        total += len(found)
        if args.apply:
            ids = {c[0][4:].split(" — ")[0].strip() for c in found}
            tmp = path.with_suffix(".md.tmp")
            tmp.write_text("\n".join(move(lines, ids)), encoding="utf-8")
            tmp.replace(path)
    print(f"{total} card(s) {'moved to' if args.apply else 'would move to'} Agent Review")
    return 0


if __name__ == "__main__":
    sys.exit(main())
