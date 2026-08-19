# Project: Linux Virtual Wi-Fi Driver Debug Lab + Wi-Fi 7 EHT/MLO

## 1. Project Goal

在 Ubuntu VMware VM 中建立一個完全不依賴實體 Wi-Fi NIC 的 Linux Virtual Wi-Fi Lab。

主要使用：

* Linux mac80211_hwsim
* cfg80211
* mac80211
* nl80211
* hostapd
* wpa_supplicant
* iw
* Linux network namespace
* tcpdump / Wireshark
* trace-cmd / ftrace

專案必須可以逐步完成：

1. 建立 Virtual AP + STA
2. WPA2 Association + 4-way handshake
3. WPA3-SAE
4. 封包擷取與 Authentication/Association/EAPOL 分析
5. cfg80211/mac80211 kernel trace
6. Network Namespace AP/STA data path
7. Failure injection
8. Wi-Fi 7 EHT capability detection
9. Single-link EHT
10. Wi-Fi 7 MLO capability detection
11. Two-link MLO AP/STA
12. MLO link failure / recovery
13. 修改 mac80211_hwsim driver 做 TX/RX debug

此專案目標是：

Linux Wi-Fi protocol / kernel stack / driver debugging

不是：

RF performance simulator。

不要宣稱 mac80211_hwsim 可以模擬真實 RF、天線、SNR、4096-QAM BER 或真實 320 MHz throughput。

---

# 2. Current Environment

Current host environment:

```text
OS:
Ubuntu 22.04 VM on VMware Workstation

Kernel:
6.8.0-124-generic

hostapd:
2.10

wpa_supplicant:
2.10

iw:
5.16
```

Codex 不可假設：

```text
hostapd 2.10 一定完整支援 EHT/MLO
wpa_supplicant 2.10 一定完整支援 EHT/MLO
iw 5.16 一定完整支援 EHT/MLO
kernel 6.8 的 distro configuration 一定啟用所有 MLO feature
```

必須先 capability detection。

---

# 3. Important Safety / Development Rules

不要：

* 自動升級 Linux kernel
* 自動刪除系統 hostapd
* 自動取代 /usr/sbin/hostapd
* 自動取代 /sbin/wpa_supplicant
* 自動修改 GRUB
* 自動 reboot
* 自動停掉整個 NetworkManager
* 自動修改 VMware ens33 網路

如果需要 newer hostapd / wpa_supplicant：

build 到：

```text
third_party/hostap/
build/hostap/
```

執行自己的 binary，例如：

```text
./build/hostap/hostapd
./build/hostap/wpa_supplicant
```

不要覆蓋系統 binary。

所有 destructive operation 必須有 cleanup script。

---

# 4. Project Architecture

最基本架構：

```text
                     Ubuntu VM

                       Userspace
====================================================

       hostapd                         wpa_supplicant
          |                                  |
          +------------- nl80211 ------------+
                         |
                       Kernel
====================================================
                      cfg80211
                         |
                      mac80211
                         |
                 mac80211_hwsim
                    /          \
                 radio0       radio1
                   |             |
                 wlan0         wlan1
                   |             |
                  AP             STA
                   \             /
                    \-----------/
                     virtual air
```

Wi-Fi 7 MLO 最終架構：

```text
                        Ubuntu VM

                         hostapd
                         AP MLD
                           |
                        nl80211
                           |
                        cfg80211
                           |
                        mac80211
                           |
                     mac80211_hwsim
                     /             \
                    /               \
            AP Link 0             AP Link 1
               |                      |
             5 GHz                  6 GHz
               |                      |
        ==================================
                   virtual air
        ==================================
               |                      |
             5 GHz                  6 GHz
               |                      |
           STA Link 0             STA Link 1
                    \              /
                     \            /
                       STA MLD
                          |
                    wpa_supplicant
```

---

# 5. Repository Structure

建立：

