#!/usr/bin/env bash
# 嚴格模式使 frame evidence 與 WPA2 connection 必須同時被記錄。
set -euo pipefail

# 定義 driver test artifact、namespace state 和有限 connection timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
RUN_DIR="$PROJECT_ROOT/logs/driver/frame_types_$(date +%Y%m%d-%H%M%S)"
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-30}

# 只在 debug module 與 Iteration 2 namespace topology 都存在時執行。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
[[ -r $STATE_DIR/debug_hwsim_loaded && -r $STATE_DIR/namespaces.env ]] || { echo '[ERROR] Load debug hwsim and create namespaces first' >&2; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
mkdir -p "$RUN_DIR"

# 只停止目前 project namespace daemon，保留 PHY/namespace topology 供本次 reconnect 使用。
stop_pid_file() {
    local expected=$1 pid_file=$2 pid comm
    [[ -s $pid_file ]] || { rm -f "$pid_file"; return; }
    pid=$(cat "$pid_file")
    if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        comm=$(cat "/proc/$pid/comm" 2>/dev/null || true)
        [[ $comm == "$expected" ]] || { echo "[ERROR] Refusing PID $pid ($comm)" >&2; return 1; }
        kill -TERM "$pid"
        for _ in {1..30}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
}
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"

# 啟動 fresh WPA2 connection，讓 instrumentation 有機會看到 Beacon/Authentication/Association/Data。
# journalctl 在部分 systemd 版本無法解析含 +08:00 的 ISO 8601 offset；使用其穩定接受的本地時間格式。
start_time=$(date '+%Y-%m-%d %H:%M:%S')
NS_HOSTAPD_LOG="$RUN_DIR/hostapd.log" "$SCRIPT_DIR/21_start_ns_ap.sh"
NS_SUPPLICANT_LOG="$RUN_DIR/wpa_supplicant.log" "$SCRIPT_DIR/22_start_ns_sta.sh"
connected=0
for ((second=0; second<CONNECT_TIMEOUT; second++)); do
    ip netns exec "$STA_NS" iw dev "$STA_IF" link > "$RUN_DIR/sta_link.txt" 2>&1 || true
    grep -q '^Connected to ' "$RUN_DIR/sta_link.txt" && { connected=1; break; }
    sleep 1
done
ip netns exec "$AP_NS" iw dev "$AP_IF" station dump > "$RUN_DIR/ap_station.txt" 2>&1 || true

# 使用 Iteration 2 的固定 IP 設定並送出有限 ICMP，確保本次有真實 802.11 Data-frame evidence。
"$SCRIPT_DIR/23_configure_ip.sh" > "$RUN_DIR/ip_configuration.txt"
data_path=0
if ip netns exec "$STA_NS" ping -c 3 -W 1 10.10.0.1 | tee "$RUN_DIR/ping.txt"; then
    data_path=1
fi

# 收集本次開始後的 kernel log，再以只統計 hwsim-lab schema 的 parser 產生摘要。
if command -v journalctl >/dev/null 2>&1; then journalctl -k --since "$start_time" -o short-iso > "$RUN_DIR/driver.log"; else dmesg > "$RUN_DIR/driver.log"; fi
python3 "$PROJECT_ROOT/tools/parse_hwsim_debug.py" "$RUN_DIR/driver.log" | tee "$RUN_DIR/summary.txt"
management=$(awk -F': ' '/^TX Management:/ {getline; print $1}' "$RUN_DIR/summary.txt")
data=$(awk -F': ' '/^TX Data:/ {getline; print $1}' "$RUN_DIR/summary.txt")

# 不假設每種 subtype 都可從 TX instrumentation point 看到；未觀察到就如實失敗。
printf 'Connection: %s\nData path: %s\nTX management observed: %s\nTX data observed: %s\n' "$([[ $connected == 1 ]] && echo PASS || echo FAIL)" "$([[ $data_path == 1 ]] && echo PASS || echo FAIL)" "${management:-0}" "${data:-0}" | tee -a "$RUN_DIR/summary.txt"
[[ $connected == 1 && $data_path == 1 && ${management:-0} =~ ^[1-9][0-9]*$ && ${data:-0} =~ ^[1-9][0-9]*$ ]] || { echo "[ERROR] Required Management/Data instrumentation not observed: $RUN_DIR" >&2; exit 1; }
echo "[INFO] Frame type test PASS: $RUN_DIR"
