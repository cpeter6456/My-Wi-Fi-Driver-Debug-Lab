請先閱讀目前 repository：

```text
PROJECT_SPEC.md
README.md
Makefile
scripts/
config/
docs/
```

並檢查 Iteration 1 與 Iteration 2 現有實作。

本次是：

# Iteration 3 — Linux Wi-Fi Kernel Tracing / Driver Debug

本次目標是把目前已經可以正常工作的：

```text
hostapd / wpa_supplicant
        ↓
nl80211
        ↓
cfg80211
        ↓
mac80211
        ↓
mac80211_hwsim
```

實際透過 Linux tracing framework 觀察。

---

# 1. Prerequisites

目前環境：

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

Iteration 1 應已完成：

```text
mac80211_hwsim
↓
Virtual AP + STA
↓
WPA2
↓
Authentication
↓
Association
↓
4-way handshake
```

Iteration 2 應已完成：

```text
ap_ns
sta_ns
↓
independent network stacks
↓
10.10.0.1
10.10.0.2
↓
ping
↓
failure injection
```

請不要重新設計 Iteration 1/2。

只有遇到阻止 tracing 的 bug 時，才能做最小必要修正。

---

# 2. 本次只做

實作：

```text
1. Kernel tracing capability detection
2. cfg80211 trace
3. mac80211 trace
4. Combined Wi-Fi connection trace
5. WPA2 successful connection trace
6. Wrong PSK failure trace
7. AP restart / reconnect trace
8. trace report generation
9. basic trace parser
10. Wi-Fi stack / call-flow documentation
```

---

# 3. 本次不要做

禁止開始：

```text
WPA3 / SAE

Wi-Fi 7
802.11be
EHT
MLO
6 GHz
320 MHz

kernel upgrade

kernel source modification

mac80211_hwsim source modification

custom kernel module build

driver printk instrumentation

eBPF tracing
```

這些全部留到後續 iteration。

---

# 4. Architecture

Iteration 3 要觀察：

```text
                      User Space

           hostapd               wpa_supplicant
              |                       |
              +------ nl80211 --------+
                         |
================================================
                      Kernel
================================================
                         |
                     cfg80211
                         |
                     mac80211
                         |
                 mac80211_hwsim
                         |
                  simulated radio
```

Tracing：

```text
                     trace-cmd
                        |
          +-------------+-------------+
          |                           |
      cfg80211                     mac80211
       events                       events
          |                           |
          +-------------+-------------+
                        |
                    trace.dat
                        |
                 trace-cmd report
                        |
                    parser
                        |
                human-readable
                  Wi-Fi report
```

---

# 5. Files To Add

新增：

```text
scripts/
├── 40_trace_doctor.sh
├── 41_list_wifi_tracepoints.sh
├── 42_trace_cfg80211.sh
├── 43_trace_mac80211.sh
├── 44_trace_connection.sh
├── 45_trace_wrong_psk.sh
├── 46_trace_ap_restart.sh
└── 47_trace_report.sh
```

新增：

```text
tools/
├── parse_wifi_trace.py
└── trace_summary.py
```

新增：

```text
docs/
├── kernel-tracing.md
├── wifi-call-flow.md
└── trace-analysis.md
```

建立：

```text
logs/
└── traces/
    ├── success/
    ├── wrong_psk/
    └── ap_restart/
```

如果需要，可以修改：

```text
README.md
Makefile
.gitignore
```

---

# 6. Trace Capability Doctor

建立：

```text
scripts/40_trace_doctor.sh
```

檢查：

```text
debugfs
tracefs
trace-cmd
kernel tracing config
cfg80211 events
mac80211 events
```

先檢查：

```bash
mount | grep debugfs
mount | grep tracefs
```

以及：

```bash
trace-cmd list
```

檢查 kernel config：

```text
CONFIG_TRACING
CONFIG_EVENT_TRACING
CONFIG_FTRACE
```

來源可使用：

```text
/boot/config-$(uname -r)
```

如果 `/sys/kernel/tracing` 存在，優先使用。

如果環境只有：