```text
linux-virtual-wifi7-lab/
│
├── README.md
├── Makefile
├── .gitignore
│
├── docs/
│   ├── architecture.md
│   ├── wifi-stack.md
│   ├── handshake.md
│   ├── debug-flow.md
│   ├── eht.md
│   ├── mlo.md
│   ├── limitations.md
│   └── troubleshooting.md
│
├── scripts/
│   ├── 00_doctor.sh
│   ├── 01_install_dependencies.sh
│   ├── 02_load_hwsim.sh
│   ├── 03_show_wifi_stack.sh
│   ├── 04_prepare_interfaces.sh
│   │
│   ├── 10_start_wpa2_ap.sh
│   ├── 11_start_wpa2_sta.sh
│   ├── 12_verify_connection.sh
│   │
│   ├── 20_create_namespaces.sh
│   ├── 21_start_ns_ap.sh
│   ├── 22_start_ns_sta.sh
│   ├── 23_configure_ip.sh
│   ├── 24_test_data_path.sh
│   │
│   ├── 30_capture_hwsim.sh
│   ├── 31_capture_eapol.sh
│   ├── 32_show_events.sh
│   │
│   ├── 40_trace_cfg80211.sh
│   ├── 41_trace_mac80211.sh
│   ├── 42_trace_connection.sh
│   │
│   ├── 50_test_wrong_psk.sh
│   ├── 51_test_ap_restart.sh
│   ├── 52_test_deauth.sh
│   │
│   ├── 60_wifi7_capability_check.sh
│   ├── 61_eht_precheck.sh
│   ├── 62_start_eht_ap.sh
│   ├── 63_start_eht_sta.sh
│   ├── 64_verify_eht.sh
│   │
│   ├── 70_mlo_precheck.sh
│   ├── 71_create_mlo_environment.sh
│   ├── 72_start_mlo_ap.sh
│   ├── 73_start_mlo_sta.sh
│   ├── 74_verify_mlo.sh
│   ├── 75_test_mlo_link_failure.sh
│   │
│   ├── cleanup.sh
│   └── reset.sh
│
├── config/
│   ├── wpa2/
│   │   ├── hostapd.conf
│   │   └── wpa_supplicant.conf
│   │
│   ├── wpa3/
│   │   ├── hostapd.conf
│   │   └── wpa_supplicant.conf
│   │
│   ├── eht/
│   │   ├── hostapd.conf
│   │   └── wpa_supplicant.conf
│   │
│   └── mlo/
│       ├── README.md
│       ├── ap/
│       └── sta/
│
├── captures/
│   ├── success/
│   ├── failures/
│   ├── eht/
│   └── mlo/
│
├── logs/
│   ├── hostapd/
│   ├── supplicant/
│   ├── kernel/
│   └── traces/
│
├── tools/
│   ├── parse_iw_output.py
│   ├── parse_trace.py
│   └── connection_report.py
│
├── driver/
│   ├── README.md
│   ├── patches/
│   └── notes/
│
├── third_party/
│   └── hostap/
│
└── build/
```

---

# 6. Phase 0 — Environment Doctor

實作：

```text
scripts/00_doctor.sh
```

檢查：

```bash
uname -r
hostapd -v
wpa_supplicant -v
iw --version
```

以及：

```bash
modinfo mac80211_hwsim
modinfo mac80211
modinfo cfg80211
```

檢查：

```text
CONFIG_MAC80211
CONFIG_CFG80211
CONFIG_MAC80211_HWSIM
CONFIG_DEBUG_FS
CONFIG_TRACING
```

可讀：

```text
/boot/config-$(uname -r)
```

另外檢查工具：

```text
hostapd
wpa_supplicant
iw
ip
tcpdump
trace-cmd
grep
awk
sed
```

最後輸出 capability table：

```text
Kernel                    PASS
mac80211                  PASS
cfg80211                  PASS
mac80211_hwsim            PASS
hostapd                    PASS
wpa_supplicant             PASS
iw                         PASS
debugfs                    PASS
tracefs                    PASS
EHT userspace support      UNKNOWN/PASS/FAIL
MLO userspace support      UNKNOWN/PASS/FAIL
```

---

# 7. Phase 1 — Basic mac80211_hwsim

載入：

```bash
sudo modprobe mac80211_hwsim radios=2
```

確認：

```bash
iw dev
iw phy
lsmod | grep -E 'hwsim|mac80211|cfg80211'
```

