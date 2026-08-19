#!/usr/bin/env bash
# 嚴格模式避免只設定單向 IP 而造成誤判。
set -euo pipefail

# 取得 namespace mapping 與固定的 Iteration 2 測試位址。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
AP_ADDRESS=${AP_ADDRESS:-10.10.0.1/24}
STA_ADDRESS=${STA_ADDRESS:-10.10.0.2/24}

# 共用訊息、dependency 與 root helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 驗證 namespace state 並載入動態介面名稱。
require_root
require_command ip
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"

# replace 讓重複執行保持 idempotent；同時確保 loopback 與 Wi-Fi netdev 都是 UP。
ip -n "$AP_NS" link set lo up
ip -n "$STA_NS" link set lo up
ip -n "$AP_NS" link set dev "$AP_IF" up
ip -n "$STA_NS" link set dev "$STA_IF" up
ip -n "$AP_NS" addr replace "$AP_ADDRESS" dev "$AP_IF"
ip -n "$STA_NS" addr replace "$STA_ADDRESS" dev "$STA_IF"

# 印出兩端實際 address，讓使用者能直接核對獨立 network stack。
ip -n "$AP_NS" -brief addr show dev "$AP_IF"
ip -n "$STA_NS" -brief addr show dev "$STA_IF"
log_info "$AP_NS/$AP_IF configured as $AP_ADDRESS"
log_info "$STA_NS/$STA_IF configured as $STA_ADDRESS"
