#!/usr/bin/env bash
# 嚴格模式確保無法取得 event inventory 時不會留下假清單。
set -euo pipefail

# 固定輸出到專案 trace log，並允許從任意 working directory 執行。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
OUTPUT="$PROJECT_ROOT/logs/traces/available_tracepoints.txt"

# tracefs 通常只允許 root 讀取完整 event inventory。
(( EUID == 0 )) || { printf '[ERROR] Run as root\n' >&2; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { printf '[ERROR] trace-cmd is not installed\n' >&2; exit 1; }
mkdir -p "$(dirname "$OUTPUT")"

# 一次取得真實清單，再依 subsystem 前綴分類；不依賴固定 event 名稱。
event_list=$(trace-cmd list -e)
cfg_events=$(grep -E '^cfg80211:' <<< "$event_list" || true)
mac_events=$(grep -E '^(mac80211|mac80211_msg):' <<< "$event_list" || true)

# 螢幕與檔案保存完全相同的 capability evidence。
{
    printf '%s\n' 'Available cfg80211 tracepoints' '================================'
    if [[ -n $cfg_events ]]; then printf '%s\n' "$cfg_events"; else printf '%s\n' 'NOT AVAILABLE'; fi
    printf '\n%s\n' 'Available mac80211 tracepoints' '================================'
    if [[ -n $mac_events ]]; then printf '%s\n' "$mac_events"; else printf '%s\n' 'NOT AVAILABLE'; fi
} | tee "$OUTPUT"

# 至少一個 Wi-Fi subsystem 有 event 才算可繼續；個別缺少只顯示 NOT AVAILABLE。
[[ -n $cfg_events || -n $mac_events ]]
