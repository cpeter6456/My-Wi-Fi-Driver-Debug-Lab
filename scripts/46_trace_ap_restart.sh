#!/usr/bin/env bash
# 嚴格模式確保 disconnect/reconnect test 結果與 trace evidence 一致保存。
set -euo pipefail

# 定義 timestamped AP-restart trace directory 與 recorder safety bound。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
RUN_DIR="$PROJECT_ROOT/logs/traces/ap_restart/$(date +%Y%m%d-%H%M%S)"
TRACE_DAT="$RUN_DIR/trace.dat"
TRACE_MAX_DURATION=${TRACE_MAX_DURATION:-90}

# 從 trace-cmd inventory 動態選擇 cfg80211/mac80211 systems。
event_list=$(trace-cmd list -e 2>/dev/null || true)
declare -a EVENT_ARGS=()
grep -Eq '^cfg80211:' <<< "$event_list" && EVENT_ARGS+=(-e cfg80211)
grep -Eq '^mac80211:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211)
grep -Eq '^mac80211_msg:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211_msg)

# Ctrl+C/error 都會停止唯一記錄的 recorder 並讓 trace-cmd flush。
trace_pid=''
stop_trace() { if [[ -n $trace_pid ]] && kill -0 "$trace_pid" 2>/dev/null; then kill -INT "$trace_pid" 2>/dev/null || true; wait "$trace_pid" 2>/dev/null || true; fi; trace_pid=''; rm -f "$STATE_DIR/trace-cmd.pid"; }
cleanup_trace() { local rc=$?; trap - EXIT INT TERM; stop_trace; exit "$rc"; }
trap cleanup_trace EXIT INT TERM

# capability/precondition gate。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { echo '[ERROR] trace-cmd is not installed' >&2; exit 1; }
(( ${#EVENT_ARGS[@]} > 0 )) || { echo '[ERROR] BLOCKED_BY_KERNEL_CONFIGURATION' >&2; exit 1; }
[[ -r $STATE_DIR/namespaces.env ]] || { echo '[ERROR] Run make load and make namespace first' >&2; exit 1; }
mkdir -p "$RUN_DIR" "$STATE_DIR"

# 保存版本與 loaded Wi-Fi module snapshot。
{ uname -a; hostapd -v 2>&1 || true; wpa_supplicant -v 2>&1 || true; iw --version 2>&1 || true; trace-cmd --version 2>&1 || true; lsmod | grep -E 'cfg80211|mac80211|hwsim' || true; } > "$RUN_DIR/environment.txt"

# recorder 包住 Iteration 2 的 initial connect、AP stop、disconnect、restart、reconnect 全流程。
trace-cmd record -o "$TRACE_DAT" "${EVENT_ARGS[@]}" sleep "$TRACE_MAX_DURATION" > "$RUN_DIR/trace-cmd.log" 2>&1 &
trace_pid=$!
printf '%s\n' "$trace_pid" > "$STATE_DIR/trace-cmd.pid"
sleep 1
kill -0 "$trace_pid" 2>/dev/null || { echo '[ERROR] trace-cmd exited early' >&2; exit 1; }
set +e
"$SCRIPT_DIR/51_test_ap_restart.sh" 2>&1 | tee "$RUN_DIR/failure-test.txt"
test_rc=${PIPESTATUS[0]}
set -e
stop_trace

# 保存同一個 restart run 的 userspace log 與 PCAP。
cp -- "$PROJECT_ROOT/logs/failures/ap_restart_hostapd.log" "$RUN_DIR/hostapd.log"
cp -- "$PROJECT_ROOT/logs/failures/ap_restart_supplicant.log" "$RUN_DIR/wpa_supplicant.log"
[[ -r $PROJECT_ROOT/captures/failures/ap_restart.pcap ]] && cp -- "$PROJECT_ROOT/captures/failures/ap_restart.pcap" "$RUN_DIR/ap_restart.pcap"

# 產生 trace event statistics 與 reconnect summary；不推測未被 trace 證明的函式因果。
"$SCRIPT_DIR/47_trace_report.sh" "$TRACE_DAT"
python3 "$PROJECT_ROOT/tools/parse_wifi_trace.py" "$RUN_DIR/trace.txt" > "$RUN_DIR/kernel-summary.txt"
python3 "$PROJECT_ROOT/tools/trace_summary.py" --test 'AP Restart' --trace "$RUN_DIR/trace.txt" \
    --hostapd "$RUN_DIR/hostapd.log" --supplicant "$RUN_DIR/wpa_supplicant.log" > "$RUN_DIR/summary.txt"
printf '[INFO] AP restart trace artifacts: %s\n' "$RUN_DIR"
trap - EXIT INT TERM
exit "$test_rc"
