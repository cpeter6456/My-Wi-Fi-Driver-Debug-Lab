#!/usr/bin/env bash
# 嚴格模式防止非相符 source、headers 或 instrumentation marker 被靜默使用。
set -euo pipefail

# source 留在專案 kernel-src；輸出 object/module 僅寫入 driver/build，不覆寫 /lib/modules。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
KERNEL_RELEASE=$(uname -r)
BUILD_TREE="/lib/modules/$KERNEL_RELEASE/build"
OUTPUT_DIR="$PROJECT_ROOT/driver/build"
STATUS_FILE="$OUTPUT_DIR/build-status.txt"
DEFAULT_SOURCE_ROOT="$PROJECT_ROOT/driver/build/kernel-source-$KERNEL_RELEASE"
if [[ ! -f $DEFAULT_SOURCE_ROOT/drivers/net/wireless/virtual/mac80211_hwsim.c ]]; then
    for source_candidate in "$PROJECT_ROOT"/kernel-src/*; do
        [[ -f $source_candidate/drivers/net/wireless/virtual/mac80211_hwsim.c ]] || continue
        DEFAULT_SOURCE_ROOT=$source_candidate
        break
    done
fi
SOURCE_ROOT=${HWSIM_SOURCE_ROOT:-"$DEFAULT_SOURCE_ROOT"}
MODULE_SOURCE_DIR="$SOURCE_ROOT/drivers/net/wireless/virtual"
STAGING_DIR="$OUTPUT_DIR/module-src"
KERNEL_GCC=$(sed -n 's/.*\(gcc-[0-9][0-9]*\).*/\1/p' /proc/version | head -n 1)
[[ -n $KERNEL_GCC ]] || KERNEL_GCC=gcc

# 所有 blocker 都寫入固定 status file；不使用 vermagic/module-version force bypass。
mkdir -p "$OUTPUT_DIR" "$PROJECT_ROOT/logs/driver"
if [[ ! -f $MODULE_SOURCE_DIR/mac80211_hwsim.c || ! -f $BUILD_TREE/Makefile ]]; then
    printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' "Missing hwsim source or build tree: $MODULE_SOURCE_DIR" | tee "$STATUS_FILE"
    exit 2
fi
for command_name in make gcc "$KERNEL_GCC" bc flex bison modinfo; do command -v "$command_name" >/dev/null 2>&1 || { printf 'Missing build tool: %s\n' "$command_name" | tee "$STATUS_FILE"; exit 2; }; done
[[ -f /usr/include/libelf.h ]] || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' 'Missing libelf-dev header.' | tee "$STATUS_FILE"; exit 2; }
grep -q 'hwsim-lab:' "$MODULE_SOURCE_DIR/mac80211_hwsim.c" || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' 'Instrumentation marker hwsim-lab: is absent; apply the three reviewed patches first.' | tee "$STATUS_FILE"; exit 2; }

# Ubuntu source package changelog 是此 source 與 running ABI 的可讀取 identity evidence。
package_release=$(sed -n '1s/^[^(]*(\([^)]*\)).*/\1/p' "$SOURCE_ROOT/debian.hwe-6.8/changelog" 2>/dev/null || true)
kernel_abi=${KERNEL_RELEASE%-generic}
[[ $package_release == "$kernel_abi".* ]] || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' "Ubuntu source package: ${package_release:-UNKNOWN}" "Running kernel: $KERNEL_RELEASE" | tee "$STATUS_FILE"; exit 2; }

# 只 staging hwsim source/header 與單一-module Kbuild，避免原 virtual/Makefile 同時建 virt_wifi。
# staging/output 都位於 driver/build；source tree 不會被 Kbuild object 汙染。
rm -rf -- "$STAGING_DIR"
mkdir -p "$STAGING_DIR"
cp -- "$MODULE_SOURCE_DIR/mac80211_hwsim.c" "$MODULE_SOURCE_DIR/mac80211_hwsim.h" "$STAGING_DIR/"
printf '%s\n' '# Lab staging Kbuild: build only the experimental mac80211_hwsim module.' 'obj-m += mac80211_hwsim.o' > "$STAGING_DIR/Makefile"

# 以 running kernel build tree 編譯，讓 generated headers、Module.symvers 與 vermagic 都來自現用 kernel。
make -C "$BUILD_TREE" M="$STAGING_DIR" CC="$KERNEL_GCC" modules 2>&1 | tee "$OUTPUT_DIR/build.log"
module_file="$STAGING_DIR/mac80211_hwsim.ko"
[[ -f $module_file ]] || { printf '%s\n' 'OUT_OF_TREE_BUILD_NOT_SUPPORTED' "Kbuild did not produce $module_file" | tee -a "$STATUS_FILE"; exit 2; }
cp -- "$module_file" "$OUTPUT_DIR/mac80211_hwsim_debug.ko"
vermagic=$(modinfo -F vermagic "$OUTPUT_DIR/mac80211_hwsim_debug.ko")
[[ ${vermagic%% *} == "$KERNEL_RELEASE" ]] || { printf 'vermagic mismatch: %s\n' "$vermagic" | tee "$STATUS_FILE"; exit 2; }
printf 'BUILD_READY\nsource=%s\nmodule=%s\nvermagic=%s\n' "$SOURCE_ROOT" "$OUTPUT_DIR/mac80211_hwsim_debug.ko" "$vermagic" | tee "$STATUS_FILE"
