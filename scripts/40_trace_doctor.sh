#!/usr/bin/env bash
# 嚴格模式搭配顯式狀態收集，避免 capability probe 因單一缺項提前消失。
set -euo pipefail

# 從目前 kernel 與專案位置取得 config、trace log 及候選 tracefs 路徑。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
KERNEL_CONFIG="/boot/config-$(uname -r)"
TRACE_LOG_DIR="$PROJECT_ROOT/logs/traces"

# 共用訊息 helper；doctor 本身只檢查，不自動 mount、remount 或安裝套件。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }

# 優先選擇標準 tracefs，舊 kernel layout 才退回 debugfs/tracing。
TRACEFS=''
if mountpoint -q /sys/kernel/tracing 2>/dev/null; then
    TRACEFS=/sys/kernel/tracing
elif [[ -d /sys/kernel/debug/tracing ]]; then
    TRACEFS=/sys/kernel/debug/tracing
fi

# 檢查三個必要 kernel config；不可讀或未啟用都記為 FAIL/UNKNOWN。
config_result=PASS
if [[ -r $KERNEL_CONFIG ]]; then
    for option in CONFIG_TRACING CONFIG_EVENT_TRACING CONFIG_FTRACE; do
        value=$(grep -E "^${option}=" "$KERNEL_CONFIG" 2>/dev/null || true)
        printf '%-28s %s\n' "$option" "${value:-NOT SET}"
        [[ $value == "${option}=y" ]] || config_result=FAIL
    done
else
    config_result=UNKNOWN
    log_warn "Cannot read $KERNEL_CONFIG"
fi

# tracefs 存在不等於可 record；tracing_on 必須可由目前 root context 寫入。
tracefs_result=FAIL
tracefs_write_result=FAIL
if [[ -n $TRACEFS ]]; then
    tracefs_result=PASS
    [[ -w $TRACEFS/tracing_on ]] && tracefs_write_result=PASS
fi

# 只有 trace-cmd 存在時才列 event；list 失敗不會被誤報成 subsystem unavailable。
trace_cmd_result=FAIL
event_list=''
if command -v trace-cmd >/dev/null 2>&1; then
    trace_cmd_result=PASS
    event_list=$(trace-cmd list -e 2>/dev/null || true)
fi

# 依實際 system:event 前綴判斷，不假設任何單一 event 一定存在。
cfg_result='NOT AVAILABLE'
mac_result='NOT AVAILABLE'
mac_msg_result='NOT AVAILABLE'
grep -Eq '^cfg80211:' <<< "$event_list" && cfg_result=PASS
grep -Eq '^mac80211:' <<< "$event_list" && mac_result=PASS
grep -Eq '^mac80211_msg:' <<< "$event_list" && mac_msg_result=PASS

# driver API availability 由 mac80211 system 內實際 drv_* event 判定。
driver_api_result='NOT AVAILABLE'
grep -Eq '^mac80211:drv_' <<< "$event_list" && driver_api_result=PASS

# Optional userspace integration 只依目前 binary help 是否明確提供 -T 判斷，不從版本號猜測。
wpa_trace_result='SKIP / NOT AVAILABLE'
if command -v wpa_supplicant >/dev/null 2>&1; then
    wpa_help=$(wpa_supplicant -h 2>&1 || true)
    grep -Eq '^[[:space:]]+-T[[:space:]]*=' <<< "$wpa_help" && wpa_trace_result=AVAILABLE
fi

# 將完整 capability 同時顯示並保存，方便後續 run 重現環境判斷。
mkdir -p "$TRACE_LOG_DIR"
{
    printf '\n=== Wi-Fi Trace Capability ===\n\n'
    printf '%-28s %s\n' 'trace-cmd:' "$trace_cmd_result"
    printf '%-28s %s\n' 'tracefs/debugfs:' "$tracefs_result"
    printf '%-28s %s\n' 'tracefs writable:' "$tracefs_write_result"
    printf '%-28s %s\n' 'kernel tracing config:' "$config_result"
    printf '%-28s %s\n' 'cfg80211 tracepoints:' "$cfg_result"
    printf '%-28s %s\n' 'mac80211 tracepoints:' "$mac_result"
    printf '%-28s %s\n' 'mac80211_msg:' "$mac_msg_result"
    printf '%-28s %s\n' 'mac80211 driver API:' "$driver_api_result"
    printf '%-28s %s\n' 'wpa_supplicant -T:' "$wpa_trace_result"
    printf '%-28s %s\n' 'selected tracefs:' "${TRACEFS:-NOT FOUND}"
} | tee "$TRACE_LOG_DIR/capability.txt"

# 核心條件不足時使用明確 stop condition；不嘗試 remount 或安裝 trace-cmd。
result=PASS
if [[ $trace_cmd_result != PASS || $tracefs_result != PASS || $tracefs_write_result != PASS || $config_result == FAIL ]]; then
    result=BLOCKED_BY_KERNEL_CONFIGURATION
elif [[ $cfg_result != PASS && $mac_result != PASS && $mac_msg_result != PASS ]]; then
    result=BLOCKED_BY_KERNEL_CONFIGURATION
fi
printf '\nResult:\n%s\n' "$result" | tee -a "$TRACE_LOG_DIR/capability.txt"
[[ $result == PASS ]]
