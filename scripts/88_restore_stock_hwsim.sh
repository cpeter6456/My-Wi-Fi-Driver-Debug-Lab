#!/usr/bin/env bash
# 嚴格模式將 explicit driver experiment 收回到 distro stock module。
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }

# 先用既有 cleanup 停止 project daemon/namespace，再安全卸載有 marker 的 debug module。
"$SCRIPT_DIR/cleanup.sh"
"$SCRIPT_DIR/84_unload_debug_hwsim.sh"

# 以 modprobe 載回系統 module，並顯示 filename/vermagic 供使用者核對。
modprobe mac80211_hwsim radios=2
printf 'Stock module filename: %s\n' "$(modinfo -n mac80211_hwsim)"
printf 'Stock module vermagic: %s\n' "$(modinfo -F vermagic mac80211_hwsim)"
