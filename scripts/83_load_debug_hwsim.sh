#!/usr/bin/env bash
# 嚴格模式與 explicit acknowledgement 保護 stock signed module 不被意外替換。
set -euo pipefail

# 固定 experimental module、state marker 與可稽核 load error path。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
MODULE="$PROJECT_ROOT/driver/build/mac80211_hwsim_debug.ko"
ERROR_LOG="$PROJECT_ROOT/logs/driver/module-load-error.txt"

# load 與 module removal 只能由 root 進行。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
[[ ${I_UNDERSTAND_EXPERIMENTAL_MODULE:-0} == 1 ]] || { echo '[ERROR] Set I_UNDERSTAND_EXPERIMENTAL_MODULE=1 explicitly' >&2; exit 2; }
[[ -r $MODULE ]] || { echo "[ERROR] Experimental module missing: $MODULE" >&2; exit 1; }
mkdir -p "$STATE_DIR" "$(dirname "$ERROR_LOG")"

# 顯示 kernel/stock/experimental metadata，並拒絕 vermagic 不相容的 module。
printf 'Running kernel: %s\nStock module: %s\nExperimental module: %s\n' "$(uname -r)" "$(modinfo -n mac80211_hwsim)" "$MODULE"
vermagic=$(modinfo -F vermagic "$MODULE")
printf 'Experimental vermagic: %s\n' "$vermagic"
[[ ${vermagic%% *} == "$(uname -r)" ]] || { echo '[ERROR] vermagic mismatch' >&2; exit 1; }
[[ ! -e $STATE_DIR/namespaces_created && ! -s $STATE_DIR/hostapd.pid && ! -s $STATE_DIR/wpa_supplicant.pid ]] || { echo '[ERROR] Active project Wi-Fi state exists; run make clean first' >&2; exit 1; }

# stock module 必須未被使用才可正常卸載；絕不 force remove。
if [[ -d /sys/module/mac80211_hwsim ]]; then
    refcount=$(awk '/^mac80211_hwsim / {print $3}' /proc/modules)
    [[ ${refcount:-1} == 0 ]] || { echo "[ERROR] Stock module is in use (refcount=$refcount)" >&2; exit 1; }
    modprobe -r mac80211_hwsim
fi

# insmod 只處理指定 .ko，並不會像 modprobe 一樣解析 depends:；先正常載入
# cfg80211/mac80211，避免實驗 hwsim module 缺少 ieee80211_* 與 cfg80211_* symbols。
# 這兩個核心模組可能被系統其他 Wi-Fi 裝置使用，因此本專案不會在此或 cleanup 卸載它們。
for dependency in cfg80211 mac80211; do
    if ! modprobe "$dependency"; then
        {
            printf 'Running kernel: %s\nModule: %s\n' "$(uname -r)" "$MODULE"
            printf 'Failed to load required dependency: %s\n' "$dependency"
            dmesg | tail -n 60
        } > "$ERROR_LOG"
        echo "[ERROR] Could not load required dependency: $dependency; inspect $ERROR_LOG" >&2
        exit 1
    fi
done

# insmod 僅載入 project local file；任何錯誤保存後停止，不回避 signature/symbol checks。
if ! insmod "$MODULE" radios=2 2>"$ERROR_LOG"; then
    { printf 'Running kernel: %s\nModule: %s\n' "$(uname -r)" "$MODULE"; cat "$ERROR_LOG"; dmesg | tail -n 60; } > "$ERROR_LOG.tmp"
    mv "$ERROR_LOG.tmp" "$ERROR_LOG"
    echo "[ERROR] Experimental module load failed; inspect $ERROR_LOG" >&2
    exit 1
fi
printf '%s\n' "$MODULE" > "$STATE_DIR/debug_hwsim_loaded"
modinfo mac80211_hwsim | sed -n '1,20p'
iw dev
