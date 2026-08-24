請先閱讀目前 repository 的：

```text
PROJECT_SPEC.md
README.md
Makefile
scripts/
config/
```

並檢查 Iteration 1 已完成的實作。

本次是 **Iteration 2**。

## 本次目標

在已完成的 `mac80211_hwsim + WPA2 AP/STA` Baseline 上，新增：

```text
1. Linux Network Namespace 隔離
2. AP / STA 獨立 network stack
3. AP ↔ STA IP data path
4. Wrong PSK failure test
5. AP restart / reconnect test
6. Deauthentication / disconnect test
7. Failure log 與 PCAP 保存
```

本次 **不要實作**：

```text
kernel tracing
cfg80211 tracing
mac80211 tracing

WPA3 / SAE

Wi-Fi 7
802.11be
EHT
MLO
6 GHz
320 MHz

mac80211_hwsim source modification
kernel module modification
```

---

# 1. Prerequisite

Iteration 1 必須已經可以完成：

```text
mac80211_hwsim radios=2
        ↓
Virtual AP
        +
Virtual STA
        ↓
hostapd
+
wpa_supplicant
        ↓
WPA2 association
        ↓
4-way handshake
        ↓
CONNECTED
```

請先檢查現有 scripts，不要重新設計 Iteration 1。

如果現有實作有小問題，可以做必要修正，但不要大幅 rewrite 已經正常工作的程式。

---

# 2. Target Architecture

目前 Iteration 1：

```text
                Ubuntu VM

             root namespace
                    |
       +------------+------------+
       |                         |
     AP wlan                  STA wlan
       |                         |
   hostapd                wpa_supplicant
```

Iteration 2 要變成：

```text
                     Ubuntu VM

              mac80211_hwsim
                 /         \
                /           \
              phyA          phyB
               |             |
        +------+---+     +---+------+
        |  ap_ns   |     |  sta_ns  |
        |          |     |          |
        | wlan_ap  |     | wlan_sta |
        |          |     |          |
        | hostapd  |     | wpa_supp |
        |          |     |          |
        |10.10.0.1 |     |10.10.0.2 |
        +----------+     +----------+
              \             /
               \           /
                \ 802.11  /
                 \       /
                virtual air
```

目的：

讓：

```text
10.10.0.2 → 10.10.0.1
```

真的經過：

```text
STA network stack
↓
STA wlan
↓
mac80211
↓
mac80211_hwsim
↓
AP wlan
↓
AP network stack
```

避免 AP/STA 在同一 namespace 時 Linux local routing shortcut。

---

# 3. Files To Add

新增：

```text
scripts/
├── 20_create_namespaces.sh
├── 21_start_ns_ap.sh
├── 22_start_ns_sta.sh
├── 23_configure_ip.sh
├── 24_test_data_path.sh
│
├── 50_test_wrong_psk.sh
├── 51_test_ap_restart.sh
├── 52_test_deauth.sh
│
└── cleanup_namespaces.sh
```

新增：

```text
config/
└── failures/
    └── wrong_psk_wpa_supplicant.conf
```

建立：

```text
captures/
└── failures/
```

以及：

```text
logs/
└── failures/
```

如有需要，可更新：

```text
README.md
Makefile
scripts/cleanup.sh
```

---

# 4. Network Namespace Creation

實作：

```text
scripts/20_create_namespaces.sh
```

建立：

```text
ap_ns
sta_ns
```

但不要假設 interface 一定叫：

```text
wlan0
wlan1
phy0
phy1
```

必須沿用 Iteration 1 的 hwsim interface discovery 方法。

找出：

```text
AP_PHY
AP_IFACE

STA_PHY
STA_IFACE
```

然後將對應 Wi-Fi PHY 移入 namespace。

概念：

```bash
iw phy <AP_PHY> set netns name ap_ns
iw phy <STA_PHY> set netns name sta_ns
```

完成後必須能：

```bash
ip netns exec ap_ns iw dev

ip netns exec sta_ns iw dev
```

分別看到自己的 Wi-Fi interface。

---

# 5. Namespace AP

實作：

```text
scripts/21_start_ns_ap.sh
```

在：

```text
ap_ns
```

啟動 hostapd。

概念：

```bash
ip netns exec ap_ns \
    hostapd ...
```

必須使用 Iteration 1 已存在的：

```text
config/wpa2/hostapd.conf
```

但 interface name 必須可以動態 substitution。

不要因為 interface name 改變而 hard-code `wlan0`。

可以：

```text
生成 temporary runtime config
```

例如：

```text
runtime/hostapd-ap_ns.conf
```

不要直接破壞原本 template。

PID 必須保存。

例如：

```text
run/hostapd-ap_ns.pid
```

log：

```text
logs/hostapd/ap_ns.log
```

---

# 6. Namespace STA

實作：

```text
scripts/22_start_ns_sta.sh
```

在：

```text
sta_ns
```

執行：

