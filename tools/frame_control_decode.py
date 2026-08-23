#!/usr/bin/env python3
"""依 IEEE 802.11 Frame Control 的 type/subtype bits 解碼單一數值。"""

# 僅使用 Python standard library。
from __future__ import annotations

import argparse
import sys


# 管理 frame subtype 對應 IEEE 802.11 的四位 subtype 欄位。
MANAGEMENT = {0: "Association Request", 1: "Association Response", 2: "Reassociation Request", 3: "Reassociation Response", 4: "Probe Request", 5: "Probe Response", 8: "Beacon", 10: "Disassociation", 11: "Authentication", 12: "Deauthentication", 13: "Action", 14: "Action No Ack"}
CONTROL = {7: "Control Wrapper", 8: "Block Ack Request", 9: "Block Ack", 10: "PS-Poll", 11: "RTS", 12: "CTS", 13: "ACK", 14: "CF-End", 15: "CF-End + CF-Ack"}


def main() -> int:
    """解析 little-endian 16-bit Frame Control 表示值，例如 0x0080 是 Beacon。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("frame_control", help="16-bit integer, e.g. 0x0080")
    args = parser.parse_args()
    try:
        fc = int(args.frame_control, 0)
    except ValueError:
        parser.error("frame_control must be an integer such as 0x0080")
    if not 0 <= fc <= 0xFFFF:
        parser.error("frame_control must fit in 16 bits")
    frame_type = (fc >> 2) & 0x3
    subtype = (fc >> 4) & 0xF
    type_name = {0: "Management", 1: "Control", 2: "Data", 3: "Extension"}[frame_type]
    if frame_type == 0: subtype_name = MANAGEMENT.get(subtype, "Reserved")
    elif frame_type == 1: subtype_name = CONTROL.get(subtype, "Reserved")
    elif frame_type == 2: subtype_name = "QoS Data" if subtype & 0x8 else "Data"
    else: subtype_name = "Extension / reserved interpretation"
    print(f"Frame Control: 0x{fc:04x}\nType:\n{type_name}\n\nSubtype:\n{subtype_name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
