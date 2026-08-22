#!/usr/bin/env bash
# 嚴格模式確保 recorder/report 任一步失敗都能被觀察。
set -euo pipefail

# 定義輸出、state 與有限的預設 recording duration。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
OUTPUT_DAT="$PROJECT_ROOT/logs/traces/mac80211.dat"
DURATION=20

# 解析唯一支援的 duration option。
while (( $# > 0 )); do
    case "$1" in
        --duration) [[ $# -ge 2 ]] || { echo 'Missing --duration value' >&2; exit 2; }; DURATION=$2; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ $DURATION =~ ^[1-9][0-9]*$ ]] || { echo '--duration must be a positive integer' >&2; exit 2; }

# 動態決定 mac80211 與 mac80211_msg 哪些 system 可用。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { echo '[ERROR] trace-cmd is not installed' >&2; exit 1; }
event_list=$(trace-cmd list -e 2>/dev/null)
declare -a event_args=()
grep -Eq '^mac80211:' <<< "$event_list" && event_args+=(-e mac80211)
grep -Eq '^mac80211_msg:' <<< "$event_list" && event_args+=(-e mac80211_msg)
(( ${#event_args[@]} > 0 )) || { echo '[SKIP] mac80211 tracepoints are NOT AVAILABLE' >&2; exit 2; }
mkdir -p "$(dirname "$OUTPUT_DAT")" "$STATE_DIR"
[[ -e $OUTPUT_DAT ]] && mv -- "$OUTPUT_DAT" "${OUTPUT_DAT%.dat}-$(date +%Y%m%d-%H%M%S).dat"

# PID/trap 讓 cleanup 能精準停止目前 recorder。
trace_pid=''
cleanup_trace() { local rc=$?; trap - EXIT INT TERM; if [[ -n $trace_pid ]] && kill -0 "$trace_pid" 2>/dev/null; then kill -INT "$trace_pid" 2>/dev/null || true; wait "$trace_pid" 2>/dev/null || true; fi; rm -f "$STATE_DIR/trace-cmd.pid"; exit "$rc"; }
trap cleanup_trace EXIT INT TERM

# mac80211 trace 用於 kernel state/driver API interaction，不是 packet capture。
trace-cmd record -o "$OUTPUT_DAT" "${event_args[@]}" sleep "$DURATION" &
trace_pid=$!
printf '%s\n' "$trace_pid" > "$STATE_DIR/trace-cmd.pid"
wait "$trace_pid"
trace_pid=''
"$SCRIPT_DIR/47_trace_report.sh" --mac80211 "$OUTPUT_DAT"
rm -f "$STATE_DIR/trace-cmd.pid"
trap - EXIT INT TERM
printf '[INFO] mac80211 trace saved: %s\n' "$OUTPUT_DAT"
