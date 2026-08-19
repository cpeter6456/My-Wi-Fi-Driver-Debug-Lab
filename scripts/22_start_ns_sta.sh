#!/usr/bin/env bash
# 嚴格模式確保 namespace STA 啟動錯誤不被忽略。
set -euo pipefail

# 定義專案、runtime config、PID、log 與可覆寫的 supplicant template。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
NS_DIR="$STATE_DIR/ns"
WPA_SUPPLICANT_BIN=${WPA_SUPPLICANT_BIN:-wpa_supplicant}
PID_FILE=${NS_SUPPLICANT_PID_FILE:-"$STATE_DIR/wpa_supplicant-sta_ns.pid"}
LOG_FILE=${NS_SUPPLICANT_LOG:-"$PROJECT_ROOT/logs/supplicant/sta_ns.log"}
CONFIG_TEMPLATE=${NS_SUPPLICANT_CONFIG:-"$PROJECT_ROOT/config/wpa2/wpa_supplicant.conf"}
RUNTIME_CONFIG="$NS_DIR/wpa_supplicant-sta_ns.conf"

# 共用訊息、dependency 與 privilege helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 啟動失敗時只停止這次 PID file 記錄的 supplicant。
cleanup_on_error() { local rc=$?; (( rc == 0 )) || { [[ -s $PID_FILE ]] && kill "$(cat "$PID_FILE")" 2>/dev/null || true; }; exit "$rc"; }
trap cleanup_on_error EXIT

# 驗證 namespace、config 與 dynamic STA mapping。
require_root
require_command ip
require_command "$WPA_SUPPLICANT_BIN"
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make namespace first'; exit 1; }
[[ -r $CONFIG_TEMPLATE ]] || { log_error "Missing supplicant config: $CONFIG_TEMPLATE"; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
ip netns exec "$STA_NS" iw dev "$STA_IF" info >/dev/null 2>&1 || { log_error "$STA_IF is not in $STA_NS"; exit 1; }

# 重複執行不建立第二個 project supplicant。
if [[ -s $PID_FILE ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    log_info "Namespace wpa_supplicant is already running (PID $(cat "$PID_FILE"))"
    trap - EXIT
    exit 0
fi
rm -f "$PID_FILE"

# 產生獨立 runtime config/control directory，不改寫 WPA2 或 failure template。
mkdir -p "$NS_DIR/wpa_ctrl" "$(dirname "$LOG_FILE")"
awk '!/^ctrl_interface=/' "$CONFIG_TEMPLATE" > "$RUNTIME_CONFIG"
{
    printf '\n# Iteration 2 runtime control socket，由 script 動態加入。\n'
    printf 'ctrl_interface=%s\n' "$NS_DIR/wpa_ctrl"
} >> "$RUNTIME_CONFIG"

# 明確重設 managed mode，接著在 sta_ns 以 nl80211 與 -dd 啟動。
ip -n "$STA_NS" link set dev "$STA_IF" down
ip netns exec "$STA_NS" iw dev "$STA_IF" set type managed
ip -n "$STA_NS" link set dev "$STA_IF" up
ip netns exec "$STA_NS" "$WPA_SUPPLICANT_BIN" -B -dd -D nl80211 \
    -P "$PID_FILE" -f "$LOG_FILE" -i "$STA_IF" -c "$RUNTIME_CONFIG"
sleep 1
[[ -s $PID_FILE ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null || {
    log_error "Namespace wpa_supplicant failed; inspect $LOG_FILE"
    exit 1
}

# 成功後取消 rollback；association 由 verify 或後續 scripts 等待確認。
trap - EXIT
log_info "wpa_supplicant started in $STA_NS on $STA_IF (PID $(cat "$PID_FILE"))"
