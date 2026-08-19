#!/usr/bin/env bash
# 嚴格模式避免只搬動一個 PHY 後仍繼續執行。
set -euo pipefail

# 固定專案 runtime state 與 namespace mapping 的位置。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
INTERFACES_FILE="$STATE_DIR/interfaces.env"
NAMESPACE_FILE="$STATE_DIR/namespaces.env"

# 共用訊息、dependency 與 root 權限 helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 失敗時只刪除有 project marker 的 namespace；PHY 會隨 namespace teardown 回到 root。
cleanup_on_error() {
    local rc=$?
    trap - EXIT
    if (( rc != 0 )) && [[ -f $STATE_DIR/namespaces_created ]]; then
        ip netns del sta_ns 2>/dev/null || true
        ip netns del ap_ns 2>/dev/null || true
        rm -f "$STATE_DIR/namespaces_created" "$NAMESPACE_FILE"
    fi
    exit "$rc"
}
trap cleanup_on_error EXIT

# namespace 與 PHY relocation 需要 root、ip 與 iw。
require_root
require_command ip
require_command iw
[[ -r $INTERFACES_FILE ]] || { log_error 'Run make load first'; exit 1; }

# 已由本專案完成 namespace 建立時，驗證兩端仍看得到介面後直接成功返回。
if [[ -f $STATE_DIR/namespaces_created && -r $NAMESPACE_FILE ]]; then
    # shellcheck disable=SC1090
    source "$NAMESPACE_FILE"
    if ip netns exec "$AP_NS" iw dev "$AP_IF" info >/dev/null 2>&1 && \
       ip netns exec "$STA_NS" iw dev "$STA_IF" info >/dev/null 2>&1; then
        log_info 'Project namespaces already exist and contain the expected interfaces'
        trap - EXIT
        exit 0
    fi
    log_error 'Project namespace state is stale; run make clean before retrying'
    exit 1
fi

# 固定名稱已存在卻沒有 ownership marker 時拒絕接管，避免刪除其他使用者的 namespace。
for namespace_name in ap_ns sta_ns; do
    if ip netns list | awk '{print $1}' | grep -Fxq "$namespace_name"; then
        log_error "Namespace $namespace_name already exists but is not owned by this project"
        exit 1
    fi
done

# 搬 PHY 前禁止 Iteration 1 daemon 繼續占用介面；請先執行 make clean && make load。
for pid_file in "$STATE_DIR/hostapd.pid" "$STATE_DIR/wpa_supplicant.pid"; do
    if [[ -s $pid_file ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
        log_error "A root-namespace Iteration 1 process is still running: $pid_file"
        log_error 'Run make clean, make load, then make namespace'
        exit 1
    fi
done

# 沿用 Iteration 1 動態選出的 interface，再由 sysfs 取得各自 PHY 名稱。
# shellcheck disable=SC1090
source "$INTERFACES_FILE"
for interface_name in "$AP_IF" "$STA_IF"; do
    [[ -e /sys/class/net/$interface_name/phy80211 ]] || { log_error "Missing PHY for $interface_name"; exit 1; }
done
AP_PHY=$(basename "$(readlink -f "/sys/class/net/$AP_IF/phy80211")")
STA_PHY=$(basename "$(readlink -f "/sys/class/net/$STA_IF/phy80211")")
[[ $AP_PHY != "$STA_PHY" ]] || { log_error 'AP and STA must use different PHYs'; exit 1; }

# 先保存完整 mapping，後續 scripts 不需要猜測 namespace、PHY 或 interface 名稱。
AP_NS=ap_ns
STA_NS=sta_ns
{
    printf 'AP_NS=%q\n' "$AP_NS"
    printf 'STA_NS=%q\n' "$STA_NS"
    printf 'AP_PHY=%q\n' "$AP_PHY"
    printf 'STA_PHY=%q\n' "$STA_PHY"
    printf 'AP_IF=%q\n' "$AP_IF"
    printf 'STA_IF=%q\n' "$STA_IF"
} > "$NAMESPACE_FILE"

# 建立兩個獨立 network stack，marker 表示 cleanup 可以安全刪除它們。
ip netns add "$AP_NS"
ip netns add "$STA_NS"
: > "$STATE_DIR/namespaces_created"
ip -n "$AP_NS" link set lo up
ip -n "$STA_NS" link set lo up

# 將整個 PHY（包含其 Wi-Fi netdev）分別搬入 AP 與 STA namespace。
iw phy "$AP_PHY" set netns name "$AP_NS"
iw phy "$STA_PHY" set netns name "$STA_NS"

# 從各自 namespace 驗證 relocation 結果，並輸出可觀察的 topology。
ip netns exec "$AP_NS" iw dev "$AP_IF" info >/dev/null
ip netns exec "$STA_NS" iw dev "$STA_IF" info >/dev/null
ip netns exec "$AP_NS" iw dev
ip netns exec "$STA_NS" iw dev

# 成功後保留 namespaces 與 mapping，取消錯誤 rollback。
trap - EXIT
log_info "$AP_PHY/$AP_IF moved to $AP_NS"
log_info "$STA_PHY/$STA_IF moved to $STA_NS"
