#!/usr/bin/env bash
# 嚴格模式確保 capture setup 與 tcpdump 錯誤可被偵測。
set -euo pipefail

# 推導專案路徑；第一個參數可指定 pcap，否則使用固定 baseline 路徑。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
OUTPUT_FILE=${1:-"$PROJECT_ROOT/captures/wpa2.pcap"}

# 共用 logging、dependency 與 privilege helper。
log_info() { printf '[INFO] %s\n' "$*"; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
require_command() { command -v "$1" >/dev/null 2>&1 || { log_error "Required command not found: $1"; exit 1; }; }
require_root() { (( EUID == 0 )) || { log_error 'Run as root'; exit 1; }; }

# tcpdump 需要 root/capability；預先建立 capture 與 PID state 目錄。
require_root
require_command tcpdump
require_command ip
mkdir -p "$PROJECT_ROOT/captures" "$STATE_DIR"

# singleton PID file 存活時拒絕第二個 capture，避免兩個 wrapper 互相覆蓋 ownership。
if [[ -s $STATE_DIR/tcpdump.pid ]] && kill -0 "$(cat "$STATE_DIR/tcpdump.pid")" 2>/dev/null; then
    log_error "A project capture is already running (PID $(cat "$STATE_DIR/tcpdump.pid"))"
    exit 1
fi
rm -f "$STATE_DIR/tcpdump.pid"

# 動態掃描 sysfs 尋找 kernel 建立的 hwsim monitor netdev，不硬編碼 hwsim0。
monitor_if=''
for net_path in /sys/class/net/*; do
    interface_name=${net_path##*/}
    [[ $interface_name == hwsim* ]] || continue
    [[ -e $net_path ]] && { monitor_if=$interface_name; break; }
done
# 沒有 monitor interface 就無法取得完整 simulated 802.11 frame。
[[ -n $monitor_if ]] || { log_error 'No hwsim monitor interface was found'; exit 1; }

# 拒絕覆蓋既有 pcap，保護之前的 handshake 證據，再建立目標目錄。
if [[ -e $OUTPUT_FILE ]]; then
    log_error "Capture file already exists; choose another path or remove it: $OUTPUT_FILE"
    exit 1
fi
mkdir -p "$(dirname -- "$OUTPUT_FILE")"

# 收到 Ctrl-C/TERM 或錯誤時，先通知自己的 tcpdump flush pcap，再還原 monitor 狀態。
capture_pid=''
cleanup_capture() {
    local rc=$?
    # 先取消 traps，避免 signal handler 內的 exit 再次呼叫同一個 cleanup。
    trap - EXIT INT TERM
    if [[ -n $capture_pid ]] && kill -0 "$capture_pid" 2>/dev/null; then
        kill -INT "$capture_pid" 2>/dev/null || true
        wait "$capture_pid" 2>/dev/null || true
    fi
    rm -f "$STATE_DIR/tcpdump.pid"
    # marker 只會在本 script 將原本 DOWN 的介面設為 UP 時建立。
    if [[ -r $STATE_DIR/monitor_brought_up ]]; then
        restore_if=$(cat "$STATE_DIR/monitor_brought_up")
        if [[ $restore_if == "$monitor_if" && -e /sys/class/net/$restore_if ]]; then
            ip link set dev "$restore_if" down || true
            log_info "Restored $restore_if to its original DOWN state"
        fi
        rm -f "$STATE_DIR/monitor_brought_up"
    fi
    exit "$rc"
}
trap cleanup_capture EXIT INT TERM

# tcpdump 只能開啟 administratively UP 的 netdev；僅在原本 DOWN 時暫時拉起並記錄 ownership。
interface_flags=$(<"/sys/class/net/$monitor_if/flags")
if (( (interface_flags & 0x1) == 0 )); then
    printf '%s\n' "$monitor_if" > "$STATE_DIR/monitor_brought_up"
    ip link set dev "$monitor_if" up
    log_info "Temporarily brought $monitor_if up for packet capture"
fi

# 在 background 執行 tcpdump，-s 0 保留完整 frame，-U 讓封包持續寫入 pcap。
log_info "Capturing complete 802.11 frames from $monitor_if to $OUTPUT_FILE; press Ctrl-C to stop"
tcpdump -i "$monitor_if" -s 0 -U -w "$OUTPUT_FILE" &
capture_pid=$!
printf '%s\n' "$capture_pid" > "$STATE_DIR/tcpdump.pid"
# 前景等待 tcpdump，完成後保留其 exit code並清掉不再有效的 PID state。
wait "$capture_pid"
capture_rc=$?
capture_pid=''
# 由 EXIT trap 統一刪除 PID file 並視需要還原 monitor interface。
exit "$capture_rc"
