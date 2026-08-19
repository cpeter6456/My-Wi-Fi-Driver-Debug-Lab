#!/usr/bin/env bash
# 嚴格模式搭配顯式 if，讓兩個方向都會被測試並彙整結果。
set -euo pipefail

# 定義 namespace state、診斷 log 與可覆寫的 ping 次數/timeout。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
LOG_FILE=${NS_DATA_PATH_LOG:-"$PROJECT_ROOT/logs/namespace_data_path.log"}
PING_COUNT=${PING_COUNT:-5}
PING_TIMEOUT=${PING_TIMEOUT:-10}
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-20}

# 共用訊息、dependency 與 root helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 驗證 namespace mapping 並準備本次完整測試/診斷 log。
require_root
require_command ip
require_command ping
require_command iw
[[ -r $STATE_DIR/namespaces.env ]] || { log_error 'Run make namespace first'; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
mkdir -p "$(dirname "$LOG_FILE")"
: > "$LOG_FILE"

# 在送 IP traffic 前等待 WPA2 association，避免把正常的連線建立時間誤判成 data-path failure。
connected=0
for ((second=0; second<CONNECT_TIMEOUT; second++)); do
    if ip netns exec "$STA_NS" iw dev "$STA_IF" link 2>/dev/null | grep -q '^Connected to '; then
        connected=1
        break
    fi
    sleep 1
done
if (( connected == 0 )); then
    log_error "STA did not associate within $CONNECT_TIMEOUT seconds"
    # 繼續進入雙向測試與 diagnostics，保留完整 failure context。
fi

# 從 STA stack ping AP；-W 限制每個 reply 等待時間，外層 timeout 限制整體測試。
sta_to_ap=FAIL
if timeout "$PING_TIMEOUT" ip netns exec "$STA_NS" ping -c "$PING_COUNT" -W 1 10.10.0.1 | tee -a "$LOG_FILE"; then
    sta_to_ap=PASS
fi

# 從 AP stack 反向 ping STA，證明兩邊都有獨立且可達的 IP stack。
ap_to_sta=FAIL
if timeout "$PING_TIMEOUT" ip netns exec "$AP_NS" ping -c "$PING_COUNT" -W 1 10.10.0.2 | tee -a "$LOG_FILE"; then
    ap_to_sta=PASS
fi

# 任一方向失敗時把 address、route、iw link 與 station table 集中保存。
if [[ $sta_to_ap == FAIL || $ap_to_sta == FAIL ]]; then
    {
        printf '\n=== AP namespace diagnostics ===\n'
        ip -n "$AP_NS" addr
        ip -n "$AP_NS" route
        ip netns exec "$AP_NS" iw dev
        ip netns exec "$AP_NS" iw dev "$AP_IF" station dump
        printf '\n=== STA namespace diagnostics ===\n'
        ip -n "$STA_NS" addr
        ip -n "$STA_NS" route
        ip netns exec "$STA_NS" iw dev
        ip netns exec "$STA_NS" iw dev "$STA_IF" link
    } >> "$LOG_FILE" 2>&1
fi

# 使用固定格式輸出雙向結果；兩邊都成功才回傳 zero。
printf '\nSTA → AP: %s\nAP → STA: %s\n' "$sta_to_ap" "$ap_to_sta"
if [[ $sta_to_ap == PASS && $ap_to_sta == PASS && $connected == 1 ]]; then
    log_info 'Namespace Wi-Fi data path PASS'
else
    log_error "Namespace Wi-Fi data path FAIL; inspect $LOG_FILE"
    exit 1
fi
