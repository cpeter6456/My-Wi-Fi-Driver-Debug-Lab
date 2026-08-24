請先閱讀目前 repository：

```text
PROJECT_SPEC.md
README.md
Makefile
scripts/
config/
docs/
tools/
driver/
```

並確認 Iteration 1～3 已完成。

本次是：

# Iteration 4 — mac80211_hwsim Driver Source Study + Driver Instrumentation

本次目標是從：

```text
Userspace
   ↓
nl80211
   ↓
cfg80211
   ↓
mac80211
   ↓
mac80211_hwsim
```

繼續深入到：

```text
struct ieee80211_ops
driver callbacks
TX path
RX path
interface lifecycle
frame type/subtype
```

本次重點是：

> 理解 mac80211 如何呼叫 SoftMAC driver，並對 `mac80211_hwsim` 做最小、安全、可回復的 instrumentation。

---

# 1. Prerequisites

目前 baseline：

```text
Ubuntu 22.04 VM

Kernel:
6.8.0-124-generic

hostapd:
2.10

wpa_supplicant:
2.10

iw:
5.16
```

Iteration 1 已完成：

```text
mac80211_hwsim
↓
AP + STA
↓
WPA2
↓
Association
↓
4-way handshake
```

Iteration 2 已完成：

```text
Network Namespace
↓
AP / STA independent stack
↓
IP Data Path
↓
Failure Injection
```

Iteration 3 已完成：

```text
cfg80211 tracing
mac80211 tracing
connection trace
wrong PSK trace
AP restart trace
```

不要重新設計前面三輪。

---

# 2. 本次只做

實作：

```text
1. Locate exact kernel source corresponding to running environment
2. Study mac80211_hwsim.c
3. Find struct ieee80211_ops
4. Document driver callback relationships
5. Identify TX path
6. Identify RX path
7. Build a safe experimental hwsim module if feasible
8. Add TX/RX counters
9. Add frame type/subtype instrumentation
10. Add interface lifecycle logging
11. Use dynamic debug / ratelimited logging where possible
12. Verify WPA2 baseline still works with modified module
13. Generate driver debug report
```

---

# 3. 本次不要做

不要實作：

```text
WPA3 SAE

Wi-Fi 7
802.11be
EHT
MLO

6 GHz
320 MHz

vendor driver

Realtek / MediaTek / Qualcomm driver modification

firmware reverse engineering

DMA / IRQ modification

kernel upgrade

GRUB modification
```

不要直接修改目前 running kernel 安裝內容。

---

# 4. Main Architecture

本 iteration 要理解：

```text
                    mac80211
                       |
                       |
              struct ieee80211_ops
                       |
          +------------+-------------+
          |            |             |
        start         stop           tx
          |            |             |
          +------------+-------------+
                       |
               mac80211_hwsim
                       |
                  virtual radio
```

更完整：

```text
Application
    |
TCP/IP
    |
net_device
    |
mac80211
    |
ieee80211_ops
    |
mac80211_hwsim
    |
virtual air
```

RX：

```text
virtual air
    |
mac80211_hwsim
    |
mac80211 RX API
    |
mac80211
    |
net_device
    |
Linux network stack
    |
Application
```

---

# 5. Files To Add

新增：

```text
driver/
├── README.md
├── notes/
│   ├── mac80211_hwsim_source.md
│   ├── ieee80211_ops.md
│   ├── tx-path.md
│   ├── rx-path.md
│   └── frame-control.md
│
├── patches/
│   ├── 0001-hwsim-debug-counters.patch
│   ├── 0002-hwsim-frame-debug.patch
│   └── 0003-hwsim-interface-debug.patch
│
└── build/
```

新增：

```text
scripts/
├── 80_driver_doctor.sh
├── 81_locate_kernel_source.sh
├── 82_build_hwsim_module.sh
├── 83_load_debug_hwsim.sh
├── 84_unload_debug_hwsim.sh
├── 85_monitor_driver_log.sh
├── 86_test_driver_txrx.sh
├── 87_test_frame_types.sh
└── 88_restore_stock_hwsim.sh
```

新增：

```text
tools/
├── parse_hwsim_debug.py
└── frame_control_decode.py
```

必要時修改：

```text
README.md
Makefile
.gitignore
scripts/cleanup.sh
```

---

# 6. Driver Doctor

