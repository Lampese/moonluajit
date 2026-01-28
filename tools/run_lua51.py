#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
MODULE_DIR = ROOT / "moonluajit"
TEST_DIR = ROOT / "lua5.1-tests"
LIST_FILE = MODULE_DIR / "testdata" / "lua51" / "luajit_compat.txt"
OUT_FILE = MODULE_DIR / "testdata" / "lua51" / "results.json"


def load_list(path: Path) -> list[str]:
    names = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        names.append(line)
    return names


def run_test(path: Path, use_jit: bool) -> dict:
    cmd = ["moon", "run", "cli", "--", "--strict", "--file", str(path)]
    if use_jit:
        cmd.insert(4, "--jit")
    proc = subprocess.run(
        cmd,
        cwd=str(MODULE_DIR),
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return {
        "name": path.name,
        "exit_code": proc.returncode,
        "stdout": proc.stdout,
        "stderr": proc.stderr,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--list", default=str(LIST_FILE))
    parser.add_argument("--jit", action="store_true")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--filter", default="")
    args = parser.parse_args()

    list_path = Path(args.list)
    names = load_list(list_path)
    if args.filter:
        names = [n for n in names if args.filter in n]
    if args.limit > 0:
        names = names[: args.limit]

    results = []
    passed = 0
    for name in names:
        path = TEST_DIR / name
        result = run_test(path, args.jit)
        ok = result["exit_code"] == 0
        result["ok"] = ok
        if ok:
            passed += 1
        results.append(result)

    report = {
        "list": str(list_path),
        "count": len(results),
        "passed": passed,
        "failed": len(results) - passed,
        "jit": args.jit,
        "results": results,
    }
    OUT_FILE.write_text(json.dumps(report, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
