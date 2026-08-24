#!/usr/bin/env bash
# 嚴格模式只處理本機 source candidate，不自動下載 Ubuntu source。
set -euo pipefail

# 以 running kernel 設定 candidate roots 與可重現的 report 檔。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
KERNEL_RELEASE=$(uname -r)
REPORT="$PROJECT_ROOT/logs/driver/source-location.txt"
REQUESTED_SOURCE_ROOT=${HWSIM_SOURCE_ROOT:-}
SOURCE_FILE=''
SOURCE_ROOT=''
SOURCE_ARCHIVE=''
SOURCE_UTS_RELEASE=''
SOURCE_PACKAGE_RELEASE=''

# 專案內 kernel-src 是本 Lab 可修改/可稽核的 source baseline，優先於系統 headers。
PROJECT_SOURCE_ROOT=''
for source_candidate in "$PROJECT_ROOT"/kernel-src/*; do
    [[ -f $source_candidate/Makefile && -f $source_candidate/drivers/net/wireless/virtual/mac80211_hwsim.c ]] || continue
    PROJECT_SOURCE_ROOT=$source_candidate
    break
done

# full source 必須同時含 root Makefile 與 hwsim C file；headers alone 不算。
for root in "$REQUESTED_SOURCE_ROOT" "$PROJECT_SOURCE_ROOT" "/usr/src/linux-source-$KERNEL_RELEASE" "/usr/src/linux-$KERNEL_RELEASE" \
    "$PROJECT_ROOT/driver/build/kernel-source-$KERNEL_RELEASE"; do
    [[ -n $root ]] || continue
    if [[ -f $root/Makefile && -f $root/drivers/net/wireless/virtual/mac80211_hwsim.c ]]; then SOURCE_ROOT=$root; SOURCE_FILE="$root/drivers/net/wireless/virtual/mac80211_hwsim.c"; break; fi
done
# source tree 可能尚未 prepare；有 UTS_RELEASE 時才能在此階段直接判定 exact release。
if [[ -n $SOURCE_FILE ]]; then
    SOURCE_UTS_RELEASE=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"/\1/p' \
        "$SOURCE_ROOT/include/generated/utsrelease.h" 2>/dev/null || true)
    SOURCE_PACKAGE_RELEASE=$(sed -n '1s/^[^(]*(\([^)]*\)).*/\1/p' "$SOURCE_ROOT/debian.hwe-6.8/changelog" 2>/dev/null || true)
fi
# Ubuntu 的 linux-source package 通常提供壓縮 source；它不是可直接編譯的 source tree。
for archive in /usr/src/linux-source-6.8.0.tar.bz2 /usr/src/linux-source-6.8.0.tar.xz; do
    [[ -f $archive ]] && { SOURCE_ARCHIVE=$archive; break; }
done
mkdir -p "$(dirname "$REPORT")"
{
    printf '%s\n' '=== Matching Kernel Source Location ==='
    printf 'Running kernel: %s\n' "$KERNEL_RELEASE"
    printf 'Kernel build tree: %s\n' "/lib/modules/$KERNEL_RELEASE/build"
    if [[ -n $SOURCE_FILE ]]; then
        printf 'Full kernel source: PASS\nSource file: %s\n' "$SOURCE_FILE"
        if [[ -z $SOURCE_UTS_RELEASE ]]; then
            printf '%s\n' 'Source UTS_RELEASE: UNPREPARED (build script will prepare and verify it)'
        elif [[ $SOURCE_UTS_RELEASE == "$KERNEL_RELEASE" ]]; then
            printf 'Source UTS_RELEASE: %s\nExact release: PASS\n' "$SOURCE_UTS_RELEASE"
        else
            printf 'Source UTS_RELEASE: %s\nExact release: FAIL\n' "$SOURCE_UTS_RELEASE"
        fi
        if [[ -n $SOURCE_PACKAGE_RELEASE ]]; then
            printf 'Ubuntu source package release: %s\n' "$SOURCE_PACKAGE_RELEASE"
            printf '%s\n' 'Package release comparison: informational; source study uses the requested source root'
        fi
    else
        printf '%s\n' 'Full kernel source: NOT FOUND' 'mac80211_hwsim.c: NOT FOUND'
        [[ -z $SOURCE_ARCHIVE ]] || printf 'Installed source archive: %s (extract it first)\n' "$SOURCE_ARCHIVE"
        printf '\nSuggested acquisition/extraction (not run automatically):\nsudo apt install linux-source-6.8.0 libelf-dev\n'
        printf 'Extract a matching source tree under driver/build/kernel-source-%s/.\n' "$KERNEL_RELEASE"
    fi
} | tee "$REPORT"
[[ -n $SOURCE_FILE ]]
