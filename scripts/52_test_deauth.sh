#!/usr/bin/env bash
# 嚴格模式讓 deauth command、event 與 pcap 任一缺失都能使測試失敗。
set -euo pipefail

# 定義 artifacts 與可覆寫的連線、斷線及重連 timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
AP_LOG="$PROJECT_ROOT/logs/failures/deauth_hostapd.log"
STA_LOG="$PROJECT_ROOT/logs/failures/deauth_supplicant.log"
PCAP="$PROJECT_ROOT/captures/failures/deauth.pcap"
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-20}
RECONNECT_TIMEOUT=${RECONNECT_TIMEOUT:-30}

# 共用錯誤輸出與 project PID teardown。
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

# 用 iw 與 log event 分別觀察初始/重連狀態及可能非常短暫的 disconnect。
is_connected() { ip netns exec "$STA_NS" iw dev "$STA_IF" link 2>/dev/null | grep -q '^Connected to '; }
wait_connected() { local limit=$1; for ((i=0; i<limit; i++)); do is_connected && return 0; sleep 1; done; return 1; }

# capture cleanup 同時保證 pcap flush，generic trap 只清本測試資源。
capture_wrapper_pid=''
stop_capture() { [[ -s $STATE_DIR/tcpdump.pid ]] && kill -INT "$(cat "$STATE_DIR/tcpdump.pid")" 2>/dev/null || true; [[ -n $capture_wrapper_pid ]] && wait "$capture_wrapper_pid" 2>/dev/null || true; capture_wrapper_pid=''; }
cleanup_test() { local rc=$?; trap - EXIT INT TERM; stop_capture; stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid" || true; stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid" || true; exit "$rc"; }
trap cleanup_test EXIT INT TERM

# 驗證工具與 namespace state；hostapd_cli 必須由目前版本的 help 宣告支援 deauthenticate。
(( EUID == 0 )) || { log_error 'Run as root'; exit 1; }
for command_name in hostapd_cli tshark ip iw; do command -v "$command_name" >/dev/null 2>&1 || { log_error "Missing $command_name"; exit 1; }; done
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make load and make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
hostapd_cli -h 2>&1 | grep -q 'deauthenticate <addr>' || { log_error 'Installed hostapd_cli does not advertise deauthenticate'; exit 1; }

# 建立乾淨 artifacts 並啟動正常 namespace WPA2 connection。
mkdir -p "$(dirname "$AP_LOG")" "$(dirname "$PCAP")"
[[ -e $PCAP ]] && mv -- "$PCAP" "${PCAP%.pcap}-$(date +%Y%m%d-%H%M%S).pcap"
: > "$AP_LOG"; : > "$STA_LOG"
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"
NS_HOSTAPD_LOG="$AP_LOG" "$SCRIPT_DIR/21_start_ns_ap.sh"
NS_SUPPLICANT_LOG="$STA_LOG" "$SCRIPT_DIR/22_start_ns_sta.sh"
initial=FAIL
wait_connected "$CONNECT_TIMEOUT" && initial=PASS
[[ $initial == PASS ]] || { log_error 'Initial namespace connection timed out'; exit 1; }

# 從 STA namespace 讀取真實 MAC，記錄 event baseline，再啟動 capture。
STA_MAC=$(ip netns exec "$STA_NS" cat "/sys/class/net/$STA_IF/address")
disconnect_before=$(grep -c 'CTRL-EVENT-DISCONNECTED' "$STA_LOG" 2>/dev/null || true)
connected_before=$(grep -c 'CTRL-EVENT-CONNECTED' "$STA_LOG" 2>/dev/null || true)
"$SCRIPT_DIR/30_capture_hwsim.sh" "$PCAP" >/dev/null 2>&1 & capture_wrapper_pid=$!
for _ in {1..30}; do [[ -s $STATE_DIR/tcpdump.pid ]] && break; sleep 0.1; done
[[ -s $STATE_DIR/tcpdump.pid ]] || { log_error 'tcpdump did not start'; exit 1; }

# 使用 help 已確認存在的 command；不假設未文件化的 reason= syntax。
cli_output=$(ip netns exec "$AP_NS" hostapd_cli -p "$STATE_DIR/ns/hostapd_ctrl" -i "$AP_IF" deauthenticate "$STA_MAC" 2>&1)
printf 'STA MAC: %s\nhostapd_cli: %s\n' "$STA_MAC" "$cli_output" >> "$AP_LOG"
[[ $cli_output == *OK* ]] || { log_error "hostapd_cli deauthenticate failed: $cli_output"; exit 1; }

# 等待新的 DISCONNECTED event，再要求自動 reconnect 產生新的 CONNECTED event。
disconnect=FAIL
for ((i=0; i<CONNECT_TIMEOUT; i++)); do
    current=$(grep -c 'CTRL-EVENT-DISCONNECTED' "$STA_LOG" 2>/dev/null || true)
    (( current > disconnect_before )) && { disconnect=PASS; break; }
    sleep 1
done
reconnect=FAIL
for ((i=0; i<RECONNECT_TIMEOUT; i++)); do
    current=$(grep -c 'CTRL-EVENT-CONNECTED' "$STA_LOG" 2>/dev/null || true)
    if (( current > connected_before )) && is_connected; then reconnect=PASS; break; fi
    sleep 1
done
stop_capture

# 從真實 pcap 確認 Deauthentication frame，並擷取實際 reason code 保存到 AP log。
deauth_count=$(tshark -r "$PCAP" -Y 'wlan.fc.type_subtype == 0x0c' -T fields -e frame.number 2>/dev/null | wc -l)
reason_codes=$(tshark -r "$PCAP" -Y 'wlan.fc.type_subtype == 0x0c' -T fields -e wlan.fixed.reason_code 2>/dev/null | paste -sd, -)
printf 'Deauthentication frames: %d\nReason code(s): %s\n' "$deauth_count" "${reason_codes:-unknown}" >> "$AP_LOG"
deauth=FAIL; (( deauth_count > 0 )) && deauth=PASS
overall=FAIL
[[ $initial == PASS && $deauth == PASS && $disconnect == PASS && $reconnect == PASS ]] && overall=PASS

# 統一輸出 trigger、disconnect、reconnect 與實際 reason code。
printf '%s\n' '=================================' 'Wi-Fi Failure Injection Test' '================================='
printf 'Test:\nDeauthentication\n\nSTA MAC:\n%s\n\nInitial connection:\n%s\n\n' "$STA_MAC" "$initial"
printf 'Deauthentication:\n%s (reason: %s)\n\nDisconnect event:\n%s\n\nReconnect:\n%s\n\nOverall:\n%s\n' "$deauth" "${reason_codes:-unknown}" "$disconnect" "$reconnect" "$overall"
printf '%s\n' '================================='

# 測試結束停止自己的 daemon，但保留 namespaces 與 artifacts。
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"
trap - EXIT INT TERM
[[ $overall == PASS ]]