```text
/sys/kernel/debug/tracing
```

也要支援。

---

# 7. 不要假設 tracepoints 一定存在

非常重要：

不要直接假設：

```text
cfg80211
mac80211
```

所有 event 都一定存在。

先執行：

```bash
trace-cmd list
```

並偵測：

```text
cfg80211
mac80211
```

實際有哪些 event。

例如輸出：

```text
=== Wi-Fi Trace Capability ===

cfg80211:
AVAILABLE

mac80211:
AVAILABLE

mac80211_msg:
AVAILABLE / NOT AVAILABLE

mac80211 driver API events:
AVAILABLE

tracefs:
AVAILABLE

Result:
PASS
```

如果某些 event 不存在：

```text
SKIP
```

不要 fake event。

---

# 8. List Tracepoints

建立：

```text
scripts/41_list_wifi_tracepoints.sh
```

輸出：

```text
Available cfg80211 tracepoints
================================

...

Available mac80211 tracepoints
================================

...
```

同時保存：

```text
logs/traces/available_tracepoints.txt
```

可以使用：

```bash
trace-cmd list | grep cfg80211

trace-cmd list | grep mac80211
```

但 parser 不可以只依賴固定名稱。

---

# 9. cfg80211 Trace

建立：

```text
scripts/42_trace_cfg80211.sh
```

使用目前 kernel 真正存在的：

```text
cfg80211
```

event。

基本概念：

```bash
sudo trace-cmd record \
    -e cfg80211
```

但 script 必須：

```text
start trace
↓
等待指定測試動作
↓
stop trace
↓
保存 trace.dat
↓
產生 report
```

不要無限等待。

支援：

```text
--duration
```

例如：

```bash
./scripts/42_trace_cfg80211.sh --duration 20
```

output：

```text
logs/traces/cfg80211.dat
logs/traces/cfg80211.txt
```

---

# 10. mac80211 Trace

建立：

```text
scripts/43_trace_mac80211.sh
```

使用：

```bash
trace-cmd record \
    -e mac80211
```

或根據實際 kernel tracepoints 建立 equivalent command。

output：

```text
logs/traces/mac80211.dat
logs/traces/mac80211.txt
```

README 要說明：

mac80211 trace 的主要目的不是抓 Wi-Fi packet 本身。

packet 用：

```text
tcpdump / hwsim monitor
```

trace-cmd 是觀察：

```text
kernel function / state / driver API interaction
```

---

# 11. Combined Connection Trace

本 iteration 最重要 script：

```text
scripts/44_trace_connection.sh
```

自動執行一個完整 WPA2 connection trace。

預期：

```text
cleanup current connection
        ↓
start cfg80211 trace
        +
start mac80211 trace
        ↓
start AP
        ↓
start STA
        ↓
wait CONNECTED
        ↓
wait association confirmed
        ↓
stop trace
        ↓
generate report
```

保留：

```text
trace.dat
trace.txt
hostapd.log
wpa_supplicant.log
iw_sta_link.txt
iw_ap_station.txt
```

目錄：

```text
logs/traces/success/<timestamp>/
```

例如：

```text
logs/traces/success/20260821-230000/
├── environment.txt
├── trace.dat
├── trace.txt
├── hostapd.log
├── wpa_supplicant.log
├── sta_link.txt
└── ap_station.txt
```

---

# 12. Environment Snapshot

每次 trace test 保存：

```bash
uname -a
hostapd -v
wpa_supplicant -v
iw --version
```

以及：

```bash
lsmod | grep -E 'cfg80211|mac80211|hwsim'
```

保存：

```text
environment.txt
```

確保 trace 可重現。

---

# 13. Successful Connection Timeline

建立 parser 之後，希望可以產生：

```text
=== Wi-Fi Connection Trace Summary ===

Test:
WPA2 Successful Connection

Userspace:
hostapd started
wpa_supplicant started

802.11 state:

SCAN
  ↓
AUTHENTICATING
  ↓
AUTHENTICATED
  ↓
ASSOCIATING
  ↓
ASSOCIATED
  ↓
KEY ESTABLISHMENT
  ↓
CONNECTED

cfg80211 activity:
detected

mac80211 activity:
detected

AP station:
present

STA link:
connected

Overall:
PASS
```