預期：

```text
phy0
  wlan0

phy1
  wlan1
```

不要硬編碼 interface 名稱。

scripts 必須動態取得：

```text
phy/interface mapping
```

因為實際名稱可能不同。

---

# 8. Phase 2 — WPA2 Virtual AP + STA

AP：

```text
wlan0
hostapd
SSID=HWSIM_AP
WPA2-PSK
CCMP
```

STA：

```text
wlan1
wpa_supplicant
SSID=HWSIM_AP
same PSK
```

預期流程：

```text
Beacon
  ↓
Probe Request
  ↓
Probe Response
  ↓
Authentication Request
  ↓
Authentication Response
  ↓
Association Request
  ↓
Association Response
  ↓
EAPOL M1
  ↓
EAPOL M2
  ↓
EAPOL M3
  ↓
EAPOL M4
  ↓
CONNECTED
```

驗證：

```bash
iw dev <sta> link
iw dev <ap> station dump
```

Success condition：

```text
STA associated
SSID correct
AP sees STA
wpa_supplicant reports CTRL-EVENT-CONNECTED
```

---

# 9. Phase 3 — hwsim Packet Capture

找到：

```text
hwsim0
```

使用：

```bash
tcpdump -i hwsim0 -s 0 -w captures/success/wpa2.pcap
```

README 說明 Wireshark filter：

```text
wlan.fc.type == 0
```

Management Frame。

以及：

```text
eapol
```

分析：

```text
Authentication
Association
EAPOL M1
EAPOL M2
EAPOL M3
EAPOL M4
```

---

# 10. Phase 4 — Failure Injection

至少實作三種。

## Case A

Wrong WPA2 password：

```text
Authentication       PASS
Association          PASS
4-way handshake      FAIL
```

保存：

```text
captures/failures/wrong_psk.pcap
logs/supplicant/wrong_psk.log
logs/hostapd/wrong_psk.log
```

## Case B

AP restart：

```text
CONNECTED
↓
AP stopped
↓
STA disconnected
↓
AP restart
↓
STA reconnect
```

## Case C

Deauthentication：

觀察：

```text
Deauthentication frame
Reason code
STA state change
```

---

# 11. Phase 5 — Network Namespace

建立：

```text
ap_ns
sta_ns
```

將 AP radio 與 STA radio 分開。

目標：

```text
ap_ns

wlanX
10.10.0.1/24


sta_ns

wlanY
10.10.0.2/24
```

Data test：

```bash
ip netns exec sta_ns ping 10.10.0.1
```

Flow：

```text
ping
 ↓
IP
 ↓
net_device
 ↓
mac80211
 ↓
mac80211_hwsim
 ↓
virtual air
 ↓
mac80211
 ↓
net_device
 ↓
IP
```

不要讓 traffic 因為 AP/STA 在同一 namespace 而走 local routing shortcut。

---

# 12. Phase 6 — Kernel Tracing

先 detect available tracepoints。

不可硬編碼不存在的 event。

使用：

```bash
trace-cmd list
```

找：

```text
cfg80211
mac80211
net
skb
```

建立：

```text
scripts/42_trace_connection.sh
```

工作流程：

```text
start trace
↓
STA connect
↓
Authentication
↓
Association
↓
4-way handshake
↓
stop trace
↓
generate report
```

output：

```text
logs/traces/connection.dat
logs/traces/connection.txt
```

研究：

```text
scan
station state
channel config
key install
TX
RX
```

---

# 13. Phase 7 — Wi-Fi Stack Documentation

建立：

```text
docs/wifi-stack.md
```

包含：

```text
hostapd / wpa_supplicant / iw
          |
       nl80211
          |
       cfg80211
          |
       mac80211
          |
   mac80211_hwsim
```

並清楚解釋：

```text
nl80211
=
userspace/kernel wireless control API

cfg80211
=
kernel wireless configuration framework

mac80211
=
SoftMAC IEEE 802.11 framework

mac80211_hwsim
=
virtual SoftMAC wireless driver
```

---

# 14. Phase 8 — Wi-Fi 7 Capability Gate

這一步非常重要。

