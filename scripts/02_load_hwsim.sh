#!/usr/bin/env bash
# 啟用 Bash 嚴格模式，避免載入一半後靜默繼續。
set -euo pipefail

# 從 script 位置推導專案根目錄，使 script 可從任意 working directory 執行。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"

# 共用訊息、command 與 root 權限檢查 helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root (for example: sudo make load)'; exit 1; }; }
# 只用記憶體變數追蹤「這一次 invocation」是否載入 module，避免誤用前次 ownership marker。
loaded_this_run=0
# 若本次執行在載入 module 後失敗，只回滾本次由 Lab 載入的 module。
cleanup_on_error() {
    local exit_code=$?
    if (( exit_code != 0 && loaded_this_run == 1 )); then
        modprobe -r mac80211_hwsim >/dev/null 2>&1 || true
        rm -f "$STATE_DIR/module_loaded_by_lab"
    fi
    exit "$exit_code"
}
# EXIT trap 讓上面 rollback 同時涵蓋一般錯誤與嚴格模式中止。
trap cleanup_on_error EXIT

# 在改變 kernel 狀態前確認權限、工具，並建立專案 runtime state 目錄。
require_root
require_command modprobe
require_command iw
mkdir -p "$STATE_DIR"

# 已存在的 module 不納入本專案 ownership；否則明確以 radios=2 載入並留下標記。
if [[ -d /sys/module/mac80211_hwsim ]]; then
    if [[ -f $STATE_DIR/module_loaded_by_lab ]]; then
        log_info 'mac80211_hwsim is already loaded and remains owned by this lab'
    else
        log_warn 'mac80211_hwsim was already loaded; it will not be owned or unloaded by this lab'
    fi
else
    log_info 'Loading mac80211_hwsim with two radios'
    modprobe mac80211_hwsim radios=2
    : > "$STATE_DIR/module_loaded_by_lab"
    loaded_this_run=1
fi

# 等待 udev/sysfs 建立 PHY，並依 driver symlink 計算真正的 hwsim PHY 數量。
for _ in {1..20}; do
    hwsim_count=0
    for phy_path in /sys/class/ieee80211/*; do
        [[ -e $phy_path ]] || continue
        driver_path=$(readlink -f "$phy_path/device/driver" 2>/dev/null || true)
        [[ ${driver_path##*/} == mac80211_hwsim ]] && ((++hwsim_count))
    done
    (( hwsim_count >= 2 )) && break
    sleep 0.1
done

# 少於兩個 radio 無法建立 AP + STA，因此在變更介面前明確失敗。
if (( hwsim_count < 2 )); then
    log_error "Need at least two mac80211_hwsim PHYs; found $hwsim_count"
    exit 1
fi

# 顯示實際 PHY/interface/module topology，留下方便 debug 的終端輸出。
iw dev
iw phy
if command -v lsmod >/dev/null 2>&1; then
    lsmod | grep -E '^(mac80211_hwsim|mac80211|cfg80211)[[:space:]]' || true
fi

# 將動態 interface 選擇與 NetworkManager 隔離交給專用 preparation script。
"$SCRIPT_DIR/04_prepare_interfaces.sh"
# 成功後移除錯誤 rollback trap，避免正常結束時執行多餘處理。
trap - EXIT
log_info 'Two hwsim radios are loaded and interfaces are prepared'