建立：

```text
scripts/80_driver_doctor.sh
```

檢查：

```bash
uname -r

modinfo mac80211_hwsim

modinfo mac80211

modinfo cfg80211
```

檢查 build environment：

```text
gcc
make
bc
flex
bison
libelf-dev
linux headers
kernel build tree
```

確認：

```text
/lib/modules/$(uname -r)/build
```

是否存在。

輸出：

```text
=== Driver Development Environment ===

Running kernel:
6.8.0-124-generic

Kernel headers:
PASS

Kernel build directory:
PASS

mac80211_hwsim:
PASS

mac80211:
PASS

cfg80211:
PASS

gcc:
PASS

make:
PASS

Result:
READY / BLOCKED
```

如果缺 dependencies：

只顯示建議 command。

不要自動 upgrade kernel。

---

# 7. Locate Matching Kernel Source

建立：

```text
scripts/81_locate_kernel_source.sh
```

目標：

找出與目前 Ubuntu kernel：

```text
6.8.0-124-generic
```

盡可能相符的 source。

優先檢查：

```text
/usr/src/

/lib/modules/$(uname -r)/build
```

如果只有 headers：

清楚標示：

```text
Full kernel source:
NOT FOUND
```

如果需要下載 Ubuntu source：

只提供/document command 或建立 explicit setup target。

不要自動覆寫系統 kernel。

---

# 8. Source Study

研究：

```text
drivers/net/wireless/virtual/mac80211_hwsim.c
```

建立：

```text
driver/notes/mac80211_hwsim_source.md
```

至少回答：

```text
1. mac80211_hwsim 如何向 mac80211 註冊？

2. 哪裡呼叫 ieee80211_alloc_hw()？

3. 哪裡呼叫 ieee80211_register_hw()？

4. struct ieee80211_ops 在哪裡定義？

5. hwsim 提供哪些 ieee80211_ops callbacks？

6. TX callback 是哪一個？

7. interface add/remove callback 是哪一個？

8. channel/config handling 在哪裡？

9. radio object 如何表示？

10. frame 如何從一個 simulated radio 傳到另一個 radio？
```

所有 function name：

必須從實際 source 確認。

不要依照記憶猜 function。

---

# 9. ieee80211_ops Documentation

建立：

```text
driver/notes/ieee80211_ops.md
```

整理實際：

```c
struct ieee80211_ops
```

但不要複製大段 kernel source。

只列：

```text
callback name
purpose
when mac80211 calls it
hwsim implementation function
```

例如：

```text
Callback        Purpose

.start          bring driver/radio up
.stop           stop driver/radio
.tx             transmit 802.11 frame
.add_interface  add virtual interface
.remove_interface
.config         configuration change
...
```

實際 callback 以目前 kernel source 為準。

---

# 10. TX Path Study

建立：

```text
driver/notes/tx-path.md
```

從 conceptual flow 開始：

```text
Application
   ↓
Socket
   ↓
Linux Network Stack
   ↓
net_device
   ↓
mac80211 TX
   ↓
driver TX callback
   ↓
mac80211_hwsim
   ↓
virtual air
```

然後從目前 source / trace 中找出：

```text
mac80211 TX function
↓
ieee80211_ops.tx
↓
hwsim TX implementation
```

如果確定 function names：

記錄。

如果無法確定：

標成：

```text
UNVERIFIED
```

不可猜測。

---

# 11. RX Path Study

建立：

```text
driver/notes/rx-path.md
```

conceptual：

```text
virtual air
   ↓
mac80211_hwsim
   ↓
mac80211 RX API
   ↓
mac80211
   ↓
network stack
```

確認 hwsim 實際如何：

```text
deliver frame
↓
into mac80211 RX
```

記錄：

```text
function names
skb flow
radio selection
channel matching
```

但只記錄 source 真正證明的內容。

---

# 12. Frame Control Study

建立：

```text
driver/notes/frame-control.md
```

解釋：

```text
IEEE 802.11 Frame Control
```

至少分類：

```text
Management
Control
Data
```

Management：

```text
Association Request
Association Response
Probe Request
Probe Response
Beacon
Authentication
Deauthentication
Disassociation
```

建立：

```text
tools/frame_control_decode.py
```

輸入：

```text
frame_control hex
```

例如：

```bash
python3 tools/frame_control_decode.py 0x0080
```