不要要求 parser 能百分之百從 kernel trace 推導所有 802.11 protocol stages。

允許整合：

```text
kernel trace
+
hostapd log
+
wpa_supplicant log
+
iw output
```

產生 summary。

---

# 14. Trace Correlation

在：

```text
docs/trace-analysis.md
```

說明如何把三種資料關聯：

```text
PCAP
+
Userspace log
+
Kernel trace
```

例如：

```text
PCAP:

Association Request
Association Response
      ↓

wpa_supplicant:

Associated with xx:xx...
      ↓

cfg80211/mac80211 trace:

station/interface/state related events
```

目的不是假設 event 名稱固定，而是教使用者：

```text
same timestamp window
same interface
same MAC
same connection attempt
```

做 correlation。

---

# 15. Wrong PSK Kernel Trace

建立：

```text
scripts/45_trace_wrong_psk.sh
```

沿用 Iteration 2 的 wrong PSK test。

預期高層：

```text
Scan
PASS

802.11 Authentication
PASS

Association
PASS

WPA key establishment
FAIL
```

同時記錄：

```text
cfg80211 trace
mac80211 trace
hostapd log
wpa_supplicant log
pcap if available
```

保存：

```text
logs/traces/wrong_psk/<timestamp>/
```

至少包含：

```text
trace.dat
trace.txt
hostapd.log
wpa_supplicant.log
summary.txt
```

---

# 16. Successful vs Wrong PSK Comparison

產生：

```text
docs/trace-analysis.md
```

或 runtime report：

```text
success_vs_wrong_psk.txt
```

格式例如：

```text
=======================================
SUCCESS vs WRONG PSK
=======================================

             SUCCESS       WRONG PSK

Scan         PASS          PASS
Auth         PASS          PASS
Assoc        PASS          PASS
4-Way        PASS          FAIL
Connected    YES           NO

cfg80211
events       observed      observed

mac80211
events       observed      observed
```

不要編造：

```text
exact function X caused failure
```

除非 trace 真正證明。

---

# 17. AP Restart Trace

建立：

```text
scripts/46_trace_ap_restart.sh
```

流程：

```text
STA CONNECTED
      ↓
start trace
      ↓
stop project hostapd
      ↓
observe disconnect
      ↓
restart hostapd
      ↓
STA reconnect
      ↓
stop trace
```

觀察：

```text
station state
disconnect
interface activity
reassociation / reconnection
```

保存：

```text
logs/traces/ap_restart/<timestamp>/
```

---

# 18. Trace Report Tool

建立：

```text
scripts/47_trace_report.sh
```

usage：

```bash
./scripts/47_trace_report.sh \
    logs/traces/success/<timestamp>/trace.dat
```

執行：

```bash
trace-cmd report -i <trace.dat>
```

輸出：

```text
trace.txt
```

可支援 filter：

```text
--cfg80211

--mac80211

--interface <iface>

--mac <address>
```

filter 不一定要改 trace.dat。

可以在 report text 後做 grep/filter。

---

# 19. Python Trace Parser

建立：

```text
tools/parse_wifi_trace.py
```

目的：

不是建立完整 Linux trace parser。

只需要：

```text
read trace-cmd report text
↓
分類 subsystem
↓
統計 events
↓
建立簡單 summary
```

例如：

```text
=== Kernel Wi-Fi Trace ===

cfg80211 events:
143

mac80211 events:
381

Top cfg80211 events:
...

Top mac80211 events:
...

Interfaces observed:
...

MAC addresses observed:
...
```

不要依賴第三方 Python package。

優先 Python standard library。

---

# 20. Trace Summary

建立：

```text
tools/trace_summary.py
```

輸入：

```text
trace.txt
hostapd.log
wpa_supplicant.log
```

產生：

```text
Connection Trace Summary

Association:
observed

Connected event:
observed

Kernel cfg80211 activity:
observed

Kernel mac80211 activity:
observed

Security handshake:
successful
```