不要直接嘗試 MLO。

建立：

```text
scripts/60_wifi7_capability_check.sh
```

檢查：

```bash
uname -r
iw phy
iw list
hostapd -v
wpa_supplicant -v
```

並搜尋：

```text
EHT
802.11be
MLO
Multi-Link
320 MHz
6 GHz
```

另外檢查 locally installed hostap source/config 是否包含 EHT/MLO relevant options。

輸出：

```text
Wi-Fi 7 Capability Report

Kernel EHT support:
PASS / FAIL / UNKNOWN

Kernel MLO support:
PASS / FAIL / UNKNOWN

hwsim EHT capability:
PASS / FAIL / UNKNOWN

hostapd EHT support:
PASS / FAIL / UNKNOWN

hostapd MLO support:
PASS / FAIL / UNKNOWN

wpa_supplicant EHT support:
PASS / FAIL / UNKNOWN

wpa_supplicant MLO support:
PASS / FAIL / UNKNOWN

iw EHT/MLO visibility:
PASS / FAIL / UNKNOWN
```

若 FAIL：

不要 fake success。

停止 MLO phase 並顯示：

```text
MLO prerequisites are incomplete.
Baseline hwsim/WPA2/WPA3 lab remains usable.
```

---

# 15. Phase 9 — Optional Upstream Hostap Build

只有 capability check 判定 distro hostap 不足時才使用。

建立：

```text
scripts/build_hostap.sh
```

clone source 到：

```text
third_party/hostap/
```

build output：

```text
build/hostap/hostapd
build/hostap/wpa_supplicant
```

所有 scripts 支援：

```text
HOSTAPD_BIN=
WPA_SUPPLICANT_BIN=
```

例如：

```bash
HOSTAPD_BIN=./build/hostap/hostapd \
./scripts/62_start_eht_ap.sh
```

不要取代 system hostapd。

---

# 16. Phase 10 — Single-Link EHT

第一個真正 Wi-Fi 7 test。

不要先 MLO。

架構：

```text
STA EHT
   |
single link
   |
AP EHT
```

目標：

```text
AP advertises EHT capability
STA detects EHT capability
Association succeeds
Security handshake succeeds
```

Packet capture 分析：

```text
Beacon
Probe Response
Association Request
Association Response
```

尋找：

```text
EHT Capabilities
EHT Operation
```

Success criteria：

```text
EHT elements visible
association succeeds
connection remains stable
```

如果 kernel/userspace 實際不支援：

記錄：

```text
BLOCKED_BY_ENVIRONMENT
```

不要假資料。

---

# 17. Phase 11 — MLO Precheck

建立：

```text
scripts/70_mlo_precheck.sh
```

確認：

```text
EHT working
MLO kernel API visible
hostapd supports MLO
wpa_supplicant supports MLO
hwsim can create required radios/interfaces
```

只有全部通過才進：

```text
MLO_READY=1
```

否則：

```text
MLO_READY=0
```

並說明缺哪一層：

```text
kernel
cfg80211/mac80211
hwsim
hostapd
wpa_supplicant
iw
```

---

# 18. Phase 12 — Two-Link MLO

目標 topology：

```text
                 AP MLD
                /      \
             Link0     Link1
              |          |
             5G         6G
              |          |
             5G         6G
              |          |
             Link0     Link1
                \      /
                 STA MLD
```

概念上追蹤：

```text
MLD Address
Link ID
Link MAC Address
Frequency
Channel
Link state
```

不要硬編碼 MLO command/config syntax。

因為 syntax 依：

```text
kernel
hostapd
wpa_supplicant
iw
```

版本可能不同。

Codex 必須：

1. 檢查 installed/upstream source
2. 使用當前版本真正支援的 syntax
3. 在 README 記錄使用版本
4. 若 syntax/support 不存在則標記 BLOCKED

---

# 19. Phase 13 — MLO Packet Analysis

capture：

```text
captures/mlo/mlo_connect.pcap
```

分析：

```text
Beacon
Probe
Authentication
Association
Multi-Link Element
EHT Capabilities
EHT Operation
Link information
Security handshake
```

輸出：

```text
docs/mlo-analysis.md
```

