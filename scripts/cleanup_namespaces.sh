#!/usr/bin/env bash
# 嚴格模式確保 stale namespace 不會被靜默留下。
set -euo pipefail

# 固定 Iteration 2 runtime state，不接受任意 namespace path。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"

# 共用訊息、dependency 與 root helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# 只停止 PID file 指向且 /proc comm 符合預期的 process，絕不使用 pkill/killall。
stop_owned_process() {
    local expected=$1 pid_file=$2 pid comm
    [[ -s $pid_file ]] || { rm -f "$pid_file"; return; }
    pid=$(cat "$pid_file")
    if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        comm=$(cat "/proc/$pid/comm" 2>/dev/null || true)
        if [[ $comm == "$expected" ]]; then
            kill -TERM "$pid"
            for _ in {1..30}; do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.1
            done
            kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
            log_info "Stopped project $expected process $pid"
        else
            log_warn "PID $pid is $comm, not $expected; leaving it untouched"
        fi
    fi
    rm -f "$pid_file"
}

# namespace/process teardown 需要 root 與 iproute2。
require_root
require_command ip

# 清除所有 Iteration 2 明確命名的正常與 failure-test PID files。
if [[ -d $STATE_DIR ]]; then
    stop_owned_process wpa_supplicant "$STATE_DIR/wpa_supplicant-sta_ns.pid"
    stop_owned_process hostapd "$STATE_DIR/hostapd-ap_ns.pid"
    stop_owned_process tcpdump "$STATE_DIR/failure-tcpdump.pid"
fi

# 只有 ownership marker 存在時才刪除固定的 ap_ns/sta_ns。
if [[ -f $STATE_DIR/namespaces_created ]]; then
    for namespace_name in sta_ns ap_ns; do
        if ip netns list | awk '{print $1}' | grep -Fxq "$namespace_name"; then
            # 若還有未知 process，拒絕強殺它，並留下 namespace 供人工檢查。
            remaining_pids=$(ip netns pids "$namespace_name" | tr '\n' ' ')
            if [[ -n $remaining_pids ]]; then
                log_error "$namespace_name still contains unowned process(es): $remaining_pids"
                exit 1
            fi
            ip netns del "$namespace_name"
            log_info "Deleted project namespace $namespace_name"
        fi
    done
fi

# namespace 刪除後等待 PHY/netdev 回到 root，讓後續 NetworkManager restore 能找到介面。
if [[ -r $STATE_DIR/interfaces.env ]]; then
    # shellcheck disable=SC1090
    source "$STATE_DIR/interfaces.env"
    for _ in {1..30}; do
        [[ -e /sys/class/net/$AP_IF && -e /sys/class/net/$STA_IF ]] && break
        sleep 0.1
    done
fi

# 只刪除 Iteration 2 runtime config/socket/mapping，不動 logs 與 captures。
rm -rf -- "$STATE_DIR/ns"
rm -f "$STATE_DIR/namespaces.env" "$STATE_DIR/namespaces_created"
log_info 'Iteration 2 namespace resources cleaned up'
