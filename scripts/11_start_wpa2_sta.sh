#!/usr/bin/env bash
# 嚴格模式確保 supplicant 啟動任一步驟失敗就停止。
set -euo pipefail

# 推導專案路徑；允許用環境變數選擇 binary，但不覆蓋系統安裝。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
WPA_SUPPLICANT_BIN=${WPA_SUPPLICANT_BIN:-wpa_supplicant}

# 共用 logging、dependency 與 root 權限 helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }
# 啟動失敗時只停止本次 project PID file 指向的 supplicant。
cleanup_on_error() { local rc=$?; (( rc == 0 )) || { [[ -f $STATE_DIR/wpa_supplicant.pid ]] && kill "$(cat "$STATE_DIR/wpa_supplicant.pid")" 2>/dev/null || true; }; exit "$rc"; }
trap cleanup_on_error EXIT

# 驗證條件並讀取 prepare script 動態選出的 STA interface。
require_root
require_command "$WPA_SUPPLICANT_BIN"
[[ -r $STATE_DIR/interfaces.env ]] || { log_error 'Run make load first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/interfaces.env"
# 確認介面仍存在，並建立 debug log 與專案 control socket 目錄。
[[ -e /sys/class/net/$STA_IF ]] || { log_error "STA interface disappeared: $STA_IF"; exit 1; }
mkdir -p "$PROJECT_ROOT/logs" "$STATE_DIR/wpa_ctrl"

# 已有本專案 supplicant 存活時不重啟，避免意外中斷既有 association。
if [[ -s $STATE_DIR/wpa_supplicant.pid ]] && kill -0 "$(cat "$STATE_DIR/wpa_supplicant.pid")" 2>/dev/null; then
    log_info "Project wpa_supplicant is already running (PID $(cat "$STATE_DIR/wpa_supplicant.pid"))"
    trap - EXIT
    exit 0
fi
rm -f "$STATE_DIR/wpa_supplicant.pid"

# 先重設 STA 為 managed mode，再用 nl80211、-dd、專案 PID/log/control path 啟動。
ip link set dev "$STA_IF" down
iw dev "$STA_IF" set type managed
ip link set dev "$STA_IF" up
"$WPA_SUPPLICANT_BIN" -B -dd -D nl80211 -P "$STATE_DIR/wpa_supplicant.pid" \
    -f "$PROJECT_ROOT/logs/wpa_supplicant.log" -i "$STA_IF" \
    -c "$PROJECT_ROOT/config/wpa2/wpa_supplicant.conf" \
    -C "$STATE_DIR/wpa_ctrl"
# 等待 daemon 初始化並確認它沒有因設定或 driver 錯誤立即退出。
sleep 1
[[ -s $STATE_DIR/wpa_supplicant.pid ]] && kill -0 "$(cat "$STATE_DIR/wpa_supplicant.pid")" 2>/dev/null || {
    log_error 'wpa_supplicant did not remain running; inspect logs/wpa_supplicant.log'
    exit 1
}
# 成功後取消 rollback trap並回報實際 STA 與 PID。
trap - EXIT
log_info "wpa_supplicant started on $STA_IF (PID $(cat "$STATE_DIR/wpa_supplicant.pid"))"
