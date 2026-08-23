#!/usr/bin/env python3
"""統計 hwsim-lab ratelimited instrumentation 的可觀察 TX/RX frame 類別。"""

# 使用 standard library，接受 journalctl/dmesg 文字輸入。
from __future__ import annotations

import argparse
import collections
import pathlib
import re
import sys


# patch 設計的 log schema：hwsim-lab: TX radio=N type=management subtype=beacon len=N。
EVENT_RE = re.compile(r"hwsim-lab:\s+(TX|RX)\b(?P<fields>.*)")
FIELD_RE = re.compile(r"\b(type|subtype)=([a-z0-9_-]+)")


def main() -> int:
    """只統計實際符合 schema 的 lines；未知或缺失欄位不臆測分類。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=pathlib.Path)
    args = parser.parse_args()
    if not args.log.is_file(): parser.error(f"file not found: {args.log}")
    totals = collections.Counter()
    types: dict[str, collections.Counter[str]] = {"TX": collections.Counter(), "RX": collections.Counter()}
    subtypes: dict[str, collections.Counter[str]] = {"TX": collections.Counter(), "RX": collections.Counter()}
    for line in args.log.read_text(encoding="utf-8", errors="replace").splitlines():
        match = EVENT_RE.search(line)
        if not match: continue
        direction = match.group(1)
        totals[direction] += 1
        fields = dict(FIELD_RE.findall(match.group("fields")))
        if "type" in fields: types[direction][fields["type"]] += 1
        if fields.get("type") == "management" and "subtype" in fields: subtypes[direction][fields["subtype"]] += 1
    print("=== mac80211_hwsim Debug Summary ===")
    print(f"\nTX total:\n{totals['TX']}\n\nRX total:\n{totals['RX']}")
    for direction in ("TX", "RX"):
        for kind in ("management", "control", "data"):
            print(f"\n{direction} {kind.title()}:\n{types[direction][kind]}")
        print(f"\n{direction} Management subtype:")
        if subtypes[direction]:
            for name, count in subtypes[direction].most_common(): print(f"{name}:\n{count}")
        else: print("NOT OBSERVED")
    return 0


if __name__ == "__main__": sys.exit(main())
