#!/usr/bin/env bash
# 嚴格模式確保 expected failure、trace 與 report 都必須被保存。
set -euo pipefail

# 定義 timestamped wrong-PSK trace directory 與 bounded recorder duration。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
RUN_DIR="$PROJECT_ROOT/logs/traces/wrong_psk/$(date +%Y%m%d-%H%M%S)"
TRACE_DAT="$RUN_DIR/trace.dat"
TRACE_MAX_DURATION=${TRACE_MAX_DURATION:-60}

# 動態選取實際存在的 Wi-Fi event systems。
event_list=$(trace-cmd list -e 2>/dev/null || true)
declare -a EVENT_ARGS=()
grep -Eq '^cfg80211:' <<< "$event_list" && EVENT_ARGS+=(-e cfg80211)
grep -Eq '^mac80211:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211)
grep -Eq '^mac80211_msg:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211_msg)

# recorder cleanup 只使用本專案保存的 trace-cmd PID。
trace_pid=''
stop_trace() { if [[ -n $trace_pid ]] && kill -0 "$trace_pid" 2>/dev/null; then kill -INT "$trace_pid" 2>/dev/null || true; wait "$trace_pid" 2>/dev/null || true; fi; trace_pid=''; rm -f "$STATE_DIR/trace-cmd.pid"; }
cleanup_trace() { local rc=$?; trap - EXIT INT TERM; stop_trace; exit "$rc"; }
trap cleanup_trace EXIT INT TERM

# capability/precondition gate；不具備 tracepoints 時明確 blocked。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { echo '[ERROR] trace-cmd is not installed' >&2; exit 1; }
(( ${#EVENT_ARGS[@]} > 0 )) || { echo '[ERROR] BLOCKED_BY_KERNEL_CONFIGURATION' >&2; exit 1; }
[[ -r $STATE_DIR/namespaces.env ]] || { echo '[ERROR] Run make load and make namespace first' >&2; exit 1; }
mkdir -p "$RUN_DIR" "$STATE_DIR"

# 保存版本/module snapshot。
{ uname -a; hostapd -v 2>&1 || true; wpa_supplicant -v 2>&1 || true; iw --version 2>&1 || true; trace-cmd --version 2>&1 || true; lsmod | grep -E 'cfg80211|mac80211|hwsim' || true; } > "$RUN_DIR/environment.txt"

# 先 trace，再沿用 Iteration 2 真實 wrong-PSK injection 與 pcap 判定。
trace-cmd record -o "$TRACE_DAT" "${EVENT_ARGS[@]}" sleep "$TRACE_MAX_DURATION" > "$RUN_DIR/trace-cmd.log" 2>&1 &
trace_pid=$!
printf '%s\n' "$trace_pid" > "$STATE_DIR/trace-cmd.pid"
sleep 1
kill -0 "$trace_pid" 2>/dev/null || { echo '[ERROR] trace-cmd exited early' >&2; exit 1; }
set +e
"$SCRIPT_DIR/50_test_wrong_psk.sh" 2>&1 | tee "$RUN_DIR/failure-test.txt"
test_rc=${PIPESTATUS[0]}
set -e
stop_trace

# 複製同一次 injection 的 userspace/packet evidence，保留 Iteration 2 原檔。
cp -- "$PROJECT_ROOT/logs/failures/wrong_psk_hostapd.log" "$RUN_DIR/hostapd.log"
cp -- "$PROJECT_ROOT/logs/failures/wrong_psk_supplicant.log" "$RUN_DIR/wpa_supplicant.log"
[[ -r $PROJECT_ROOT/captures/failures/wrong_psk.pcap ]] && cp -- "$PROJECT_ROOT/captures/failures/wrong_psk.pcap" "$RUN_DIR/wrong_psk.pcap"

# 產生 kernel event 統計與「association vs key establishment」整合摘要。
"$SCRIPT_DIR/47_trace_report.sh" "$TRACE_DAT"
python3 "$PROJECT_ROOT/tools/parse_wifi_trace.py" "$RUN_DIR/trace.txt" > "$RUN_DIR/kernel-summary.txt"
python3 "$PROJECT_ROOT/tools/trace_summary.py" --test 'Wrong PSK' --trace "$RUN_DIR/trace.txt" \
    --hostapd "$RUN_DIR/hostapd.log" --supplicant "$RUN_DIR/wpa_supplicant.log" > "$RUN_DIR/summary.txt"
printf '[INFO] Wrong PSK trace artifacts: %s\n' "$RUN_DIR"
trap - EXIT INT TERM
exit "$test_rc"