```text
wpa_supplicant
```

概念：

```bash
ip netns exec sta_ns \
    wpa_supplicant \
        -Dnl80211 \
        -i <STA_IFACE> \
        -c <runtime config> \
        -dd
```

PID：

```text
run/wpa_supplicant-sta_ns.pid
```

log：

```text
logs/supplicant/sta_ns.log
```

必須可以偵測：

```text
CTRL-EVENT-CONNECTED
```

---

# 7. Static IP Data Path

本 iteration 不需要 DHCP server。

直接先使用 static IP，降低變數。

實作：

```text
scripts/23_configure_ip.sh
```

AP：

```text
10.10.0.1/24
```

STA：

```text
10.10.0.2/24
```

概念：

```bash
ip netns exec ap_ns \
    ip addr add 10.10.0.1/24 dev <AP_IFACE>

ip netns exec sta_ns \
    ip addr add 10.10.0.2/24 dev <STA_IFACE>
```

確保 interfaces UP。

---

# 8. Data Path Test

實作：

```text
scripts/24_test_data_path.sh
```

至少測：

```bash
ip netns exec sta_ns ping -c 5 10.10.0.1
```

也測反向：

```bash
ip netns exec ap_ns ping -c 5 10.10.0.2
```

輸出：

```text
AP → STA: PASS/FAIL
STA → AP: PASS/FAIL
```

如果失敗，額外 dump：

```text
ip addr
ip route
iw dev
iw dev <STA> link
iw dev <AP> station dump
```

到 log。

---

# 9. Packet Capture

沿用 Iteration 1 的：

```text
hwsim monitor interface
```

例如：

```text
hwsim0
```

可以 capture：

```text
captures/namespace-data-path.pcap
```

測試：

```text
STA ping AP
```

PCAP 應該可以看到：

```text
802.11 Data Frames
ARP
ICMP
```

如果 Wireshark decode 方式有差異，README 說明即可。

---

# 10. Failure Test A — Wrong PSK

實作：

```text
scripts/50_test_wrong_psk.sh
```

AP 使用：

```text
SSID = HWSIM_AP
PSK = 12345678
```

STA 故意：

```text
PSK = 87654321
```

測試預期：

```text
802.11 Authentication:
PASS

Association:
PASS

WPA 4-Way Handshake:
FAIL
```

請保存：

```text
captures/failures/wrong_psk.pcap

logs/failures/wrong_psk_hostapd.log

logs/failures/wrong_psk_supplicant.log
```

如果實際 frame sequence 因版本行為與預期稍有差異，不要 fake M1/M2/M3/M4。

必須根據真實 log / pcap 報告：

```text
where the failure was observed
```

---

# 11. Wrong PSK Report

script 最後輸出簡短結果，例如：

```text
=== Wrong PSK Test ===

802.11 Authentication:
PASS

Association:
PASS

WPA key establishment:
FAIL as expected

Result:
PASS
```

注意：

整體：

```text
PASS
```

代表：

```text
failure injection behaved as expected
```

不是代表 STA connection 成功。

---

# 12. Failure Test B — AP Restart

實作：

```text
scripts/51_test_ap_restart.sh
```

流程：

```text
STA CONNECTED
      ↓
stop project AP process
      ↓
STA detects disconnect
      ↓
restart AP
      ↓
STA automatically reconnects
```

觀察：

```text
wpa_supplicant disconnect event
reconnect event

hostapd station reconnect

iw link
```

保存：

```text
logs/failures/ap_restart_supplicant.log
logs/failures/ap_restart_hostapd.log

captures/failures/ap_restart.pcap
```

設定合理 timeout。

不要無限等待。

例如：

```text
CONNECT_TIMEOUT=20
RECONNECT_TIMEOUT=30
```

timeout 必須可透過 environment variable override。

---

# 13. Failure Test C — Deauthentication

實作：

```text
scripts/52_test_deauth.sh
```

流程：

```text
STA connected
     ↓
identify STA MAC
     ↓
AP sends / triggers deauthentication
     ↓
observe STA disconnect
     ↓
observe reconnect if configured
```

優先使用：

```text
hostapd_cli
```

如果目前環境/config 支援。

不要直接假設 command syntax。

先檢查：

```text
hostapd_cli help
```

並使用當前版本支援的 command。

保存：

```text
STA MAC
reason/event
hostapd log
supplicant log
pcap
```

---

# 14. Failure Test Results

建立統一輸出格式：

```text
=================================
Wi-Fi Failure Injection Test
=================================

Test:
Wrong PSK

Scan:
PASS

Authentication:
PASS

Association:
PASS

Security handshake:
FAIL (expected)

Overall:
PASS
=================================
```

AP restart：

```text
Initial connection:
PASS

Disconnect detection:
PASS

AP restart:
PASS

STA reconnect:
PASS

Overall:
PASS
```

Deauth：

