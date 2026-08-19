#!/usr/bin/env bash
# 嚴格模式：任何錯誤、未定義變數或 pipeline 失敗都立即停止。
set -euo pipefail

# 統一輸出格式，並提供不直接終止程式的 command existence probe。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1; }

declare -A status
required_missing=0

# 檢查單一 command，將 PASS/FAIL 存入 capability table；第二參數可標成 optional。
check_command() {
    local command_name=$1 required=${2:-yes}
    if require_command "$command_name"; then
        status["$command_name"]=PASS
    else
        status["$command_name"]=FAIL
        [[ $required == yes ]] && required_missing=1
    fi
    return 0
}

# 取得目前實際執行中的 kernel release，不硬編碼規格中的版本字串。
kernel_release=$(uname -r)
status[Kernel]=PASS
log_info "Kernel: $kernel_release"

# 檢查 Phase 0～3 所需工具；trace-cmd 只為未來階段提供資訊，不阻擋 baseline。
for command_name in hostapd hostapd_cli wpa_supplicant iw ip ping tcpdump tshark timeout modinfo modprobe grep awk sed; do
    check_command "$command_name"
done
check_command trace-cmd no

# 顯示三個主要 userspace 工具的實際版本，方便重現測試環境。
require_command hostapd && hostapd -v 2>&1 | head -n 1 || true
require_command wpa_supplicant && wpa_supplicant -v 2>&1 | head -n 1 || true
require_command iw && iw --version 2>&1 | head -n 1 || true

# 透過 modinfo 確認 Wi-Fi stack 與虛擬 driver module 可由目前 kernel 提供。
for module_name in mac80211 cfg80211 mac80211_hwsim; do
    if require_command modinfo && modinfo "$module_name" >/dev/null 2>&1; then
        status["$module_name"]=PASS
    else
        status["$module_name"]=FAIL
        required_missing=1
    fi
done

# 從目前 kernel config 顯示 baseline 與未來 debug 所關心的編譯選項。
config_file="/boot/config-$kernel_release"
if [[ -r $config_file ]]; then
    log_info "Kernel configuration: $config_file"
    for option in CONFIG_MAC80211 CONFIG_CFG80211 CONFIG_MAC80211_HWSIM CONFIG_DEBUG_FS CONFIG_TRACING; do
        value=$(grep -E "^${option}=" "$config_file" 2>/dev/null || true)
        printf '  %-28s %s\n' "$option" "${value:-NOT SET}"
    done
else
    log_warn "Cannot read $config_file; kernel config checks are informationally unavailable"
fi

# 檢查 debugfs/tracefs 路徑是否存在；本輪只報告，不會啟動 kernel tracing。
[[ -d /sys/kernel/debug ]] && status[debugfs]=PASS || status[debugfs]=FAIL
[[ -d /sys/kernel/tracing || -d /sys/kernel/debug/tracing ]] && status[tracefs]=PASS || status[tracefs]=FAIL

# 將前面的檢查結果彙整成人類可讀的 capability table。
printf '\n%-28s %s\n' Capability Status
printf '%-28s %s\n' '----------' '------'
for label in Kernel mac80211 cfg80211 mac80211_hwsim hostapd wpa_supplicant iw debugfs tracefs; do
    printf '%-28s %s\n' "$label" "${status[$label]:-UNKNOWN}"
done
printf '%-28s %s\n' 'EHT userspace support' 'NOT TESTED (out of scope)'
printf '%-28s %s\n' 'MLO userspace support' 'NOT TESTED (out of scope)'

# 缺少未來階段工具時只警告，不讓 WPA2 baseline 失敗。
for optional in trace-cmd; do
    if [[ ${status[$optional]} == FAIL ]]; then
        log_warn "$optional is absent (optional for this Phase 0-3 baseline)"
    fi
done

# 任一必要工具或 module 缺少時回傳 non-zero，方便 Makefile/CI 判斷失敗。
if (( required_missing != 0 )); then
    log_error 'One or more baseline requirements failed'
    exit 1
fi
log_info 'Baseline environment checks passed'
