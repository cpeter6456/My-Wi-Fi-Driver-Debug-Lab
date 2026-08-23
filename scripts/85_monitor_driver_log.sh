#!/usr/bin/env bash
# 嚴格模式只串流 kernel log，不清空或修改 ring buffer。
set -euo pipefail

# 優先 journalctl 的 kernel follow；不可用時退回 dmesg -w。
if command -v journalctl >/dev/null 2>&1; then
    journalctl -k -f -o short-iso | grep --line-buffered 'hwsim-lab:'
else
    dmesg -w | grep --line-buffered 'hwsim-lab:'
fi
