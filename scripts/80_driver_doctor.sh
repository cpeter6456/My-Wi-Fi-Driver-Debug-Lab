#!/usr/bin/env bash
# 嚴格模式確保 driver build capability 缺項不會被忽略。
set -euo pipefail

# 以 running kernel 推導 headers/build tree，並固定 doctor report 位置。
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PROJECT_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
KERNEL_RELEASE=$(uname -r)
BUILD_DIR="/lib/modules/$KERNEL_RELEASE/build"
REPORT="$PROJECT_ROOT/logs/driver/doctor.txt"

# command/module probe 回傳 PASS/FAIL，讓缺 dependency 時仍能顯示完整表格。
check_command() { command -v "$1" >/dev/null 2>&1 && printf PASS || printf FAIL; }
check_module() { modinfo "$1" >/dev/null 2>&1 && printf PASS || printf FAIL; }
kernel_gcc=$(sed -n 's/.*\(gcc-[0-9][0-9]*\).*/\1/p' /proc/version | head -n 1)
[[ -n $kernel_gcc ]] || kernel_gcc=gcc
result=READY
for item in "$(check_command gcc)" "$(check_command "$kernel_gcc")" "$(check_command make)" "$(check_command bc)" "$(check_command flex)" "$(check_command bison)"; do [[ $item == PASS ]] || result=BLOCKED; done
[[ -d $BUILD_DIR && -f $BUILD_DIR/Makefile ]] || result=BLOCKED
[[ -f /usr/include/libelf.h ]] || result=BLOCKED
for module in mac80211_hwsim mac80211 cfg80211; do modinfo "$module" >/dev/null 2>&1 || result=BLOCKED; done

# root invocation 可寫 root-owned logs；doctor 不安裝任何 package 或修改 module。
mkdir -p "$(dirname "$REPORT")"
{
    printf '%s\n\n' '=== Driver Development Environment ==='
    printf '%-28s %s\n' 'Running kernel:' "$KERNEL_RELEASE"
    printf '%-28s %s\n' 'Kernel headers:' "$([[ -d $BUILD_DIR ]] && echo PASS || echo FAIL)"
    printf '%-28s %s\n' 'Kernel build directory:' "$([[ -f $BUILD_DIR/Makefile ]] && echo PASS || echo FAIL)"
    printf '%-28s %s\n' 'mac80211_hwsim:' "$(check_module mac80211_hwsim)"
    printf '%-28s %s\n' 'mac80211:' "$(check_module mac80211)"
    printf '%-28s %s\n' 'cfg80211:' "$(check_module cfg80211)"
    printf '%-28s %s\n' 'gcc:' "$(check_command gcc)"
    printf '%-28s %s\n' "Kernel compiler ($kernel_gcc):" "$(check_command "$kernel_gcc")"
    printf '%-28s %s\n' 'make:' "$(check_command make)"
    printf '%-28s %s\n' 'bc/flex/bison:' "$(check_command bc)/$(check_command flex)/$(check_command bison)"
    printf '%-28s %s\n' 'libelf-dev header:' "$([[ -f /usr/include/libelf.h ]] && echo PASS || echo FAIL)"
    printf '\nResult:\n%s\n' "$result"
    if [[ $result != READY ]]; then
        printf '\nSuggested (not run automatically):\nsudo apt install build-essential gcc-12 bc flex bison libelf-dev linux-headers-%s\n' "$KERNEL_RELEASE"
    fi
} | tee "$REPORT"
[[ $result == READY ]]
