#!/usr/bin/env bash
# 嚴格模式與 signal trap 確保 Ctrl+C 後 trace-cmd 仍會被收尾。
set -euo pipefail

# 定義固定輸出與預設 duration；不覆寫既有 trace evidence。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
OUTPUT_DAT="$PROJECT_ROOT/logs/traces/cfg80211.dat"
DURATION=20

# 只接受 --duration <positive integer>，避免無限 tracing。
while (( $# > 0 )); do
    case "$1" in
        --duration) [[ $# -ge 2 ]] || { echo 'Missing --duration value' >&2; exit 2; }; DURATION=$2; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ $DURATION =~ ^[1-9][0-9]*$ ]] || { echo '--duration must be a positive integer' >&2; exit 2; }

# 驗證 root、工具與真實 cfg80211 event availability。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { echo '[ERROR] trace-cmd is not installed' >&2; exit 1; }
event_list=$(trace-cmd list -e 2>/dev/null)
grep -Eq '^cfg80211:' <<< "$event_list" || { echo '[SKIP] cfg80211 tracepoints are NOT AVAILABLE' >&2; exit 2; }
mkdir -p "$(dirname "$OUTPUT_DAT")" "$STATE_DIR"
[[ -e $OUTPUT_DAT ]] && mv -- "$OUTPUT_DAT" "${OUTPUT_DAT%.dat}-$(date +%Y%m%d-%H%M%S).dat"

# 保存 trace-cmd PID，signal/cleanup 只操作本專案 recorder。
trace_pid=''
cleanup_trace() {
    local rc=$?
    trap - EXIT INT TERM
    if [[ -n $trace_pid ]] && kill -0 "$trace_pid" 2>/dev/null; then kill -INT "$trace_pid" 2>/dev/null || true; wait "$trace_pid" 2>/dev/null || true; fi
    rm -f "$STATE_DIR/trace-cmd.pid"
    exit "$rc"
}
trap cleanup_trace EXIT INT TERM

# trace-cmd record 追蹤實際存在的整個 cfg80211 event system，sleep 限定時間。
trace-cmd record -o "$OUTPUT_DAT" -e cfg80211 sleep "$DURATION" &
trace_pid=$!
printf '%s\n' "$trace_pid" > "$STATE_DIR/trace-cmd.pid"
wait "$trace_pid"
trace_pid=''

# 使用共用 report script 產生相鄰的 cfg80211.txt。
"$SCRIPT_DIR/47_trace_report.sh" --cfg80211 "$OUTPUT_DAT"
rm -f "$STATE_DIR/trace-cmd.pid"
trap - EXIT INT TERM
printf '[INFO] cfg80211 trace saved: %s\n' "$OUTPUT_DAT"
