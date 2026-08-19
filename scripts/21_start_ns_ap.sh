#!/usr/bin/env bash
# 嚴格模式確保 namespace AP 不會在不完整設定下啟動。
set -euo pipefail

# 定義專案、namespace state、runtime config、PID 與預設 log 路徑。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
NS_DIR="$STATE_DIR/ns"
HOSTAPD_BIN=${HOSTAPD_BIN:-hostapd}
PID_FILE=${NS_HOSTAPD_PID_FILE:-"$STATE_DIR/hostapd-ap_ns.pid"}
LOG_FILE=${NS_HOSTAPD_LOG:-"$PROJECT_ROOT/logs/hostapd/ap_ns.log"}
RUNTIME_CONFIG="$NS_DIR/hostapd-ap_ns.conf"

# 共用訊息、dependency 與 privilege helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 失敗時只停止這次 PID file 記錄的 hostapd。
cleanup_on_error() { local rc=$?; (( rc == 0 )) || { [[ -s $PID_FILE ]] && kill "$(cat "$PID_FILE")" 2>/dev/null || true; }; exit "$rc"; }
trap cleanup_on_error EXIT

# 驗證 namespace mapping 與 binary，再載入動態 AP interface 名稱。
require_root
require_command ip
require_command "$HOSTAPD_BIN"
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
ip netns exec "$AP_NS" iw dev "$AP_IF" info >/dev/null 2>&1 || { log_error "$AP_IF is not in $AP_NS"; exit 1; }

# 重複執行時沿用仍存活的 project AP，不建立第二個 daemon。
if [[ -s $PID_FILE ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    log_info "Namespace hostapd is already running (PID $(cat "$PID_FILE"))"
    trap - EXIT
    exit 0
fi
rm -f "$PID_FILE"

# 從 Iteration 1 template 產生 runtime config，只替換 interface 與 control socket 路徑。
mkdir -p "$NS_DIR/hostapd_ctrl" "$(dirname "$LOG_FILE")"
awk '!/^interface=/ && !/^ctrl_interface=/' "$PROJECT_ROOT/config/wpa2/hostapd.conf" > "$RUNTIME_CONFIG"
{
    printf '\n# Iteration 2 runtime：由 script 動態加入，不修改原始 template。\n'
    printf 'interface=%s\n' "$AP_IF"
    printf 'ctrl_interface=%s\n' "$NS_DIR/hostapd_ctrl"
} >> "$RUNTIME_CONFIG"

# 在 ap_ns 啟動 debug hostapd，PID 仍可由 root namespace 精準管理。
ip netns exec "$AP_NS" "$HOSTAPD_BIN" -B -dd -P "$PID_FILE" -f "$LOG_FILE" "$RUNTIME_CONFIG"
sleep 1
[[ -s $PID_FILE ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null || {
    log_error "Namespace hostapd failed; inspect $LOG_FILE"
    exit 1
}

# 成功後取消 rollback，輸出實際 namespace/interface/PID。
trap - EXIT
log_info "hostapd started in $AP_NS on $AP_IF (PID $(cat "$PID_FILE"))"
