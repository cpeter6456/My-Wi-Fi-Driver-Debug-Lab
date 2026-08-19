#!/usr/bin/env bash
# 嚴格模式與有限 timeout 防止 restart test 無限等待。
set -euo pipefail

# 定義 artifacts 與可由環境覆寫的 initial/reconnect timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
AP_LOG="$PROJECT_ROOT/logs/failures/ap_restart_hostapd.log"
STA_LOG="$PROJECT_ROOT/logs/failures/ap_restart_supplicant.log"
PCAP="$PROJECT_ROOT/captures/failures/ap_restart.pcap"
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-20}
RECONNECT_TIMEOUT=${RECONNECT_TIMEOUT:-30}

# 共用錯誤輸出與精準 PID teardown。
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

# 以 namespace 內 iw link 作為目前 connection state 的權威檢查。
is_connected() { ip netns exec "$STA_NS" iw dev "$STA_IF" link 2>/dev/null | grep -q '^Connected to '; }
wait_connected() { local limit=$1; for ((i=0; i<limit; i++)); do is_connected && return 0; sleep 1; done; return 1; }
wait_disconnected() { local limit=$1; for ((i=0; i<limit; i++)); do is_connected || return 0; sleep 1; done; return 1; }

# 管理 failure pcap，保留舊檔並讓 tcpdump 正確 flush。
capture_wrapper_pid=''
stop_capture() { [[ -s $STATE_DIR/tcpdump.pid ]] && kill -INT "$(cat "$STATE_DIR/tcpdump.pid")" 2>/dev/null || true; [[ -n $capture_wrapper_pid ]] && wait "$capture_wrapper_pid" 2>/dev/null || true; capture_wrapper_pid=''; }
cleanup_test() { local rc=$?; trap - EXIT INT TERM; stop_capture; stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid" || true; stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid" || true; exit "$rc"; }
trap cleanup_test EXIT INT TERM

# 驗證 namespace precondition 並載入動態 mapping。
(( EUID == 0 )) || { log_error 'Run as root'; exit 1; }
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make load and make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
mkdir -p "$(dirname "$AP_LOG")" "$(dirname "$PCAP")"
[[ -e $PCAP ]] && mv -- "$PCAP" "${PCAP%.pcap}-$(date +%Y%m%d-%H%M%S).pcap"
: > "$AP_LOG"; : > "$STA_LOG"
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"

# 從乾淨 log 啟動正常 AP/STA，確認 initial connection。
NS_HOSTAPD_LOG="$AP_LOG" "$SCRIPT_DIR/21_start_ns_ap.sh"
NS_SUPPLICANT_LOG="$STA_LOG" "$SCRIPT_DIR/22_start_ns_sta.sh"
initial=FAIL
wait_connected "$CONNECT_TIMEOUT" && initial=PASS
[[ $initial == PASS ]] || { log_error 'Initial namespace connection timed out'; exit 1; }

# 連線成功後開始 capture，接著只停止 project AP PID。
"$SCRIPT_DIR/30_capture_hwsim.sh" "$PCAP" >/dev/null 2>&1 & capture_wrapper_pid=$!
for _ in {1..30}; do [[ -s $STATE_DIR/tcpdump.pid ]] && break; sleep 0.1; done
[[ -s $STATE_DIR/tcpdump.pid ]] || { log_error 'tcpdump did not start'; exit 1; }
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"
disconnect=FAIL
wait_disconnected "$CONNECT_TIMEOUT" && disconnect=PASS

# 用相同 WPA2 runtime template 重啟 AP，讓既有 supplicant 自動 reconnect。
restart=FAIL; reconnect=FAIL
if NS_HOSTAPD_LOG="$AP_LOG" "$SCRIPT_DIR/21_start_ns_ap.sh"; then restart=PASS; fi
if [[ $restart == PASS ]] && wait_connected "$RECONNECT_TIMEOUT"; then reconnect=PASS; fi
stop_capture

# event log 必須同時包含 disconnect 與至少兩次 connected，避免只依瞬間 iw state 誤判。
disconnect_events=$(grep -c 'CTRL-EVENT-DISCONNECTED' "$STA_LOG" 2>/dev/null || true)
connected_events=$(grep -c 'CTRL-EVENT-CONNECTED' "$STA_LOG" 2>/dev/null || true)
event_result=FAIL
(( disconnect_events >= 1 && connected_events >= 2 )) && event_result=PASS
overall=FAIL
[[ $initial == PASS && $disconnect == PASS && $restart == PASS && $reconnect == PASS && $event_result == PASS ]] && overall=PASS

# 統一輸出 restart/reconnect 與 event counters。
printf '%s\n' '=================================' 'Wi-Fi Failure Injection Test' '================================='
printf 'Test:\nAP Restart\n\nInitial connection:\n%s\n\nDisconnect detection:\n%s (%d event)\n\n' "$initial" "$disconnect" "$disconnect_events"
printf 'AP restart:\n%s\n\nSTA reconnect:\n%s (%d total connected events)\n\nOverall:\n%s\n' "$restart" "$reconnect" "$connected_events" "$overall"
printf '%s\n' '================================='

# 測試結束清掉自己的 daemon；namespace 留給下一個 test 或人工檢查。
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"
trap - EXIT INT TERM
[[ $overall == PASS ]]
