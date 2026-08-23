#!/usr/bin/env bash
# 嚴格模式避免 cleanup 靜默遺漏失敗的還原動作。
set -euo pipefail

# 固定從 script 所在位置推導專案 runtime state，不依賴呼叫者 cwd。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"

# 共用 logging、dependency、root 與 cleanup failure helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }
cleanup_on_error() { local rc=$?; (( rc == 0 )) || log_error 'Cleanup completed with an error'; exit "$rc"; }
trap cleanup_on_error EXIT

# process、interface 與 module 還原都需要 root。
require_root

# 只處理指定 PID file，並用 /proc comm 再驗證 process type，絕不使用全域 pkill。
stop_owned_process() {
    local name=$1 pid_file=$2 pid stop_signal=TERM
    [[ -s $pid_file ]] || { rm -f "$pid_file"; return; }
    pid=$(cat "$pid_file")
    # PID 存活且格式安全時才讀取 process 名稱。
    if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        comm=$(cat "/proc/$pid/comm" 2>/dev/null || true)
        case "$name:$comm" in
            hostapd:hostapd|wpa_supplicant:wpa_supplicant|tcpdump:tcpdump|trace-cmd:trace-cmd)
                # trace-cmd 使用 INT flush；其他 daemon 使用 TERM，再給兩秒 graceful window。
                [[ $name == trace-cmd ]] && stop_signal=INT
                kill -"$stop_signal" "$pid"
                for _ in {1..20}; do
                    kill -0 "$pid" 2>/dev/null || break
                    sleep 0.1
                done
                kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
                log_info "Stopped project $name process $pid"
                ;;
            *) log_warn "PID $pid is not $name (comm=$comm); leaving it untouched" ;;
        esac
    fi
    # process 已停止、不存在或驗證不符時，都移除過期的 project PID file。
    rm -f "$pid_file"
}

# recorder 必須在 namespace/process teardown 前停止，讓 trace-cmd 完整 flush trace.dat。
if [[ -d $STATE_DIR ]]; then
    stop_owned_process trace-cmd "$STATE_DIR/trace-cmd.pid"
fi

# 再清除 namespace daemon 並刪除 project-owned namespaces，讓 PHY 回到 root。
if [[ -x $SCRIPT_DIR/cleanup_namespaces.sh ]]; then
    "$SCRIPT_DIR/cleanup_namespaces.sh"
fi

# 沒有 state directory 代表沒有本專案 runtime 資源，cleanup 仍可安全重複執行。
if [[ -d $STATE_DIR ]]; then
    # 先停止 userspace daemon/capture，釋放介面與 module reference。
    stop_owned_process wpa_supplicant "$STATE_DIR/wpa_supplicant.pid"
    stop_owned_process hostapd "$STATE_DIR/hostapd.pid"
    stop_owned_process tcpdump "$STATE_DIR/tcpdump.pid"

    # 所有 project daemon 已停止後，才卸載 marker 指向的 experimental hwsim。
    # 專用腳本會先檢查 refcount；此處絕不卸載使用者自行載入的 module。
    if [[ -r $STATE_DIR/debug_hwsim_loaded && -x $SCRIPT_DIR/84_unload_debug_hwsim.sh ]]; then
        "$SCRIPT_DIR/84_unload_debug_hwsim.sh" || {
            log_warn 'Could not unload project experimental hwsim; leaving runtime state for investigation'
            exit 1
        }
    fi

    # capture script 若曾把原本 DOWN 的 monitor 拉起，異常中斷時由全域 cleanup 代為還原。
    if [[ -r $STATE_DIR/monitor_brought_up ]]; then
        monitor_if=$(cat "$STATE_DIR/monitor_brought_up")
        if [[ $monitor_if =~ ^[[:alnum:]_.:-]+$ && -e /sys/class/net/$monitor_if ]]; then
            require_command ip
            ip link set dev "$monitor_if" down
            log_info "Restored $monitor_if to its original DOWN state"
        fi
        rm -f "$STATE_DIR/monitor_brought_up"
    fi

    # 只把 prepare script 曾由 managed 改成 unmanaged 的介面恢復為 managed。
    if [[ -r $STATE_DIR/nm_restore_managed ]]; then
        if command -v nmcli >/dev/null 2>&1; then
            while IFS= read -r interface_name; do
                [[ -n $interface_name && -e /sys/class/net/$interface_name ]] || continue
                nmcli device set "$interface_name" managed yes || log_warn "Could not restore NetworkManager state for $interface_name"
                log_info "Restored NetworkManager management for $interface_name"
            done < "$STATE_DIR/nm_restore_managed"
        else
            log_warn 'nmcli is unavailable; NetworkManager state could not be restored'
        fi
    fi

    # ownership marker 存在時才卸載 hwsim，避免破壞執行前已存在的 hwsim workload。
    if [[ -f $STATE_DIR/module_loaded_by_lab ]]; then
        require_command modprobe
        if modprobe -r mac80211_hwsim; then
            log_info 'Unloaded the mac80211_hwsim module loaded by this lab'
        else
            log_warn 'Could not unload mac80211_hwsim; it may still be in use'
            exit 1
        fi
    fi
    # 最後只移除專案固定的 runtime state directory，不清除 logs 或 captures。
    rm -rf -- "$STATE_DIR"
fi

# 正常完成後取消 failure trap，回報 cleanup 成功。
trap - EXIT
log_info 'Lab-created runtime resources have been cleaned up'
