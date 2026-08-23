#!/usr/bin/env bash
# 嚴格模式只卸載由本專案 marker 記錄的 experimental module。
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
[[ -r $STATE_DIR/debug_hwsim_loaded ]] || { echo '[INFO] No project experimental hwsim marker'; exit 0; }
[[ -d /sys/module/mac80211_hwsim ]] || { rm -f "$STATE_DIR/debug_hwsim_loaded"; exit 0; }
refcount=$(awk '/^mac80211_hwsim / {print $3}' /proc/modules)
[[ ${refcount:-1} == 0 ]] || { echo "[ERROR] Experimental module is in use (refcount=$refcount)" >&2; exit 1; }
modprobe -r mac80211_hwsim
rm -f "$STATE_DIR/debug_hwsim_loaded"
echo '[INFO] Experimental mac80211_hwsim unloaded'