```text
Initial connection:
PASS

Deauthentication:
PASS

Disconnect event:
PASS

Reconnect:
PASS / NOT REQUESTED

Overall:
PASS
```

---

# 15. Cleanup

Iteration 2 的 cleanup 非常重要。

更新：

```text
scripts/cleanup.sh
```

或搭配：

```text
scripts/cleanup_namespaces.sh
```

必須清除：

```text
project-created hostapd
project-created wpa_supplicant

ap_ns
sta_ns

temporary configs
temporary pid files
```

如果 Wi-Fi PHY 已經搬入 namespace：

必須確保 cleanup 可以安全 teardown namespace。

不要讓下次：

```bash
make load
```

因為 stale namespace 或 stale process 失敗。

---

# 16. Do Not Kill Unrelated Processes

禁止：

```bash
killall hostapd

pkill hostapd

killall wpa_supplicant

pkill wpa_supplicant
```

除非確認 PID 是本專案建立的。

應使用：

```text
run/*.pid
```

管理自己的 process。

---

# 17. NetworkManager

不要：

```bash
systemctl stop NetworkManager
```

因為 Ubuntu VM 的：

```text
ens33
```

可能依賴 NetworkManager。

如果需要：

只針對 project hwsim interface：

```text
managed no
```

並在 cleanup 還原。

---

# 18. Makefile Update

新增：

```bash
make namespace

make ns-ap

make ns-sta

make ns-ip

make ns-test

make test-wrong-psk

make test-ap-restart

make test-deauth

make failure-tests
```

建議：

```bash
make namespace
```

只建立 namespace。

不要隱含啟動全部服務，除非 README 清楚說明。

可以另外提供：

```bash
make ns-lab
```

執行：

```text
load
↓
namespace
↓
AP
↓
STA
↓
IP
↓
verify
```

但必須可觀察 log。

---

# 19. Acceptance Test

Iteration 2 完成必須可以做到：

## Test 1

```text
AP radio → ap_ns
STA radio → sta_ns
```

PASS。

## Test 2

```text
WPA2 association
4-way handshake
```

PASS。

## Test 3

```text
STA 10.10.0.2
→ ping →
AP 10.10.0.1
```

PASS。

## Test 4

```text
AP
→ ping →
STA
```

PASS。

## Test 5

Wrong PSK：

```text
Association successful
WPA key establishment fails
```

或依實際 capture/log 精確指出 failure。

PASS。

## Test 6

AP restart：

```text
STA detects disconnect
STA reconnects after AP returns
```

PASS。

## Test 7

Deauth：

```text
STA receives/detects deauthentication
```

PASS。

## Test 8

```text
make clean
```

後沒有：

```text
ap_ns
sta_ns
stale project hostapd
stale project wpa_supplicant
```

PASS。

---

# 20. README Update

新增：

```text
## Iteration 2 - Network Namespace Lab
```

說明：

```text
為什麼需要 namespace？

為什麼不能只給同一個 host 上兩個 wlan IP？

AP / STA namespace architecture

如何測試 data path
```

新增：

```text
## Failure Injection
```

介紹：

```text
Wrong PSK
AP restart
Deauthentication
```

以及：

```text
預期在哪一個 Wi-Fi connection stage failure
```

---

# 21. Documentation Architecture

README 加入：

```text
                     Ubuntu VM

        +-----------------------------+
        |     mac80211_hwsim          |
        +---------------+-------------+
                        |
               virtual 802.11
                /             \
               /               \
        +----------+       +----------+
        |  ap_ns   |       |  sta_ns  |
        |          |       |          |
        | hostapd  |       | wpa_supp |
        | wlan AP  |       | wlan STA |
        |10.10.0.1 |       |10.10.0.2 |
        +----------+       +----------+
```

---

# 22. Important Technical Explanation

在 README 中解釋：

Iteration 1 主要驗證：

```text
Wi-Fi control / security connection
```

Iteration 2 加入 namespace 是為了驗證：

```text
real independent Linux network stacks
+
Wi-Fi data path
```

Flow：

```text
STA application
      ↓
STA IP stack
      ↓
STA net_device
      ↓
mac80211
      ↓
mac80211_hwsim
      ↓
AP mac80211
      ↓
AP net_device
      ↓
AP IP stack
      ↓
AP application
```

---

# 23. Stop Condition

完成上述 Acceptance Tests 後停止。

**不要開始 Iteration 3。**

特別不要自動進行：

```text
trace-cmd
ftrace
cfg80211 trace
mac80211 trace

WPA3

EHT
MLO

kernel source modification
```

完成後請回報：

1. 新增哪些檔案。
2. 修改哪些 Iteration 1 檔案。
3. Network namespace 架構如何實作。
4. Wrong PSK test 如何判定 PASS。
5. AP restart 如何確認 reconnect。
6. Deauth 如何觸發。
7. 我應該依序執行哪些 commands。
8. 目前還有哪些 known limitations。
9. 不要自動開始 Iteration 3。
