#!/usr/bin/env bash
# 嚴格模式確保 failure test 的 artifact 或判定步驟不會被跳過。
set -euo pipefail

# 定義 namespace state、固定 artifact 路徑與可覆寫 timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
FAILURE_LOG_DIR="$PROJECT_ROOT/logs/failures"
FAILURE_CAPTURE_DIR="$PROJECT_ROOT/captures/failures"
AP_LOG="$FAILURE_LOG_DIR/wrong_psk_hostapd.log"
STA_LOG="$FAILURE_LOG_DIR/wrong_psk_supplicant.log"
PCAP="$FAILURE_CAPTURE_DIR/wrong_psk.pcap"
TEST_TIMEOUT=${TEST_TIMEOUT:-20}

# 共用輸出與安全停止 project PID helper。
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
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

# 將舊 pcap 改名保存，避免 failure test 覆蓋先前證據。
preserve_old_capture() {
    if [[ -e $PCAP ]]; then
        mv -- "$PCAP" "${PCAP%.pcap}-$(date +%Y%m%d-%H%M%S).pcap"
    fi
}

# 停止 capture child 並等待 wrapper flush/關閉 pcap。
capture_wrapper_pid=''
stop_capture() {
    if [[ -s $STATE_DIR/tcpdump.pid ]]; then
        kill -INT "$(cat "$STATE_DIR/tcpdump.pid")" 2>/dev/null || true
    fi
    [[ -n $capture_wrapper_pid ]] && wait "$capture_wrapper_pid" 2>/dev/null || true
    capture_wrapper_pid=''
}

# 無論測試在哪一步中止，都只清理本測試建立的 capture/AP/STA。
cleanup_test() {
    local rc=$?
    trap - EXIT INT TERM
    stop_capture
    stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid" || true
    stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid" || true
    exit "$rc"
}
trap cleanup_test EXIT INT TERM

# Wrong PSK 判定依賴 tshark 對真實 Authentication/Association/EAPOL frame 解碼。
(( EUID == 0 )) || { log_error 'Run as root'; exit 1; }
for command_name in tshark tcpdump ip iw; do require_command "$command_name"; done
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make load and make namespace first'; exit 1; }
mkdir -p "$FAILURE_LOG_DIR" "$FAILURE_CAPTURE_DIR"
preserve_old_capture
: > "$AP_LOG"
: > "$STA_LOG"

# 清掉前一個 namespace lab daemon，確保 log 與測試狀態只屬於本 case。
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"

# 先開始 capture，再啟動正常 AP 與使用錯誤 PSK 的 STA。
"$SCRIPT_DIR/30_capture_hwsim.sh" "$PCAP" >/dev/null 2>&1 &
capture_wrapper_pid=$!
for _ in {1..30}; do [[ -s $STATE_DIR/tcpdump.pid ]] && break; sleep 0.1; done
[[ -s $STATE_DIR/tcpdump.pid ]] || { log_error 'tcpdump did not start'; exit 1; }
NS_HOSTAPD_LOG="$AP_LOG" "$SCRIPT_DIR/21_start_ns_ap.sh"
NS_SUPPLICANT_LOG="$STA_LOG" \
NS_SUPPLICANT_CONFIG="$PROJECT_ROOT/config/failures/wrong_psk_wpa_supplicant.conf" \
    "$SCRIPT_DIR/22_start_ns_sta.sh"

# 等待真實 supplicant failure/timeout；錯誤密碼不應出現 CONNECTED。
for ((second=0; second<TEST_TIMEOUT; second++)); do
    grep -Eq 'WRONG_KEY|pre-shared key may be incorrect|SSID-TEMP-DISABLED|4-Way Handshake failed' "$STA_LOG" 2>/dev/null && break
    sleep 1
done
stop_pid_file wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
stop_capture

# 從 pcap status code 判定 Authentication 與 Association，並確認實際有 EAPOL 嘗試。
auth_count=$(tshark -r "$PCAP" -Y 'wlan.fc.type_subtype == 0x0b && wlan.fixed.auth_seq == 0x0002 && wlan.fixed.status_code == 0' -T fields -e frame.number 2>/dev/null | wc -l)
assoc_count=$(tshark -r "$PCAP" -Y 'wlan.fc.type_subtype == 0x01 && wlan.fixed.status_code == 0' -T fields -e frame.number 2>/dev/null | wc -l)
eapol_count=$(tshark -r "$PCAP" -Y eapol -T fields -e frame.number 2>/dev/null | wc -l)
scan_count=$(tshark -r "$PCAP" -Y 'wlan.fc.type_subtype == 0x04 || wlan.fc.type_subtype == 0x05' -T fields -e frame.number 2>/dev/null | wc -l)
connected_count=$(grep -c 'CTRL-EVENT-CONNECTED' "$STA_LOG" 2>/dev/null || true)

# 整體 PASS 代表預期 failure injection 成立，不代表 STA 成功連線。
auth_result=FAIL; (( auth_count > 0 )) && auth_result=PASS
assoc_result=FAIL; (( assoc_count > 0 )) && assoc_result=PASS
scan_result=FAIL; (( scan_count > 0 )) && scan_result=PASS
security_result='UNKNOWN'
overall=FAIL
if (( eapol_count > 0 && connected_count == 0 )); then security_result='FAIL (expected)'; fi
if [[ $scan_result == PASS && $auth_result == PASS && $assoc_result == PASS && $security_result == 'FAIL (expected)' ]]; then overall=PASS; fi

# 使用統一格式回報可稽核的 frame counts 與測試結論。
printf '%s\n' '=================================' 'Wi-Fi Failure Injection Test' '================================='
printf 'Test:\nWrong PSK\n\nScan:\n%s (%d probe frame)\n\nAuthentication:\n%s (%d response)\n\n' "$scan_result" "$scan_count" "$auth_result" "$auth_count"
printf 'Association:\n%s (%d successful response)\n\n' "$assoc_result" "$assoc_count"
printf 'Security handshake:\n%s (%d EAPOL frame, %d CONNECTED event)\n\nOverall:\n%s\n' "$security_result" "$eapol_count" "$connected_count" "$overall"
printf '%s\n' '================================='

# 正常結束前停止 AP 並取消 generic cleanup trap；FAIL 以 non-zero 回報。
stop_pid_file hostapd "$STATE_DIR/hostapd-ap_ns.pid"
trap - EXIT INT TERM
[[ $overall == PASS ]]
