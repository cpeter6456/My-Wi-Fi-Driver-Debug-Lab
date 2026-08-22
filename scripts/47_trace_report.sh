#!/usr/bin/env bash
# 嚴格模式避免 report/filter 失敗卻留下看似完整的文字檔。
set -euo pipefail

# filters 只作用於輸出的文字，不修改原始 trace.dat。
SHOW_CFG=0
SHOW_MAC=0
FILTER_INTERFACE=''
FILTER_MAC=''
TRACE_DAT=''

# 支援 subsystem、interface、MAC filters 與最後一個 trace.dat 參數。
while (( $# > 0 )); do
    case "$1" in
        --cfg80211) SHOW_CFG=1; shift ;;
        --mac80211) SHOW_MAC=1; shift ;;
        --interface) [[ $# -ge 2 ]] || { echo 'Missing --interface value' >&2; exit 2; }; FILTER_INTERFACE=$2; shift 2 ;;
        --mac) [[ $# -ge 2 ]] || { echo 'Missing --mac value' >&2; exit 2; }; FILTER_MAC=$2; shift 2 ;;
        --*) echo "Unknown option: $1" >&2; exit 2 ;;
        *) [[ -z $TRACE_DAT ]] || { echo 'Only one trace.dat is accepted' >&2; exit 2; }; TRACE_DAT=$1; shift ;;
    esac
done

# 驗證 input 與 trace-cmd，輸出固定放在 dat 同目錄並命名 trace.txt/相同 basename.txt。
[[ -n $TRACE_DAT && -r $TRACE_DAT ]] || { echo 'Usage: 47_trace_report.sh [filters] <trace.dat>' >&2; exit 2; }
command -v trace-cmd >/dev/null 2>&1 || { echo '[ERROR] trace-cmd is not installed' >&2; exit 1; }
case $(basename "$TRACE_DAT") in
    trace.dat) OUTPUT_TXT="$(dirname "$TRACE_DAT")/trace.txt" ;;
    *) OUTPUT_TXT="${TRACE_DAT%.dat}.txt" ;;
esac
RAW_FILE=$(mktemp "${TMPDIR:-/tmp}/wifi-trace-report.XXXXXX")
trap 'rm -f -- "$RAW_FILE"' EXIT

# 先產生完整 report，再以 literal interface/MAC 與 subsystem pattern 做 AND filtering。
trace-cmd report -i "$TRACE_DAT" > "$RAW_FILE"
awk -v cfg="$SHOW_CFG" -v mac="$SHOW_MAC" -v iface="$FILTER_INTERFACE" -v addr="$FILTER_MAC" '
    {
        subsystem_ok = (!cfg && !mac) || (cfg && ($0 ~ /cfg80211|rdev_/)) || (mac && ($0 ~ /mac80211|drv_|sta_state/));
        iface_ok = (iface == "") || index($0, iface);
        mac_ok = (addr == "") || index(tolower($0), tolower(addr));
        if (subsystem_ok && iface_ok && mac_ok) print;
    }
' "$RAW_FILE" > "$OUTPUT_TXT"

# 保留 report 即使 filter 結果為空，並清楚回報路徑。
printf '[INFO] Trace report saved: %s\n' "$OUTPUT_TXT"