如果無法判斷：

```text
UNKNOWN
```

不要猜。

---

# 21. Wi-Fi Call Flow Documentation

建立：

```text
docs/wifi-call-flow.md
```

先描述 conceptual flow：

```text
wpa_supplicant
     |
     | nl80211
     v
cfg80211
     |
     v
mac80211
     |
     | driver API
     v
mac80211_hwsim
```

並說明：

```text
nl80211
= userspace ↔ kernel wireless interface

cfg80211
= wireless configuration framework

mac80211
= SoftMAC framework

mac80211_hwsim
= virtual SoftMAC driver
```

---

# 22. Scan Flow Documentation

文件描述 conceptual flow：

```text
iw / wpa_supplicant
        |
     nl80211
        |
     cfg80211
        |
     mac80211
        |
mac80211_hwsim
        |
 virtual air
```

不要宣稱某個 kernel function 一定存在或一定按照固定 call chain 執行。

如果要加入 function name：

必須：

```text
grep current kernel source
或
trace actual running kernel
```

確認後才能寫。

---

# 23. Association Flow

文件描述：

```text
STA
 |
Authentication
 |
Association
 |
mac80211 station state changes
 |
associated
```

將：

```text
PCAP
userspace log
kernel trace
```

三種觀察方式對照。

例如：

```text
802.11 Layer
Association Response

Userspace
wpa_supplicant associated event

Kernel
cfg80211/mac80211 station state activity
```

---

# 24. Key Installation Investigation

如果 current tracepoints 可以觀察 encryption/key related events：

收集並文件化。

例如研究：

```text
set key
install key
key state
```

但：

不要假設特定 tracepoint 必定存在。

如果沒有：

```text
Key-specific tracepoint:
NOT AVAILABLE
```

仍然可以透過：

```text
wpa_supplicant
hostapd
PCAP
```

判斷 handshake。

---

# 25. Optional wpa_supplicant Linux Tracing

檢查目前 wpa_supplicant 是否支援 Linux tracing integration。

不要假設 distro binary 有：

```text
CONFIG_DEBUG_LINUX_TRACING
```

如果不支援：

```text
SKIP
```

不要 rebuild wpa_supplicant。

本 iteration 的核心是：

```text
cfg80211
+
mac80211
```

不是 userspace trace integration。

---

# 26. README Update

新增：

```text
## Iteration 3 — Kernel Wi-Fi Tracing
```

說明三層 debug：

```text
Layer 1
PCAP

看 802.11 / EAPOL packets


Layer 2
hostapd / wpa_supplicant

看 userspace Wi-Fi state machine


Layer 3
cfg80211 / mac80211 trace

看 kernel wireless activity
```

加入：

```text
              PCAP
                |
        802.11 packets

hostapd / supplicant
                |
        userspace state

cfg80211 / mac80211
                |
          kernel state
```

---

# 27. Makefile

新增：

```bash
make trace-doctor

make trace-list

make trace-cfg80211

make trace-mac80211

make trace-connect

make trace-wrong-psk

make trace-ap-restart
```

以及：

```bash
make trace-lab
```

`make trace-lab` 可執行：

```text
environment check
↓
baseline connection
↓
kernel tracing
↓
generate report
```

但：

不要進入：

```text
WPA3
EHT
MLO
```

---

# 28. Example Manual Workflow

README 提供類似：

```bash
make doctor

make load

make namespace

make ns-ap

make ns-sta

make ns-ip

make ns-test
```

確認 baseline 正常後：

```bash
make trace-doctor

make trace-list

make trace-connect
```

分析：

```bash
trace-cmd report \
    -i logs/traces/success/<timestamp>/trace.dat
```

或：

```bash
python3 tools/parse_wifi_trace.py \
    logs/traces/success/<timestamp>/trace.txt
```

---

# 29. Acceptance Test A — Trace Capability

執行：

```bash
make trace-doctor
```

必須明確顯示：

```text
trace-cmd:
PASS

tracefs/debugfs:
PASS

cfg80211 tracepoints:
PASS / NOT AVAILABLE

mac80211 tracepoints:
PASS / NOT AVAILABLE
```