輸出：

```text
Type:
Management

Subtype:
Beacon
```

實作必須依 IEEE 802.11 frame control bit field。

---

# 13. Safe Modification Strategy

不要直接修改：

```text
/lib/modules/.../mac80211_hwsim.ko
```

原始 module。

工作方式應該是：

```text
kernel source copy
↓
local modification
↓
local build
↓
local experimental .ko
↓
explicit test
↓
restore stock module
```

所有實驗 binary/module 放：

```text
driver/build/
```

不要覆蓋系統：

```text
/lib/modules/
```

除非使用者之後明確要求。

---

# 14. Module Build Feasibility

建立：

```text
scripts/82_build_hwsim_module.sh
```

先判斷：

```text
Can mac80211_hwsim be safely built out-of-tree
against current kernel?
```

如果可以：

build experimental module。

如果因 kernel internal dependencies 無法單獨安全 build：

不要 hack 系統。

輸出：

```text
OUT_OF_TREE_BUILD_NOT_SUPPORTED
```

並保留 patch/source study 部分。

可以改採：

```text
full matching kernel source/module build workflow
```

但不要自動執行完整 kernel rebuild。

---

# 15. Patch 1 — TX/RX Counters

第一個 patch：

```text
driver/patches/0001-hwsim-debug-counters.patch
```

加入 debug counters，例如：

```text
tx_frames
rx_frames
```

如果適合：

```text
atomic64_t
```

或 source context 更適合的 counter primitive。

不要引入：

```text
race condition
unsafe global state
```

如果每個 radio 更合理：

使用 per-radio counter。

---

# 16. Logging Strategy

禁止在每一 packet：

```c
pr_info(...)
```

造成 log flood。

優先：

```text
pr_debug()
dynamic_debug
pr_info_ratelimited()
tracepoint
debugfs
```

根據 source/context 選最合理方法。

如果使用 debug log：

必須有 prefix：

```text
hwsim-lab:
```

例如：

```text
hwsim-lab: tx radio=0 count=100
```

---

# 17. Patch 2 — Frame Type Instrumentation

建立：

```text
0002-hwsim-frame-debug.patch
```

在 TX path 中讀：

```text
struct ieee80211_hdr
frame_control
```

分類：

```text
Management
Control
Data
```

Management 再辨識：

```text
Beacon
Probe Request
Probe Response
Authentication
Association Request
Association Response
Deauthentication
Disassociation
```

log 範例：

```text
hwsim-lab:
TX radio=0
type=management
subtype=authentication
len=30
```

不要印 packet payload。

不要 dump Wi-Fi key material。

---

# 18. Patch 3 — Interface Lifecycle

建立：

```text
0003-hwsim-interface-debug.patch
```

觀察：

```text
start
stop
add_interface
remove_interface
configuration changes
```

log：

```text
hwsim-lab:
add_interface
radio=0
iftype=AP

hwsim-lab:
add_interface
radio=1
iftype=STATION
```

實際 callback/function 以 source 為準。

---

# 19. Load Experimental Module

建立：

```text
scripts/83_load_debug_hwsim.sh
```

流程：

```text
verify no active project Wi-Fi test
↓
unload stock mac80211_hwsim if safe
↓
load experimental local module
↓
radios=2
↓
verify interfaces
```

如果：

```text
module in use
```

不要 force remove。

報錯並停止。

禁止：

```bash
rmmod -f
```

---

# 20. Restore Stock Module

建立：

```text
scripts/88_restore_stock_hwsim.sh
```

流程：

```text
stop project AP/STA
↓
remove experimental module
↓
modprobe normal system mac80211_hwsim
```

驗證：

```bash
modinfo mac80211_hwsim
```

確認 source/filename 回到 system path。

---

# 21. Driver Log Monitor

建立：

```text
scripts/85_monitor_driver_log.sh
```

可以使用：

```bash
journalctl -k -f
```

或：

```bash
dmesg -w
```

並 filter：

```text
hwsim-lab:
```

不要清空 kernel ring buffer。

不要執行：

```bash
dmesg -C
```

---

# 22. TX/RX Test

建立：

```text
scripts/86_test_driver_txrx.sh
```

使用 Iteration 2 namespace environment：

```text
AP = 10.10.0.1
STA = 10.10.0.2
```

執行：

