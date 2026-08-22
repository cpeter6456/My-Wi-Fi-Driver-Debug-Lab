#!/usr/bin/env python3
"""整合 kernel trace、hostapd、supplicant 與 iw evidence 產生保守摘要。"""

# 只使用 standard library，並重用同目錄 parser 的分類邏輯。
from __future__ import annotations

import argparse
import pathlib
import sys

from parse_wifi_trace import parse_trace


def read_optional(path: pathlib.Path | None) -> str:
    """缺少 optional evidence 時回傳空字串，讓結果顯示 UNKNOWN 而非猜測。"""
    if path is None or not path.is_file():
        return ""
    return path.read_text(encoding="utf-8", errors="replace")


def observed(condition: bool, available: bool = True) -> str:
    """統一三態輸出。"""
    if not available:
        return "UNKNOWN"
    return "OBSERVED" if condition else "NOT OBSERVED"


def main() -> int:
    """從各層 evidence 判斷可直接支持的 connection state。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", default="Wi-Fi Connection")
    parser.add_argument("--trace", type=pathlib.Path, required=True)
    parser.add_argument("--hostapd", type=pathlib.Path)
    parser.add_argument("--supplicant", type=pathlib.Path)
    parser.add_argument("--sta-link", type=pathlib.Path)
    parser.add_argument("--ap-station", type=pathlib.Path)
    args = parser.parse_args()

    trace_text = read_optional(args.trace)
    hostapd = read_optional(args.hostapd)
    supplicant = read_optional(args.supplicant)
    sta_link = read_optional(args.sta_link)
    ap_station = read_optional(args.ap_station)
    parsed = parse_trace(trace_text)
    counts = parsed["counts"]

    # Association 可由兩個 userspace daemon 或 AP station dump 直接觀察。
    association = any(
        marker.lower() in (hostapd + "\n" + supplicant).lower()
        for marker in ("associated", "association response", "ctrl-event-assoc")
    ) or "Station " in ap_station
    connected_count = supplicant.count("CTRL-EVENT-CONNECTED")
    disconnected_count = supplicant.count("CTRL-EVENT-DISCONNECTED")
    link_connected = "Connected to " in sta_link

    # Security 結果只根據明確 connected/failure markers，不由 kernel event 名稱猜測。
    failure_markers = (
        "WRONG_KEY",
        "4-Way Handshake failed",
        "pre-shared key may be incorrect",
        "SSID-TEMP-DISABLED",
    )
    if connected_count > 0 or link_connected:
        security = "SUCCESSFUL"
    elif any(marker.lower() in supplicant.lower() for marker in failure_markers):
        security = "FAILED"
    elif association and supplicant:
        security = "UNKNOWN (associated, no connected event)"
    else:
        security = "UNKNOWN"

    # Test-specific overall 只彙整 evidence，不宣稱某個 kernel function 是根因。
    test_lower = args.test.lower()
    if "wrong psk" in test_lower:
        overall = "PASS" if association and connected_count == 0 and security.startswith("FAILED") else "FAIL/UNKNOWN"
    elif "restart" in test_lower:
        overall = "PASS" if connected_count >= 2 and disconnected_count >= 1 else "FAIL/UNKNOWN"
    else:
        overall = "PASS" if association and (connected_count > 0 or link_connected) and sum(counts.values()) > 0 else "FAIL/UNKNOWN"

    print("=== Wi-Fi Connection Trace Summary ===")
    print(f"\nTest:\n{args.test}")
    print(f"\nAssociation:\n{observed(association, bool(hostapd or supplicant or ap_station))}")
    print(f"\nConnected event:\n{observed(connected_count > 0 or link_connected, bool(supplicant or sta_link))}")
    print(f"\nDisconnect event:\n{observed(disconnected_count > 0, bool(supplicant))}")
    print(f"\nKernel cfg80211 activity:\n{observed(counts['cfg80211'] > 0, bool(trace_text))}")
    print(f"\nKernel mac80211 activity:\n{observed(counts['mac80211'] > 0, bool(trace_text))}")
    print(f"\nSecurity handshake:\n{security}")
    print(f"\nOverall:\n{overall}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
