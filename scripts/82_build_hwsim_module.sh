#!/usr/bin/env bash
# 嚴格模式防止使用 headers-only 或非 matching source 產生危險 module。
set -euo pipefail

# local source copy 和 experimental output 都限定於 driver/build，不碰 /lib/modules。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
KERNEL_RELEASE=$(uname -r)
SOURCE_ROOT=${HWSIM_SOURCE_ROOT:-"$PROJECT_ROOT/driver/build/kernel-source-$KERNEL_RELEASE"}
SOURCE_FILE="$SOURCE_ROOT/drivers/net/wireless/virtual/mac80211_hwsim.c"
OUTPUT_DIR="$PROJECT_ROOT/driver/build"
STATUS_FILE="$OUTPUT_DIR/build-status.txt"
RUNNING_CONFIG="/lib/modules/$KERNEL_RELEASE/build/.config"

# build failure 記錄為 evidence，並明確停止；不啟用 force/module-version bypass。
mkdir -p "$OUTPUT_DIR" "$PROJECT_ROOT/logs/driver"
if [[ ! -f $SOURCE_FILE || ! -f $SOURCE_ROOT/Makefile || ! -f $RUNNING_CONFIG ]]; then
    printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' "Missing local full source copy: $SOURCE_FILE" \
        'Reason: installed headers do not include mac80211_hwsim.c; no source-specific patch is applied.' | tee "$STATUS_FILE"
    exit 2
fi
for command_name in make gcc bc flex bison; do command -v "$command_name" >/dev/null 2>&1 || { printf 'Missing build tool: %s\n' "$command_name" | tee "$STATUS_FILE"; exit 2; }; done
[[ -f /usr/include/libelf.h ]] || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' 'Missing libelf-dev header.' | tee "$STATUS_FILE"; exit 2; }

# 本地 source copy 若尚未設定，僅複製 running kernel config 並 prepare，不重建/安裝整個 kernel。
[[ -f $SOURCE_ROOT/.config ]] || cp -- "$RUNNING_CONFIG" "$SOURCE_ROOT/.config"
make -C "$SOURCE_ROOT" olddefconfig prepare modules_prepare 2>&1 | tee "$OUTPUT_DIR/prepare.log"
source_release=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"/\1/p' "$SOURCE_ROOT/include/generated/utsrelease.h" 2>/dev/null || true)
if [[ $source_release != "$KERNEL_RELEASE" ]]; then
    printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' "Prepared source UTS_RELEASE: ${source_release:-UNKNOWN}" "Running kernel: $KERNEL_RELEASE" | tee "$STATUS_FILE"
    exit 2
fi
grep -q 'hwsim-lab:' "$SOURCE_FILE" || {
    printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' 'Instrumentation marker hwsim-lab: is absent from local source copy.' \
        'Review/apply the source-verified patches manually before building.' | tee "$STATUS_FILE"; exit 2;
}

# 只在 local source copy 編譯該 in-tree module target，結果再複製到 project build dir。
make -C "$SOURCE_ROOT" M=drivers/net/wireless/virtual modules 2>&1 | tee "$OUTPUT_DIR/build.log"
module_file=$(find "$SOURCE_ROOT/drivers/net/wireless/virtual" -maxdepth 1 -name 'mac80211_hwsim.ko' -type f -print -quit)
[[ -n $module_file ]] || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' 'Build completed without mac80211_hwsim.ko.' | tee -a "$STATUS_FILE"; exit 2; }
cp -- "$module_file" "$OUTPUT_DIR/mac80211_hwsim_debug.ko"
vermagic=$(modinfo -F vermagic "$OUTPUT_DIR/mac80211_hwsim_debug.ko")
[[ ${vermagic%% *} == "$KERNEL_RELEASE" ]] || { printf 'vermagic mismatch: %s\n' "$vermagic" | tee "$STATUS_FILE"; exit 2; }
printf 'BUILD_READY\nmodule=%s\nvermagic=%s\n' "$OUTPUT_DIR/mac80211_hwsim_debug.ko" "$vermagic" | tee "$STATUS_FILE"