```bash
ip netns exec sta_ns ping -c 10 10.10.0.1
```

確認：

```text
TX counter increases
RX activity observed
ping succeeds
```

產生：

```text
logs/driver/txrx_<timestamp>.log
```

---

# 23. Management Frame Test

建立：

```text
scripts/87_test_frame_types.sh
```

測試完整 connect：

```text
start AP
↓
start STA
↓
connect
```

預期 instrumentation 至少觀察到部分：

```text
Beacon
Authentication
Association
Data
```

實際看到哪些 frame 以 driver behavior 為準。

不要 fake：

```text
Probe
M1
M2
...
```

如果沒有被 instrumentation point 看到，就報：

```text
NOT OBSERVED
```

---

# 24. EAPOL Classification

EAPOL 屬於：

```text
802.11 Data frame payload
```

不要把：

```text
EAPOL M1/M2/M3/M4
```

誤分類成 802.11 Management frame。

PCAP：

```text
EAPOL
```

driver frame parser：

```text
802.11 Data
```

這一點請在：

```text
driver/notes/frame-control.md
```

明確說明。

---

# 25. Correlate Driver Log + PCAP + Trace

這是 Iteration 4 最重要的學習成果。

例如：

```text
Wireshark:
Authentication frame

        ↓ same time

mac80211 trace:
driver/API activity

        ↓

hwsim instrumentation:
TX type=management
subtype=authentication
```

建立：

```text
docs/driver-correlation.md
```

說明：

```text
Packet level
    +
Kernel framework level
    +
Driver level
```

三層 Debug。

---

# 26. Driver Debug Architecture

README 加：

```text
                 Wireshark
                    |
              packet level
                    |
                    v
STA =========================== AP
                    |
                    |
              mac80211 trace
                    |
             framework level
                    |
                    v
              ieee80211_ops
                    |
                    v
            mac80211_hwsim
                    |
               driver log
```

---

# 27. Python Log Parser

建立：

```text
tools/parse_hwsim_debug.py
```

輸入：

```text
kernel driver log
```

統計：

```text
TX frames
RX frames

Management frames
Control frames
Data frames
```

Management：

```text
Beacon
Probe Request
Probe Response
Authentication
Association
Deauth
Disassoc
```

輸出例如：

```text
=== mac80211_hwsim Debug Summary ===

TX total:
542

RX total:
511

TX Management:
31

TX Control:
85

TX Data:
426

Management subtype:

Beacon:
10

Authentication:
2

Association:
2

Deauthentication:
0
```

若 log 不足：

只統計可觀察資料。

---

# 28. Driver Test Report

每次 test 保存：

```text
logs/driver/<timestamp>/
```

至少：

```text
environment.txt
driver.log
hostapd.log
wpa_supplicant.log
trace.txt
sta_link.txt
ap_station.txt
summary.txt
```

如果有 PCAP：

```text
capture.pcap
```

---

# 29. Makefile

新增：

```bash
make driver-doctor

make driver-source

make driver-build

make driver-load

make driver-log

make driver-test

make driver-frame-test

make driver-restore
```

以及：

```bash
make driver-lab
```

但 `driver-lab` 不可自動修改系統 kernel module。

如果需要 experimental module：

要求 explicit：

```bash
make driver-load
```

---

# 30. Safety Requirement

任何 module operation 都必須顯示：

```text
Running kernel:
...

Stock module:
...

Experimental module:
...
```

並在 load 前確認：

```text
experimental module path
```

禁止意外：

```text
load wrong kernel version module
```

檢查：

```text
vermagic
```

例如：

```bash
modinfo <experimental.ko>
```

確認與：

```bash
uname -r
```

相容。

---

# 31. Module Load Failure

如果出現：

```text
invalid module format
Unknown symbol
vermagic mismatch
```

不要繼續 hack。

保存錯誤：

```text
logs/driver/module-load-error.txt
```

並停止。

不要：

```text
disable module version checking
force module load
```

---

# 32. Acceptance Test A — Driver Source

必須能指出：

```text
mac80211_hwsim source file
struct ieee80211_ops
TX implementation
interface callbacks
registration path
```

PASS。

---

# 33. Acceptance Test B — TX/RX Flow

文件必須能解釋：

```text
mac80211
↓
ieee80211_ops
↓
mac80211_hwsim
```

以及 RX 反方向。