至少 mac80211/cfg80211 tracing 要有可用資訊，否則本 iteration 標記：

```text
BLOCKED_BY_KERNEL_CONFIGURATION
```

不要 fake PASS。

---

# 30. Acceptance Test B — Successful WPA2 Trace

執行：

```bash
make trace-connect
```

必須產生：

```text
trace.dat
trace.txt
hostapd.log
wpa_supplicant.log
summary
```

STA 最終：

```text
CONNECTED
```

---

# 31. Acceptance Test C — Kernel Activity

Successful connection trace 中至少必須觀察到：

```text
cfg80211 activity
and/or
mac80211 activity
```

最好兩者都有。

如果某 subsystem 沒有 tracepoints：

報告：

```text
NOT AVAILABLE
```

---

# 32. Acceptance Test D — Wrong PSK

執行：

```bash
make trace-wrong-psk
```

必須：

```text
connection fails as expected
trace saved
userspace logs saved
summary generated
```

並能清楚區別：

```text
802.11 Association
vs
WPA key establishment
```

---

# 33. Acceptance Test E — AP Restart

執行：

```bash
make trace-ap-restart
```

必須：

```text
initial connected
↓
disconnect
↓
AP restart
↓
reconnect
```

trace 完整保存。

---

# 34. Do Not Modify System

禁止：

```text
upgrade kernel

replace hostapd

replace wpa_supplicant

modify GRUB

reboot

stop entire NetworkManager
```

Iteration 3 必須建立在現有：

```text
6.8.0-124-generic
```

環境。

---

# 35. Process Management

繼續遵守 Iteration 1/2：

不要：

```bash
pkill hostapd
pkill wpa_supplicant
killall hostapd
killall wpa_supplicant
```

只能 kill 本 project PID。

---

# 36. Cleanup

更新 cleanup，確保能處理：

```text
running trace-cmd process
trace temporary files
hostapd
wpa_supplicant
namespaces
hwsim
```

如果 trace 被 Ctrl+C 中止：

仍然要能 cleanup。

---

# 37. Final Architecture Documentation

完成後 README 應包含：

```text
                 APPLICATION
                     |
              wpa_supplicant
                     |
                  nl80211
                     |
                 cfg80211
                     |
                 mac80211
                     |
            mac80211_hwsim
                     |
                virtual air
                     |
            mac80211_hwsim
                     |
                 mac80211
                     |
                 cfg80211
                     |
                  nl80211
                     |
                  hostapd
```

旁邊標：

```text
PCAP
→ packet observation

hostapd/wpa_supplicant
→ userspace state observation

trace-cmd
→ kernel Wi-Fi observation
```

---

# 38. Iteration 3 Final Goal

完成後，我應該可以回答：

```text
1. nl80211、cfg80211、mac80211 分別在哪一層？

2. wpa_supplicant connect 時 kernel wireless stack 有哪些 activity？

3. mac80211 如何與 SoftMAC driver interaction？

4. mac80211_hwsim 為什麼算一個 Wi-Fi driver？

5. Association 成功、wrong PSK failure 時 kernel/userspace/packet 各看到什麼？

6. AP restart 時 station state 如何變化？

7. 如何同時使用 Wireshark、wpa_supplicant log 與 trace-cmd Debug Wi-Fi？
```

---

# 39. Stop Condition

完成上述 Acceptance Tests 後停止。

不要自動開始 Iteration 4。

Iteration 4 才會考慮：

```text
WPA3 SAE
```

之後才是：

```text
Wi-Fi 7 EHT
MLO
```

本次完成後請回報：

1. 新增哪些檔案。
2. 修改哪些既有檔案。
3. Kernel 支援哪些 cfg80211 tracepoints。
4. Kernel 支援哪些 mac80211 tracepoints。
5. Successful connection trace 看到了什麼。
6. Wrong PSK trace 與 success 有何差異。
7. AP restart trace 看到了什麼。
8. 如何執行每個 test。
9. Known limitations。
10. 不要自動開始 Iteration 4。
