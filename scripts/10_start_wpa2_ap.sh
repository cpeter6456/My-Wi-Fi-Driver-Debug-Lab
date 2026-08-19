#!/usr/bin/env bash
# 嚴格模式避免 hostapd 啟動流程忽略錯誤。
set -euo pipefail

# 推導專案路徑；HOSTAPD_BIN 可覆寫但預設使用系統 hostapd，不取代系統 binary。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
HOSTAPD_BIN=${HOSTAPD_BIN:-hostapd}

# 共用 logging、dependency 與 root 權限 helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }
# 啟動流程失敗時，只終止本次 PID file 所指向的 project process。
cleanup_on_error() { local rc=$?; (( rc == 0 )) || { [[ -f $STATE_DIR/hostapd.pid ]] && kill "$(cat "$STATE_DIR/hostapd.pid")" 2>/dev/null || true; }; exit "$rc"; }
trap cleanup_on_error EXIT

# 確認執行條件，並載入 prepare script 產生的動態 AP/STA mapping。
require_root
require_command "$HOSTAPD_BIN"
[[ -r $STATE_DIR/interfaces.env ]] || { log_error 'Run make load first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/interfaces.env"
# 防止介面在 prepare 後被移除，並建立 debug log 目錄。
[[ -e /sys/class/net/$AP_IF ]] || { log_error "AP interface disappeared: $AP_IF"; exit 1; }
mkdir -p "$PROJECT_ROOT/logs"

# 若本專案記錄的 hostapd 還活著就視為已完成，讓重複 make ap 保持 idempotent。
if [[ -s $STATE_DIR/hostapd.pid ]] && kill -0 "$(cat "$STATE_DIR/hostapd.pid")" 2>/dev/null; then
    log_info "Project hostapd is already running (PID $(cat "$STATE_DIR/hostapd.pid"))"
    trap - EXIT
    exit 0
fi
rm -f "$STATE_DIR/hostapd.pid"

# 讓 hostapd 接管 AP interface，以 -dd 寫 log、-P 記 PID，並用 -i 注入動態介面名稱。
ip link set dev "$AP_IF" down
"$HOSTAPD_BIN" -B -dd -P "$STATE_DIR/hostapd.pid" -f "$PROJECT_ROOT/logs/hostapd.log" \
    -i "$AP_IF" "$PROJECT_ROOT/config/wpa2/hostapd.conf"
# 等待 daemon 初始化，接著同時確認 PID file 與 process 存活。
sleep 1
[[ -s $STATE_DIR/hostapd.pid ]] && kill -0 "$(cat "$STATE_DIR/hostapd.pid")" 2>/dev/null || {
    log_error "hostapd did not remain running; inspect logs/hostapd.log"
    exit 1
}
# 啟動成功後取消 error trap，避免正常結束觸發 rollback。
trap - EXIT
log_info "hostapd started on $AP_IF (PID $(cat "$STATE_DIR/hostapd.pid"))"