PASS。

---

# 34. Acceptance Test C — Experimental Instrumentation

如果 local experimental module 能安全 build/load：

測：

```text
WPA2 AP + STA
```

仍然：

```text
CONNECTED
```

PASS。

如果 current Ubuntu kernel packaging 導致無法安全 standalone build：

標記：

```text
BLOCKED_BY_BUILD_ENVIRONMENT
```

但 source study 與 patch 必須完成。

---

# 35. Acceptance Test D — Driver Logs

至少觀察：

```text
interface lifecycle
```

以及：

```text
TX frame activity
```

如果 RX instrumentation 可安全實作：

也要觀察 RX。

PASS。

---

# 36. Acceptance Test E — Frame Classification

完整 WPA2 connection 中至少：

```text
Management
Data
```

兩類 frame 能被 instrumentation 正確分類。

不要要求每種 subtype 必然出現。

PASS。

---

# 37. Acceptance Test F — Baseline Regression

修改 driver 後：

```text
Association:
PASS

4-way handshake:
PASS

STA connected:
PASS

ping:
PASS
```

如果 instrumentation 破壞 baseline：

Iteration 4：

```text
FAIL
```

必須先修，不可繼續下一階段。

---

# 38. Acceptance Test G — Restore

執行：

```bash
make driver-restore
```

之後：

```text
stock mac80211_hwsim restored
```

原本 Iteration 1～3：

```text
make load
make namespace
make ns-lab
```

仍可正常工作。

PASS。

---

# 39. README Update

加入：

```text
## Iteration 4 — SoftMAC Driver Internals
```

解釋：

```text
cfg80211
vs
mac80211
vs
driver
```

核心：

```text
cfg80211
= configuration framework

mac80211
= SoftMAC framework

mac80211_hwsim
= SoftMAC driver
```

再解釋：

```text
struct ieee80211_ops
```

是：

```text
mac80211 → driver
```

的重要 callback interface。

---

# 40. Interview-Oriented Documentation

建立：

```text
docs/interview-driver-notes.md
```

至少回答：

```text
Q1:
mac80211_hwsim 為什麼算 driver？

Q2:
mac80211 跟 driver 怎麼溝通？

Q3:
struct ieee80211_ops 是什麼？

Q4:
driver TX callback 什麼時候被呼叫？

Q5:
802.11 Management / Control / Data frame 怎麼分類？

Q6:
Authentication/Association frame 在哪一類？

Q7:
EAPOL 是 Management frame 嗎？

Q8:
如何 Debug：
userspace → kernel framework → driver？

Q9:
mac80211_hwsim 與真正 vendor Wi-Fi driver 有什麼差異？

Q10:
為什麼 hwsim 不能代表真實 RF performance？
```

---

# 41. Important Technical Limitation

README 明確寫：

這次修改：

```text
mac80211_hwsim
```

代表：

```text
Linux virtual SoftMAC driver development experience
```

不代表：

```text
production MediaTek driver
production Qualcomm driver
production Realtek driver
vendor firmware development
RF PHY implementation
```

---

# 42. Final Technical Story

Iteration 4 完成後：

```text
             wpa_supplicant
                   |
                nl80211
                   |
                cfg80211
                   |
                mac80211
                   |
          struct ieee80211_ops
                   |
         mac80211_hwsim
                   |
             virtual air
```

Debug：

```text
Wireshark
↓
802.11 packet

hostapd / wpa_supplicant
↓
userspace state

trace-cmd
↓
cfg80211/mac80211

hwsim instrumentation
↓
driver TX/RX
```

---

# 43. Stop Condition

完成上述 Acceptance Tests 後停止。

不要開始：

```text
WPA3
EHT
MLO
Wi-Fi 7
```

Iteration 4 完成後請回報：

1. 找到的 mac80211_hwsim source path。
2. `struct ieee80211_ops` 實際有哪些重要 callbacks。
3. hwsim TX callback 實際是哪個 function。
4. RX path 如何把 frame 送回 mac80211。
5. 新增哪些 patch。
6. 是否成功 build experimental module。
7. 如果 build 失敗，原因是什麼。
8. instrumentation 實際看到哪些 frame type/subtype。
9. WPA2 baseline regression test 結果。
10. 如何 restore stock module。
11. Known limitations。
12. 不要自動開始 Iteration 5。
