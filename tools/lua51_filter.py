#!/usr/bin/env python3
from __future__ import annotations

import json
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
DATASET_DIR = ROOT / "lua5.1-tests"
OUT_DIR = ROOT / "moonluajit" / "testdata" / "lua51"

SUBSET_DISALLOWED = re.compile(
    r"\\b(and|break|for|function|goto|in|nil|or|repeat|until)\\b"
)
SUBSET_ALLOWED_CHARS = re.compile(r"[A-Za-z0-9_\\s\\+\\-\\*/\\(\\);=~<>\\.]\\Z")


def strip_strings_and_comments(code: str) -> str:
    def strip_block_comments(text: str) -> str:
        pattern = re.compile(r"--\\[(=*)\\[.*?\\]\\1\\]", re.S)
        return re.sub(pattern, "", text)

    def strip_line_comments(text: str) -> str:
        return re.sub(r"--[^\\n]*", "", text)

    def strip_long_strings(text: str) -> str:
        pattern = re.compile(r"\\[(=*)\\[.*?\\]\\1\\]", re.S)
        return re.sub(pattern, "", text)

    def strip_quoted_strings(text: str) -> str:
        text = re.sub(r"'([^'\\\\]|\\\\.)*'", "", text)
        return re.sub(r'"([^"\\\\]|\\\\.)*"', "", text)

    code = strip_block_comments(code)
    code = strip_line_comments(code)
    code = strip_long_strings(code)
    code = strip_quoted_strings(code)
    return code


def subset_compatible(clean: str) -> bool:
    if ".." in clean:
        return False
    if SUBSET_DISALLOWED.search(clean):
        return False
    for ch in clean:
        if not SUBSET_ALLOWED_CHARS.match(ch):
            return False
    return True


def main() -> None:
    if not DATASET_DIR.exists():
        raise SystemExit(f"dataset not found: {DATASET_DIR}")
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    files = sorted(DATASET_DIR.glob("*.lua"))
    luajit_compat = [path.name for path in files]
    subset_compat: list[str] = []

    for path in files:
        code = path.read_text(encoding="utf-8", errors="ignore")
        clean = strip_strings_and_comments(code)
        if subset_compatible(clean):
            subset_compat.append(path.name)

    (OUT_DIR / "luajit_compat.txt").write_text(
        "\n".join(luajit_compat) + ("\n" if luajit_compat else ""),
        encoding="utf-8",
    )

    incompat_text = "# none (Lua 5.1 test suite)\n"
    (OUT_DIR / "luajit_incompat.txt").write_text(incompat_text, encoding="utf-8")

    subset_text = "\n".join(subset_compat) + ("\n" if subset_compat else "")
    if not subset_compat:
        subset_text = "# none (current parser/lexer subset)\n"
    (OUT_DIR / "moonluajit_subset.txt").write_text(subset_text, encoding="utf-8")

    report = {
        "dataset_dir": str(DATASET_DIR),
        "total_files": len(files),
        "luajit_compat_count": len(luajit_compat),
        "luajit_incompat_count": 0,
        "moonluajit_subset_count": len(subset_compat),
        "luajit_compat": luajit_compat,
        "luajit_incompat": {},
        "moonluajit_subset": subset_compat,
    }
    (OUT_DIR / "report.json").write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    main()