至少回答：

```text
What is the MLD address?

How many links were negotiated?

What is Link 0 frequency?

What is Link 1 frequency?

What MAC belongs to each link?

Which frames contain Multi-Link information?
```

---

# 20. Phase 14 — MLO Link Failure

最重要 Wi-Fi 7 test。

初始：

```text
Link 0 = UP
Link 1 = UP
```

故意讓：

```text
Link 0 = DOWN
```

觀察：

```text
Does MLD remain connected?
Does Link 1 remain active?
What kernel event is generated?
What does wpa_supplicant report?
Does data traffic continue?
```

產生：

```text
captures/mlo/link_failure.pcap
logs/traces/mlo_link_failure.txt
docs/mlo-link-failure.md
```

---

# 21. Phase 15 — WPA3 SAE

如果 Wi-Fi 7/MLO environment 支援，加入：

```text
WPA3-Personal
SAE
```

觀察：

```text
SAE Commit
SAE Confirm
Association
4-way handshake
Encrypted Data
```

比較：

```text
WPA2-PSK
vs
WPA3-SAE
```

---

# 22. Phase 16 — Driver Source Study

研究：

```text
drivers/net/wireless/virtual/mac80211_hwsim.c
```

建立：

```text
driver/notes/mac80211_hwsim.md
```

找：

```text
struct ieee80211_ops
TX callback
start
stop
add_interface
remove_interface
channel/config handling
```

畫：

```text
mac80211
    |
struct ieee80211_ops
    |
mac80211_hwsim
```

---

# 23. Phase 17 — Driver Modification

不要一開始重寫 driver。

第一版只加 instrumentation。

例如：

```text
TX frame counter
RX frame counter
frame type logging
interface logging
```

log 要可 rate-limit。

不要每一 packet 無限制 printk 造成 kernel log flood。

建議：

```text
pr_debug
dynamic_debug
tracepoint
ratelimited logging
```

優先於大量 `pr_info()`。

---

# 24. Optional Driver Experiment

解析：

```text
IEEE 802.11 frame_control
```

分類：

```text
Management
Control
Data
```

Management 再區分：

```text
Beacon
Probe Request
Probe Response
Authentication
Association
Deauthentication
Disassociation
```

driver log 範例：

```text
[hwsim-debug]
TX
type=management
subtype=authentication
src=xx
dst=xx
len=xx
```

---

# 25. Automated Connection Report

建立：

```text
tools/connection_report.py
```

input：

```text
hostapd log
wpa_supplicant log
iw output
trace output
```

output：

```text
Connection Report

Scan:
PASS

Authentication:
PASS

Association:
PASS

4-Way Handshake:
PASS

IP Connectivity:
PASS

EHT:
PASS / NOT TESTED

MLO:
PASS / NOT TESTED
```

Failure：

```text
Association:
PASS

4-Way Handshake:
FAIL

Probable stage:
Security key establishment
```

不要假裝精確診斷未知 failure。

---

# 26. Makefile

提供：

```bash
make doctor

make baseline

make ap

make sta

make verify

make capture

make namespace

make trace

make failure-tests

make wifi7-check

make eht

make mlo-check

make mlo

make clean
```

其中：

```text
make baseline
```

必須只建立最安全基本 Lab。

不要自動：

```text
upgrade kernel
reboot
replace system binaries
```

---

# 27. Logging

每次 test 建立 timestamp：

```text
logs/2026xxxx-xxxxxx/
```

保存：

```text
environment.txt
hostapd.log
wpa_supplicant.log
iw.txt
dmesg.txt
trace.txt
```

environment.txt：

```text
uname -a
hostapd -v
wpa_supplicant -v
iw --version
git commit
```

確保結果可重現。

---

# 28. Cleanup Requirements

`cleanup.sh` 必須：

```text
kill project-created hostapd
kill project-created wpa_supplicant

delete ap_ns
delete sta_ns

unload mac80211_hwsim if safe

restore NetworkManager management state if project changed it

remove temporary pid/socket files
```

只 cleanup 本專案建立的東西。

不要：

```bash
pkill -9 hostapd
pkill -9 wpa_supplicant
```

