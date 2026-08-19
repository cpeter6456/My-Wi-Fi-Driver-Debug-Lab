#!/usr/bin/env bash
# 嚴格模式讓任何驗證失敗都能回傳 non-zero。
set -euo pipefail

# 推導專案與 runtime state 路徑。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"

# 共用 logging、dependency、root 與錯誤結束 helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }
cleanup_on_error() { local rc=$?; (( rc == 0 )) || log_error 'WPA2 verification failed'; exit "$rc"; }
trap cleanup_on_error EXIT

# 讀取 preparation 保存的動態 AP/STA mapping。
require_root
require_command iw
[[ -r $STATE_DIR/interfaces.env ]] || { log_error 'Run make load first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/interfaces.env"

# 最多等待 30 秒，要求 iw 同時顯示 Connected 與正確 SSID。
connected=0
for _ in {1..30}; do
    link_output=$(iw dev "$STA_IF" link 2>&1 || true)
    if grep -q '^Connected to ' <<< "$link_output" && grep -q 'SSID: HWSIM_AP' <<< "$link_output"; then
        connected=1
        break
    fi
    sleep 1
done

# 印出 STA link 原始資料，並在 timeout 時給出明確 failure。
printf '%s\n' "$link_output"
(( connected == 1 )) || { log_error "$STA_IF did not connect to HWSIM_AP within 30 seconds"; exit 1; }

# 從 sysfs 取得 STA 真實 MAC，再確認 AP station table 中存在同一個 station。
sta_mac=$(cat "/sys/class/net/$STA_IF/address")
station_output=$(iw dev "$AP_IF" station dump)
printf '%s\n' "$station_output"
grep -qi "^Station $sta_mac " <<< "$station_output" || {
    log_error "$AP_IF station table does not contain $STA_IF ($sta_mac)"
    exit 1
}

# 用 supplicant event log 交叉確認 userspace state machine 曾完成連線。
grep -q 'CTRL-EVENT-CONNECTED' "$PROJECT_ROOT/logs/wpa_supplicant.log" || {
    log_error 'Supplicant log does not contain CTRL-EVENT-CONNECTED'
    exit 1
}
# 所有檢查通過後取消 error trap 並輸出 PASS 摘要。
trap - EXIT
log_info "PASS: $STA_IF is associated with HWSIM_AP and visible on $AP_IF"
