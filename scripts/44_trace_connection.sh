#!/usr/bin/env bash
# 嚴格模式與 traps 確保 connection/trace 任一步失敗都能安全收尾。
set -euo pipefail

# 定義 timestamped evidence directory 與有限的 connect/trace timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
RUN_DIR="$PROJECT_ROOT/logs/traces/success/$TIMESTAMP"
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-30}
TRACE_MAX_DURATION=${TRACE_MAX_DURATION:-60}
TRACE_DAT="$RUN_DIR/trace.dat"

# 共用輸出與只針對 project PID file 的安全 process stop。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
stop_pid_file() {
    local expected=$1 pid_file=$2 pid comm
    [[ -s $pid_file ]] || { rm -f "$pid_file"; return; }
    pid=$(cat "$pid_file")
    if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        comm=$(cat "/proc/$pid/comm" 2>/dev/null || true)
        [[ $comm == "$expected" ]] || { log_error "Refusing to stop PID $pid ($comm)"; return 1; }
        kill -TERM "$pid"
        for _ in {1..30}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
}

# 依目前 kernel event inventory 組出 trace-cmd args，不假設 subsystem 一定存在。
event_list=$(trace-cmd list -e 2>/dev/null || true)
declare -a EVENT_ARGS=()
grep -Eq '^cfg80211:' <<< "$event_list" && EVENT_ARGS+=(-e cfg80211)
grep -Eq '^mac80211:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211)
grep -Eq '^mac80211_msg:' <<< "$event_list" && EVENT_ARGS+=(-e mac80211_msg)

# recorder 使用有上限的 sleep command；正常完成時以 INT 提前 flush trace.dat。
trace_pid=''
stop_trace() {
    if [[ -n $trace_pid ]] && kill -0 "$trace_pid" 2>/dev/null; then
        kill -INT "$trace_pid" 2>/dev/null || true
        wait "$trace_pid" 2>/dev/null || true
    fi
    trace_pid=''
    rm -f "$STATE_DIR/trace-cmd.pid"
}

# error/signal path 停止 recorder 與本次啟動的 namespace daemon。
cleanup_test() {
    local rc=$?
    trap - EXIT INT TERM
    stop_trace
    stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid" || true
    stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid" || true
    exit "$rc"
}
trap cleanup_test EXIT INT TERM

# 驗證 root、trace-cmd、namespace mapping 與至少一組真實 Wi-Fi tracepoint。
(( EUID == 0 )) || { log_error 'Run as root'; exit 1; }
command -v trace-cmd >/dev/null 2>&1 || { log_error 'trace-cmd is not installed'; exit 1; }
(( ${#EVENT_ARGS[@]} > 0 )) || { log_error 'BLOCKED_BY_KERNEL_CONFIGURATION: no cfg80211/mac80211 tracepoints'; exit 1; }
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make load and make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
mkdir -p "$RUN_DIR" "$STATE_DIR"

# 保存 userspace/kernel/module 版本，確保每次 trace run 可重現。
{
    uname -a
    hostapd -v 2>&1 || true
    wpa_supplicant -v 2>&1 || true
    iw --version 2>&1 || true
    trace-cmd --version 2>&1 || true
    lsmod | grep -E 'cfg80211|mac80211|hwsim' || true
} > "$RUN_DIR/environment.txt"

# 清除目前 project AP/STA connection，但保留 namespaces 與 hwsim topology。
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"

# 先開始 combined kernel trace，再啟動 AP/STA，避免漏掉 interface/start activity。
trace-cmd record -o "$TRACE_DAT" "${EVENT_ARGS[@]}" sleep "$TRACE_MAX_DURATION" > "$RUN_DIR/trace-cmd.log" 2>&1 &
trace_pid=$!
printf '%s\n' "$trace_pid" > "$STATE_DIR/trace-cmd.pid"
sleep 1
kill -0 "$trace_pid" 2>/dev/null || { log_error 'trace-cmd recorder exited before the test'; exit 1; }

# 使用 Iteration 2 runtime launchers，直接把 -dd userspace logs 寫入本次 run directory。
NS_HOSTAPD_LOG="$RUN_DIR/hostapd.log" "$SCRIPT_DIR/21_start_ns_ap.sh"
NS_SUPPLICANT_LOG="$RUN_DIR/wpa_supplicant.log" "$SCRIPT_DIR/22_start_ns_sta.sh"

# 在有限時間內同時要求 STA connected 與 AP station table 出現 STA MAC。
STA_MAC=$(ip netns exec "$STA_NS" cat "/sys/class/net/$STA_IF/address")
connected=0
station_present=0
for ((second=0; second<CONNECT_TIMEOUT; second++)); do
    ip netns exec "$STA_NS" iw dev "$STA_IF" link > "$RUN_DIR/sta_link.txt" 2>&1 || true
    ip netns exec "$AP_NS" iw dev "$AP_IF" station dump > "$RUN_DIR/ap_station.txt" 2>&1 || true
    grep -q '^Connected to ' "$RUN_DIR/sta_link.txt" && connected=1
    grep -qi "^Station $STA_MAC " "$RUN_DIR/ap_station.txt" && station_present=1
    (( connected == 1 && station_present == 1 )) && break
    sleep 1
done
stop_trace

# 將 binary trace 轉文字，再用兩個 standard-library parser 產生統計與整合 summary。
"$SCRIPT_DIR/47_trace_report.sh" "$TRACE_DAT"
python3 "$PROJECT_ROOT/tools/parse_wifi_trace.py" "$RUN_DIR/trace.txt" > "$RUN_DIR/kernel-summary.txt"
python3 "$PROJECT_ROOT/tools/trace_summary.py" \
    --test 'WPA2 Successful Connection' \
    --trace "$RUN_DIR/trace.txt" --hostapd "$RUN_DIR/hostapd.log" \
    --supplicant "$RUN_DIR/wpa_supplicant.log" --sta-link "$RUN_DIR/sta_link.txt" \
    --ap-station "$RUN_DIR/ap_station.txt" > "$RUN_DIR/summary.txt"

# parser 只計算符合 trace event 格式的 lines，避免把 trace-cmd header 誤算成 kernel activity。
kernel_activity=$(awk -F': ' '/^Total Wi-Fi events:/ {print $2}' "$RUN_DIR/kernel-summary.txt")
overall=FAIL
(( connected == 1 && station_present == 1 && kernel_activity > 0 )) && overall=PASS
printf '\nTrace connection result: %s\nKernel Wi-Fi event lines: %d\nArtifacts: %s\n' "$overall" "$kernel_activity" "$RUN_DIR"

# 成功 run 保留已連線 AP/STA 供人工查看；make clean 仍能依 PID 精準清除。
trap - EXIT INT TERM
[[ $overall == PASS ]]