如果可能影響其他 instance。

PID 必須由專案自己記錄。

---

# 29. README Required Sections

README 必須包含：

```text
1. Project Overview
2. Architecture
3. Environment
4. Quick Start
5. WPA2 Lab
6. Packet Capture
7. Kernel Trace
8. Namespace Lab
9. Failure Injection
10. Wi-Fi 7 EHT
11. Wi-Fi 7 MLO
12. Driver Modification
13. Limitations
14. Troubleshooting
```

---

# 30. Important Limitations

README 明確寫：

mac80211_hwsim 可以研究：

```text
802.11 management flow
authentication
association
WPA handshake
cfg80211
mac80211
SoftMAC driver behavior
EHT protocol capability
MLO protocol/control behavior
```

不能用它證明：

```text
real RF performance
real SNR
real RSSI behavior
antenna performance
RF interference
real 4096-QAM performance
real 320 MHz throughput
vendor firmware performance
real chipset DMA/IRQ behavior
```

---

# 31. Final Milestone Definition

## Milestone 1

```text
Virtual AP + STA
WPA2 connection
```

## Milestone 2

```text
Authentication
Association
M1/M2/M3/M4 capture
```

## Milestone 3

```text
Wrong password
Deauth
Reconnect
```

## Milestone 4

```text
Network namespaces
IP data path
```

## Milestone 5

```text
cfg80211/mac80211 tracing
```

## Milestone 6

```text
WPA3 SAE
```

## Milestone 7

```text
EHT capability check
Single-link EHT
```

## Milestone 8

```text
MLO capability check
```

## Milestone 9

```text
2-link AP MLD ↔ STA MLD
```

## Milestone 10

```text
MLO link failure
```

## Milestone 11

```text
mac80211_hwsim driver instrumentation
```

---

# 32. Implementation Order

Codex MUST implement in this exact order:

```text
doctor
  ↓
hwsim
  ↓
WPA2 AP/STA
  ↓
packet capture
  ↓
failure injection
  ↓
network namespace
  ↓
kernel tracing
  ↓
WPA3
  ↓
Wi-Fi 7 capability check
  ↓
single-link EHT
  ↓
MLO capability check
  ↓
MLO
  ↓
MLO fault injection
  ↓
driver modification
```

Do NOT start by implementing MLO.

---

# 33. First Codex Task

For the first implementation pass, implement ONLY:

```text
README.md

scripts/00_doctor.sh
scripts/02_load_hwsim.sh
scripts/04_prepare_interfaces.sh

scripts/10_start_wpa2_ap.sh
scripts/11_start_wpa2_sta.sh
scripts/12_verify_connection.sh

scripts/30_capture_hwsim.sh

scripts/cleanup.sh

config/wpa2/hostapd.conf
config/wpa2/wpa_supplicant.conf

Makefile
```

Do not implement EHT/MLO yet.

First acceptance test:

```text
sudo modprobe mac80211_hwsim radios=2

AP starts

STA connects

iw reports association

hostapd sees station

EAPOL handshake can be captured

cleanup returns environment to original state
```

After baseline passes, proceed to Phase 2.

---

# 34. Coding Requirements

Shell scripts:

```text
set -euo pipefail
```

Provide useful error messages.

Do not assume:

```text
wlan0
wlan1
phy0
phy1
```

Discover them dynamically.

Functions should include:

```text
log_info
log_warn
log_error
require_command
require_root
cleanup_on_error
```

Support:

```bash
--dry-run
--verbose
```

where practical.

All scripts must be idempotent where possible.

---

# 35. Desired Final Technical Story

完成後，本專案應能展示：

```text
Userspace
hostapd / wpa_supplicant
        ↓
nl80211
        ↓
cfg80211
        ↓
mac80211
        ↓
mac80211_hwsim
        ↓
802.11 frame simulation
```

並實際展示：

```text
Scan
Authentication
Association
WPA handshake
Data path
Failure isolation
Kernel tracing
EHT
MLO
SoftMAC driver instrumentation
```

專案應優先追求：

```text
correctness
reproducibility
observability
debuggability
```

而不是一次加入大量 feature。
