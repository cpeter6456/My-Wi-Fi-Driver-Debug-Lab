#!/usr/bin/env python3
"""將 trace-cmd report 文字分類成保守的 Wi-Fi event 統計。"""

# 只使用 Python standard library，避免在 debug VM 額外安裝 package。
from __future__ import annotations

import argparse
import collections
import pathlib
import re
import sys


# trace-cmd report 的 event 欄位通常位於 timestamp 後；保留 system:event 與 event 名稱兩種格式。
EVENT_RE = re.compile(r"\s\d+(?:\.\d+)?:\s+(?P<event>[A-Za-z0-9_:.-]+):")
MAC_RE = re.compile(r"\b(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}\b")
IFACE_FIELD_RE = re.compile(r"\b(?:ifname|interface|dev|name)=([A-Za-z0-9_.:-]+)")
IFACE_COMMON_RE = re.compile(r"\b(?:wlan[A-Za-z0-9_.:-]*|wlp[A-Za-z0-9_.:-]*|hwsim\d+)\b")


def classify_event(event: str, line: str) -> str:
    """依 subsystem/prefix 分類；未知名稱不強行歸因。"""
    lowered = f"{event} {line}".lower()
    if "cfg80211" in lowered or event.startswith(("rdev_", "wiphy_")):
        return "cfg80211"
    if "mac80211" in lowered or event.startswith(
        ("drv_", "sta_state", "api_", "local_", "hw_", "wake_queue", "stop_queue")
    ):
        return "mac80211"
    return "unclassified"


def parse_trace(text: str) -> dict[str, object]:
    """逐行擷取 event、介面與 MAC，不嘗試重建完整 kernel semantics。"""
    subsystem_counts: collections.Counter[str] = collections.Counter()
    subsystem_events: dict[str, collections.Counter[str]] = {
        "cfg80211": collections.Counter(),
        "mac80211": collections.Counter(),
        "unclassified": collections.Counter(),
    }
    interfaces: set[str] = set()
    mac_addresses: set[str] = set()

    for line in text.splitlines():
        match = EVENT_RE.search(line)
        if not match:
            continue
        event = match.group("event")
        subsystem = classify_event(event, line)
        subsystem_counts[subsystem] += 1
        subsystem_events[subsystem][event] += 1
        interfaces.update(IFACE_FIELD_RE.findall(line))
        interfaces.update(IFACE_COMMON_RE.findall(line))
        mac_addresses.update(address.lower() for address in MAC_RE.findall(line))

    return {
        "counts": subsystem_counts,
        "events": subsystem_events,
        "interfaces": sorted(interfaces),
        "mac_addresses": sorted(mac_addresses),
    }


def print_top(title: str, counter: collections.Counter[str], limit: int) -> None:
    """以穩定且容易 diff 的格式顯示 top events。"""
    print(f"\n{title}:")
    if not counter:
        print("  NOT OBSERVED")
        return
    for event, count in counter.most_common(limit):
        print(f"  {event}: {count}")


def main() -> int:
    """解析單一 trace.txt 並輸出 human-readable summary。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace_text", type=pathlib.Path, help="trace-cmd report text")
    parser.add_argument("--top", type=int, default=10, help="每個 subsystem 顯示的 event 數")
    args = parser.parse_args()
    if args.top < 1:
        parser.error("--top must be positive")
    if not args.trace_text.is_file():
        parser.error(f"file not found: {args.trace_text}")

    result = parse_trace(args.trace_text.read_text(encoding="utf-8", errors="replace"))
    counts = result["counts"]
    events = result["events"]
    total = sum(counts.values())

    print("=== Kernel Wi-Fi Trace ===")
    print(f"\nTotal Wi-Fi events: {total}")
    print(f"cfg80211 events: {counts['cfg80211']}")
    print(f"mac80211 events: {counts['mac80211']}")
    print(f"Unclassified enabled events: {counts['unclassified']}")
    print_top("Top cfg80211 events", events["cfg80211"], args.top)
    print_top("Top mac80211 events", events["mac80211"], args.top)
    print_top("Top unclassified events", events["unclassified"], args.top)

    print("\nInterfaces observed:")
    print("  " + (", ".join(result["interfaces"]) or "NOT OBSERVED"))
    print("\nMAC addresses observed:")
    print("  " + (", ".join(result["mac_addresses"]) or "NOT OBSERVED"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
