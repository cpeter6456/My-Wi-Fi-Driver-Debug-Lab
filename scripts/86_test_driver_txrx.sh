#!/usr/bin/env bash
# 嚴格模式讓 ping、driver log evidence 與 parser 結果必須同時存在。
set -euo pipefail

# 使用 Iteration 2 namespace mapping 與 timestamped driver report。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
STATE_DIR="$PROJECT_ROOT/.lab-state"
RUN_DIR="$PROJECT_ROOT/logs/driver/txrx_$(date +%Y%m%d-%H%M%S)"

# 這個 test 只對 project-loaded instrumentation module 有意義。
(( EUID == 0 )) || { echo '[ERROR] Run as root' >&2; exit 1; }
[[ -r $STATE_DIR/debug_hwsim_loaded && -r $STATE_DIR/namespaces.env ]] || { echo '[ERROR] Load debug hwsim and create namespaces first' >&2; exit 1; }
# shellcheck disable=SC1090
source "$STATE_DIR/namespaces.env"
mkdir -p "$RUN_DIR"

# 保存 test 前 kernel timestamp；journalctl --since 用於取得本次而非歷史 log。
# journalctl 在部分 systemd 版本無法解析含 +08:00 的 ISO 8601 offset；使用其穩定接受的本地時間格式。
start_time=$(date '+%Y-%m-%d %H:%M:%S')
ip netns exec "$STA_NS" ping -c 10 -W 1 10.10.0.1 | tee "$RUN_DIR/ping.txt"
sleep 1
if command -v journalctl >/dev/null 2>&1; then journalctl -k --since "$start_time" -o short-iso > "$RUN_DIR/driver.log"; else dmesg > "$RUN_DIR/driver.log"; fi
python3 "$PROJECT_ROOT/tools/parse_hwsim_debug.py" "$RUN_DIR/driver.log" | tee "$RUN_DIR/summary.txt"

# 只有 instrumentation 真正留下 TX 與 RX evidence 時才報 PASS，避免把 ping 成功誤當 counter 成功。
tx_count=$(awk '/^TX total:/ {getline; print $1}' "$RUN_DIR/summary.txt")
rx_count=$(awk '/^RX total:/ {getline; print $1}' "$RUN_DIR/summary.txt")
[[ ${tx_count:-0} =~ ^[1-9][0-9]*$ && ${rx_count:-0} =~ ^[1-9][0-9]*$ ]] || { echo "[ERROR] Ping passed but hwsim-lab TX/RX evidence was not observed: $RUN_DIR" >&2; exit 1; }
echo "[INFO] TX/RX driver test PASS: $RUN_DIR"
