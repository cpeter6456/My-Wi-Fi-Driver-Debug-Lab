#!/usr/bin/env bash
# 嚴格模式確保 interface preparation 不會忽略任何失敗。
set -euo pipefail

# 計算固定的專案/state 路徑，並指定 AP/STA mapping 的輸出檔案。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
INTERFACES_FILE="$STATE_DIR/interfaces.env"

# 共用 logging、dependency 與 privilege helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }
# preparation 失敗時補上一個明確錯誤訊息，同時保留原始 exit code。
cleanup_on_error() { local rc=$?; (( rc == 0 )) || log_error 'Interface preparation failed'; exit "$rc"; }
trap cleanup_on_error EXIT

# 介面 type/link 變更需要 root，並依賴 iw 與 ip。
require_root
require_command iw
require_command ip
mkdir -p "$STATE_DIR"

# 從 iw dev 取得候選介面，再用 sysfs driver link 排除實體或其他 Wi-Fi 介面。
declare -a interfaces=()
while IFS= read -r interface_name; do
    [[ -n $interface_name ]] && interfaces+=("$interface_name")
done < <(
    iw dev | awk '$1 == "Interface" { print $2 }' | while IFS= read -r candidate; do
        phy_link=$(readlink -f "/sys/class/net/$candidate/phy80211" 2>/dev/null || true)
        [[ -n $phy_link ]] || continue
        driver_link=$(readlink -f "$phy_link/device/driver" 2>/dev/null || true)
        [[ ${driver_link##*/} == mac80211_hwsim ]] && printf '%s\n' "$candidate"
    done
)

# Baseline 必須有兩個分屬 hwsim PHY 的 Wi-Fi interface。
if (( ${#interfaces[@]} < 2 )); then
    log_error "Need two hwsim Wi-Fi interfaces; found ${#interfaces[@]}"
    exit 1
fi

# 依偵測順序分配 AP/STA，並限制名稱字元以避免 source/command injection。
AP_IF=${interfaces[0]}
STA_IF=${interfaces[1]}
if [[ $AP_IF == "$STA_IF" || ! $AP_IF =~ ^[[:alnum:]_.:-]+$ || ! $STA_IF =~ ^[[:alnum:]_.:-]+$ ]]; then
    log_error 'Unsafe or duplicate interface names discovered'
    exit 1
fi

# 若 NetworkManager 管理選中的 hwsim 介面，只暫停這兩個介面的管理並記錄原狀。
if command -v nmcli >/dev/null 2>&1; then
    touch "$STATE_DIR/nm_restore_managed"
    for interface_name in "$AP_IF" "$STA_IF"; do
        managed=$(nmcli -g GENERAL.NM-MANAGED device show "$interface_name" 2>/dev/null || true)
        if [[ $managed == yes ]]; then
            nmcli device set "$interface_name" managed no
            grep -Fxq "$interface_name" "$STATE_DIR/nm_restore_managed" || \
                printf '%s\n' "$interface_name" >> "$STATE_DIR/nm_restore_managed"
            log_info "Temporarily marked $interface_name unmanaged in NetworkManager"
        fi
    done
    [[ -s $STATE_DIR/nm_restore_managed ]] || rm -f "$STATE_DIR/nm_restore_managed"
fi

# 將 STA 明確設為 managed mode；AP 保持 down，稍後由 hostapd 接管 type/channel。
ip link set dev "$AP_IF" down
ip link set dev "$STA_IF" down
iw dev "$STA_IF" set type managed
ip link set dev "$STA_IF" up

# 使用 shell-safe quoting 保存動態 mapping，供後續 AP/STA/verify scripts source。
{
    printf 'AP_IF=%q\n' "$AP_IF"
    printf 'STA_IF=%q\n' "$STA_IF"
} > "$INTERFACES_FILE"

# 正常結束時取消錯誤 trap，最後輸出本次實際選到的介面。
trap - EXIT
log_info "Selected AP interface: $AP_IF"
log_info "Selected STA interface: $STA_IF"
