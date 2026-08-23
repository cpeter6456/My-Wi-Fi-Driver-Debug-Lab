# Linux 虛擬 Wi-Fi Driver Debug Lab — WPA2 Baseline

本專案在 Ubuntu VM 中使用 `mac80211_hwsim`、`hostapd` 與
`wpa_supplicant`，建立不依賴實體 Wi-Fi 網卡的 Virtual AP + Virtual STA
測試環境。

本次只實作 Phase 0～Phase 3：

- 環境與必要工具檢查
- 建立兩個虛擬 Wi-Fi radio
- 建立 WPA2-PSK AP 與 STA
- 驗證 Authentication、Association 與 WPA2 4-way handshake
- 從 hwsim monitor interface 擷取完整 802.11 封包
- 清理並還原本專案建立的 runtime 資源

## 架構

```text
hostapd（AP）                 wpa_supplicant（STA）
      \                          /
       +--------- nl80211 ------+
                     |
                  cfg80211
                     |
                  mac80211
                     |
             mac80211_hwsim
               /           \
        Virtual AP  <~~>  Virtual STA
```

資料與控制流程如下：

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
Virtual 802.11 frame exchange
```

所有 scripts 都會從 `iw dev` 與 sysfs driver 資訊動態辨識由
`mac80211_hwsim` 建立的 PHY 和 interface，不會假設介面名稱一定是
`wlan0`、`wlan1`、`phy0` 或 `phy1`。

專案執行時使用下列目錄：

```text
.lab-state/   動態介面資訊、專案 PID 與 cleanup 狀態
logs/         hostapd 與 wpa_supplicant debug log
captures/     tcpdump 產生的 pcap
```

這些目錄會在需要時自動建立。

## 目標環境

預期執行環境：

```text
OS:                 Ubuntu 22.04 VM
Kernel:             6.8.0-124-generic
hostapd:            2.10
wpa_supplicant:     2.10
iw:                 5.16
```

請先在實際 VM 執行 `make doctor`，確認目前環境符合需求。

載入 kernel module、調整 Wi-Fi interface、啟動 hostapd、啟動
wpa_supplicant 與 packet capture 都需要 root 權限。Makefile 會透過
`sudo` 執行這些操作。

## WPA2 測試設定

```text
SSID:       HWSIM_AP
Security:   WPA2-PSK
Cipher:     CCMP
Password:   12345678
Channel:    1（2.4 GHz）
```

設定檔位於：

```text
config/wpa2/hostapd.conf
config/wpa2/wpa_supplicant.conf
```

## 快速開始

依序執行：

```bash
make doctor
make load
make ap
make sta
make verify
```

各 command 的功能：

```text
make doctor   檢查 kernel、必要工具、module 與 kernel config
make load     載入 mac80211_hwsim radios=2 並準備 AP/STA interface
make ap       使用 debug mode 啟動 WPA2 hostapd
make sta      使用 debug mode 啟動 wpa_supplicant
make verify   驗證 STA association、SSID、AP station table 與連線事件
make capture  從 hwsim monitor interface 擷取完整 802.11 frame
make clean    清理由本專案建立的 process、暫存狀態與 hwsim 資源
```

成功連線時，預期看到的 Wi-Fi 流程為：

```text
Beacon / Probe
      ↓
Authentication
      ↓
Association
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

`make verify` 會確認：

1. `iw dev <STA> link` 顯示 `Connected`。
2. STA 連線的 SSID 是 `HWSIM_AP`。
3. `iw dev <AP> station dump` 中可以看到 STA MAC address。
4. `logs/wpa_supplicant.log` 包含 `CTRL-EVENT-CONNECTED`。

## 擷取 Authentication、Association 與 EAPOL

若要取得完整 connection handshake，必須在啟動 STA 前開始 capture。

Terminal 1：

```bash
make doctor
make load
make ap
```

另開 Terminal 2：

```bash
make capture
```

看到 tcpdump 開始擷取後，回到 Terminal 1：

```bash
make sta
make verify
```

完成後在 Terminal 2 按 Ctrl-C。預設輸出檔案為：

```text
captures/wpa2.pcap
```

如果該檔案已存在，capture script 不會直接覆蓋，以避免破壞既有測試結果。
可以先移動舊檔，或指定另一個輸出路徑：

```bash
sudo ./scripts/30_capture_hwsim.sh captures/wpa2-run2.pcap
```

capture script 會動態尋找名稱類似 `hwsim0` 的 hwsim monitor interface，
如果該介面原本是 DOWN，script 會在 capture 期間暫時將它設為 UP，結束時再
恢復原狀。接著使用以下 tcpdump 設定：

```text
-s 0    擷取完整 frame，不截斷封包
-U      packet-buffered output，讓 pcap 持續寫入磁碟
```

## Wireshark 分析

查看 802.11 Management Frame：

```text
wlan.fc.type == 0
```

查看 EAPOL 4-way handshake：

```text
eapol
```

分析時可以依序尋找：

```text
Authentication Request
Authentication Response
Association Request
Association Response
EAPOL Message 1 of 4
EAPOL Message 2 of 4
EAPOL Message 3 of 4
EAPOL Message 4 of 4
```

## Debug Log

hostapd 與 wpa_supplicant 都以 `-dd` debug mode 執行。

輸出位置：

```text
logs/hostapd.log
logs/wpa_supplicant.log
```

即時觀察 log：

```bash
tail -f logs/hostapd.log
```

或：

```bash
tail -f logs/wpa_supplicant.log
```

## NetworkManager 安全處理

本專案不會停止整個 NetworkManager，也不會修改 VMware 的有線網路介面，
例如 `ens33`。

如果 NetworkManager 正在管理選中的 hwsim Wi-Fi interface，
`04_prepare_interfaces.sh` 只會將該 AP/STA interface 暫時設為 unmanaged，
並將原始狀態記錄在 `.lab-state/`。執行 `make clean` 時會恢復由本專案造成的
NetworkManager 變更。

## Cleanup

完成測試後執行：

```bash
make clean
```

cleanup 只處理由本專案建立或記錄的資源：

- 根據專案 PID file 停止自己的 hostapd process。
- 根據專案 PID file 停止自己的 wpa_supplicant process。
- 停止由 capture script 記錄的 tcpdump process。
- 清除 `.lab-state/` 中的 PID、control socket 與暫存資訊。
- 恢復本專案改為 unmanaged 的 hwsim interface。
- 只有在 module 是本專案載入時，才卸載 `mac80211_hwsim`。
- 停止 namespace 內由專案 PID file 記錄的 daemon。
- 刪除具有 ownership marker 的 `ap_ns` 與 `sta_ns`，讓 PHY 回到 root namespace。
- 清除 Iteration 2 產生的 runtime config、control socket 與 PID file。

cleanup 不會執行無差別的：

```text
pkill hostapd
pkill wpa_supplicant
```

如果 `mac80211_hwsim` 在執行 `make load` 前已經存在，專案不會把它視為
自己建立的 module，也不會在 cleanup 時任意卸載。

## 疑難排解

### doctor 顯示必要工具或 module 失敗

執行：

```bash
make doctor
```

確認 `hostapd`、`wpa_supplicant`、`iw`、`ip`、`tcpdump`、`modinfo` 與
`modprobe` 都可以使用。

`trace-cmd` 屬於後續 kernel tracing 階段，本輪 Phase 0～3 不需要；doctor
會顯示警告，但不會因此讓 baseline 檢查失敗。

### 找不到兩個 hwsim interface

查看目前狀態：

```bash
iw dev
iw phy
lsmod | grep -E 'hwsim|mac80211|cfg80211'
```

如果 module 在執行 Lab 前已被其他 workload 載入，而且 topology 不符合需求，
請先確認沒有其他使用者或測試依賴它，再自行處理既有 module。本專案不會擅自
接管或卸載先前存在的 hwsim module。

### hostapd 無法啟動

查看：

```bash
less logs/hostapd.log
```

確認 AP interface 沒有被其他 hostapd 或 NetworkManager connection 使用。

### STA 無法連線

查看：

```bash
less logs/wpa_supplicant.log
```

並確認 AP process 仍在執行：

```bash
sudo cat .lab-state/hostapd.pid
```

### pcap 中沒有 4-way handshake

如果 STA 在 capture 開始前就已連線，pcap 不會包含先前發生的 Association 與
EAPOL handshake。執行 `make clean` 後重新建立 Lab，並確保先開始
`make capture`，再執行 `make sta`。

### 前一次執行被中斷

先執行：

```bash
make clean
```

再從以下步驟重新開始：

```bash
make load
make ap
make sta
make verify
```

## Iteration 2 - Network Namespace Lab

### 為什麼需要 namespace？

Iteration 1 主要驗證 Wi-Fi control/security connection，也就是掃描、Authentication、
Association 與 WPA2 4-way handshake。若 AP 與 STA 都留在 root namespace，並直接
把兩個 IP 配在同一台主機，Linux 可能把流量視為 local route，不一定經過真正的
Wi-Fi TX/RX path。

Iteration 2 把兩個 hwsim PHY 分別移入 `ap_ns` 與 `sta_ns`。兩端因此具有獨立的
interface、address、route 與 protocol stack：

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

STA 到 AP 的封包路徑為：

```text
STA application
      ↓
STA IP stack（sta_ns）
      ↓
STA net_device
      ↓
mac80211
      ↓
mac80211_hwsim virtual air
      ↓
AP mac80211
      ↓
AP net_device
      ↓
AP IP stack（ap_ns）
      ↓
AP application
```

### 建立與測試 namespace lab

若 Iteration 1 daemon 仍在執行，先清理；搬 PHY 時不能讓 root namespace 的
hostapd/wpa_supplicant 繼續占用介面：

```bash
make clean
make doctor
make load
make namespace
make ns-ap
make ns-sta
make ns-ip
make ns-test
```

也可以使用依序執行相同步驟的 convenience target：

```bash
make clean
make doctor
make ns-lab
```

`make namespace` 只建立 namespace 與搬移 PHY，不會隱含啟動服務。可用下列指令
確認每個 namespace 只看到自己的 Wi-Fi interface：

```bash
sudo ip netns exec ap_ns iw dev
sudo ip netns exec sta_ns iw dev
```

`make ns-test` 會等待 WPA2 association，然後執行：

```text
sta_ns: 10.10.0.2 → ping → 10.10.0.1（ap_ns）
ap_ns:  10.10.0.1 → ping → 10.10.0.2（sta_ns）
```

任一方向失敗時，address、route、iw link 與 station dump 會保存到：

```text
logs/namespace_data_path.log
```

### 擷取 namespace data path

先在另一個 terminal 啟動指定輸出檔的 capture：

```bash
sudo ./scripts/30_capture_hwsim.sh captures/namespace-data-path.pcap
```

再執行：

```bash
make ns-test
```

完成後按 Ctrl-C。Wireshark 可嘗試使用：

```text
wlan.fc.type == 2
arp
icmp
```

hwsim monitor 使用 Radiotap/802.11 encapsulation；ARP/ICMP 是否由 Wireshark 直接
顯示，會受 protected frame 解密設定影響。未提供金鑰解密時，仍可觀察 encrypted
802.11 Data frame 與其方向。

## Failure Injection

三個 failure tests 都需要先建立 namespace，但不要求事先啟動 AP/STA；每個 script
會建立自己的 daemon、debug log 與 pcap，測試後再精準停止自己的 PID：

```bash
make clean
make load
make namespace
make test-wrong-psk
make test-ap-restart
make test-deauth
```

或一次依序執行：

```bash
make clean
make load
make namespace
make failure-tests
```

### Wrong PSK

```bash
make test-wrong-psk
```

AP 使用 `12345678`，STA 故意使用 `87654321`。script 以真實 pcap 驗證成功的
Authentication Response、成功的 Association Response 與至少一個 EAPOL frame，
同時要求 supplicant log 沒有 `CTRL-EVENT-CONNECTED`。

因此整體 `PASS` 的意義是：

```text
Authentication:       PASS
Association:          PASS
Security handshake:   FAIL（expected）
Overall:              PASS（failure injection 符合預期）
```

Artifacts：

```text
captures/failures/wrong_psk.pcap
logs/failures/wrong_psk_hostapd.log
logs/failures/wrong_psk_supplicant.log
```

### AP restart / reconnect

```bash
make test-ap-restart
```

script 先建立正常連線，再只停止 PID file 指向的 project AP。它要求 `iw link` 觀察
到 disconnect，重啟 AP 後在有限 timeout 內恢復 connected；supplicant log 還必須
至少包含一次 `CTRL-EVENT-DISCONNECTED` 與兩次 `CTRL-EVENT-CONNECTED`。

Timeout 可覆寫：

```bash
sudo CONNECT_TIMEOUT=20 RECONNECT_TIMEOUT=30 ./scripts/51_test_ap_restart.sh
```

Artifacts：

```text
captures/failures/ap_restart.pcap
logs/failures/ap_restart_hostapd.log
logs/failures/ap_restart_supplicant.log
```

### Deauthentication

```bash
make test-deauth
```

script 先檢查目前 `hostapd_cli -h` 是否宣告支援 `deauthenticate <addr>`，取得真實
STA MAC 後才執行 command，不假設未文件化的 reason syntax。PASS 必須同時滿足：

```text
Initial connection:    PASS
Deauthentication pcap: PASS
Disconnect event:      PASS
Automatic reconnect:   PASS
```

實際 STA MAC、hostapd_cli 結果、PCAP 中的 deauthentication frame 數量與 reason
code 都會寫入 log。

Artifacts：

```text
captures/failures/deauth.pcap
logs/failures/deauth_hostapd.log
logs/failures/deauth_supplicant.log
```

### Failure test timeout

Wrong PSK 的預設等待時間為 20 秒，可使用：

```bash
sudo TEST_TIMEOUT=30 ./scripts/50_test_wrong_psk.sh
```

AP restart 與 deauth 的 timeout 使用 `CONNECT_TIMEOUT` 和 `RECONNECT_TIMEOUT`。
所有測試都有上限，不會無限等待。

## Iteration 3 — Kernel Wi-Fi Tracing

Iteration 3 在既有 WPA2 namespace Lab 上增加第三層觀察能力：

```text
Layer 1：PCAP
          觀察 802.11、EAPOL 與 Data frames

Layer 2：hostapd / wpa_supplicant logs
          觀察 userspace Wi-Fi state machine

Layer 3：cfg80211 / mac80211 trace
          觀察 kernel wireless activity 與 SoftMAC driver API interaction
```

三層 evidence 的關係：

```text
              PCAP
                |
        802.11 packet state

hostapd / wpa_supplicant
                |
        userspace state

cfg80211 / mac80211
                |
          kernel state
```

完整 stack 與觀察位置：

```text
                 APPLICATION
                     |
              wpa_supplicant
                     |
                  nl80211
                     |
                 cfg80211       ← trace-cmd
                     |
                 mac80211       ← trace-cmd
                     |
            mac80211_hwsim
                     |
                virtual air     ← hwsim PCAP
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

### 目前 VM 的 capability 狀態

Repository 稽核時確認 kernel config 已啟用：

```text
CONFIG_TRACING=y
CONFIG_EVENT_TRACING=y
CONFIG_FTRACE=y
```

但當時 VM 尚未安裝 `trace-cmd`，而 `/sys/kernel/tracing` 與 debugfs 顯示為唯讀。
因此在環境修正前，`make trace-doctor` 應如實輸出：

```text
BLOCKED_BY_KERNEL_CONFIGURATION
```

scripts 不會自動安裝套件、remount tracefs、升級 kernel 或 reboot。環境狀態改變後，
必須重新執行 doctor/list，以當次輸出為準。

目前 wpa_supplicant 2.10 的 help 有列出 `-T` Linux tracing option；trace doctor 會
動態報告此 capability，但 Iteration 3 的核心 recorder 仍是 cfg80211/mac80211。

### Trace capability 與 event inventory

```bash
make trace-doctor
make trace-list
```

`trace-list` 將真實 event inventory 保存到：

```text
logs/traces/available_tracepoints.txt
```

scripts 只啟用 `trace-cmd list -e` 真正列出的 `cfg80211`、`mac80211`、
`mac80211_msg` systems。沒有的 subsystem 顯示 `NOT AVAILABLE`，不建立假 event。

### Manual duration trace

在另一個 terminal 觸發 Wi-Fi 操作，同時執行：

```bash
make trace-cfg80211
make trace-mac80211
```

預設各記錄 20 秒；可覆寫：

```bash
make TRACE_DURATION=30 trace-cfg80211
make TRACE_DURATION=30 trace-mac80211
```

輸出：

```text
logs/traces/cfg80211.dat
logs/traces/cfg80211.txt
logs/traces/mac80211.dat
logs/traces/mac80211.txt
```

mac80211 trace 的目的不是擷取 packet。Packet 使用 tcpdump/hwsim monitor；
trace-cmd 用於 kernel state、station/interface activity 與 driver API interaction。

### Successful WPA2 connection trace

先建立沒有 daemon 的 namespace topology：

```bash
make clean
make doctor
make load
make namespace
make trace-doctor
make trace-list
make trace-connect
```

也可使用：

```bash
make trace-lab
```

每次 run 建立：

```text
logs/traces/success/<timestamp>/
├── environment.txt
├── trace-cmd.log
├── trace.dat
├── trace.txt
├── hostapd.log
├── wpa_supplicant.log
├── sta_link.txt
├── ap_station.txt
├── kernel-summary.txt
└── summary.txt
```

PASS 要求 STA connected、AP station table 含 STA，且 trace report 至少有一筆實際
Wi-Fi event。Parser 不會從 kernel trace 強行推導所有 802.11 protocol stages。

### Wrong PSK kernel trace

```bash
make trace-wrong-psk
```

此 target 在 combined kernel trace 期間沿用 Iteration 2 Wrong PSK test，保存 trace、
hostapd/supplicant logs、failure-test output，以及可用的 PCAP：

```text
logs/traces/wrong_psk/<timestamp>/
```

預期差異是 Authentication/Association 成功，但 WPA key establishment 失敗、沒有
CONNECTED。Kernel trace 可顯示同一時間窗的 wireless activity，但若沒有明確
key tracepoint，不會宣稱某個 kernel function 是密碼錯誤根因。

### AP restart kernel trace

```bash
make trace-ap-restart
```

Recorder 包住 initial connection、project AP stop、STA disconnect、AP restart 與
STA reconnect，輸出到：

```text
logs/traces/ap_restart/<timestamp>/
```

Reconnect 仍以 supplicant disconnect/connected events 與 `iw link` 判定；kernel
trace 提供相同時間窗的 station/interface activity。

### Report 與 parser

從 binary trace 重新產生 report：

```bash
sudo ./scripts/47_trace_report.sh \
  logs/traces/success/<timestamp>/trace.dat
```

可選 filters：

```bash
sudo ./scripts/47_trace_report.sh --cfg80211 trace.dat
sudo ./scripts/47_trace_report.sh --mac80211 --interface wlanX trace.dat
sudo ./scripts/47_trace_report.sh --mac 02:00:00:00:00:00 trace.dat
```

統計 trace events：

```bash
python3 tools/parse_wifi_trace.py \
  logs/traces/success/<timestamp>/trace.txt
```

整合各層 evidence：

```bash
python3 tools/trace_summary.py \
  --test 'WPA2 Successful Connection' \
  --trace logs/traces/success/<timestamp>/trace.txt \
  --hostapd logs/traces/success/<timestamp>/hostapd.log \
  --supplicant logs/traces/success/<timestamp>/wpa_supplicant.log
```

更多原理與 correlation 方法：

- `docs/kernel-tracing.md`
- `docs/wifi-call-flow.md`
- `docs/trace-analysis.md`

## Iteration 4 — SoftMAC Driver Internals

Iteration 4 往下研究 mac80211 與 SoftMAC driver 的邊界：

```text
cfg80211 = wireless configuration framework
mac80211 = SoftMAC IEEE 802.11 framework
mac80211_hwsim = virtual SoftMAC driver
```

`struct ieee80211_ops` 是 mac80211 呼叫 driver 的 callback interface；常見概念包括
TX、start/stop、interface lifecycle 與 configuration。它不是 userspace API，也不是
cfg80211 的替代品。

```text
Wireshark / PCAP        packet level
        ↓
cfg80211/mac80211 trace framework level
        ↓
struct ieee80211_ops
        ↓
mac80211_hwsim          driver level
        ↓
hwsim-lab log           instrumentation evidence
```

### 本機 source/build 狀態

本機有 matching headers/build tree：

```text
/lib/modules/6.8.0-124-generic/build
```

已指定實際 source baseline：

```text
/home/cpeter/kernel-src/linux-hwe-6.8-6.8.0
```

scripts 與文件直接以其中的 `mac80211_hwsim.c` 研究 callbacks、TX/RX 和 lifecycle；三份
patch 也已對該 source 的乾淨暫存副本完成 sequential apply 驗證。experimental module 的
build 仍必須通過本機 `UTS_RELEASE` 與 `vermagic` gate，否則會明確報：

```text
OUT_OF_TREE_BUILD_NOT_SUPPORTED
```

這不是 kernel 不支援 hwsim；是不能安全地從 headers-only 建立並載入修改過的 module。
Scripts 不會自動下載 kernel source、覆蓋 `/lib/modules`、force unload 或 force load。

若你允許安裝建置相依套件，可在互動式終端輸入（需要你的 sudo 密碼）：

```bash
sudo apt-get update
sudo apt-get install -y libelf-dev linux-source-6.8.0
```

安裝的 source archive 仍須解壓為版本相符的本地 source tree，並經 `make driver-source`
與 `make driver-build` 的 `UTS_RELEASE` gate 驗證；不相符時 build 會安全停止。

先執行：

```bash
make driver-doctor
make HWSIM_SOURCE_ROOT=/home/cpeter/kernel-src/linux-hwe-6.8-6.8.0 driver-source
make driver-lab
```

Source/callback/flow 文件：

```text
driver/notes/mac80211_hwsim_source.md
driver/notes/ieee80211_ops.md
driver/notes/tx-path.md
driver/notes/rx-path.md
driver/notes/frame-control.md
docs/driver-correlation.md
docs/interview-driver-notes.md
```

Frame Control decoder：

```bash
python3 tools/frame_control_decode.py 0x0080
```

輸出為 Management / Beacon。EAPOL M1～M4 則是 802.11 Data frame payload，不能當作
Management subtype。

### 實驗 module 的明確操作

只有在使用者自行放入 matching local full source copy、確認 patch context、成功 build 後，
才可進一步執行：

```bash
make I_UNDERSTAND_EXPERIMENTAL_MODULE=1 driver-load
make namespace
make driver-test
make driver-frame-test
make driver-restore
```

`driver-load` 會比較 vermagic、拒絕 active project Wi-Fi state、拒絕 module in use，且
絕不使用 force unload/load。`driver-restore` 會 cleanup project resources 後載回 stock
`mac80211_hwsim radios=2`。

### 重要限制

這項工作代表 Linux virtual SoftMAC driver development experience，不代表 production
MediaTek、Qualcomm、Realtek driver、vendor firmware、DMA/IRQ 或真實 RF PHY 開發。
mac80211_hwsim 不能證明天線、SNR、interference、firmware scheduling 或硬體 throughput。

## 本輪功能範圍

Iteration 4 仍明確不實作：

```text
WPA3 SAE
EHT / 802.11be
MLO / Multi-Link
6 GHz
320 MHz
vendor driver / firmware / DMA / IRQ modification
```

Iteration 4 僅加入 hwsim source study、受 gate 保護的 local experimental-module workflow、
driver instrumentation design 與 correlation 文件。其餘功能保留給後續 iteration，本輪不會
自動開始實作。

### Iteration 2 已知限制

- 使用 static IPv4，不包含 DHCP server/client。
- 只驗證 ICMP data path，沒有 throughput 或效能測試。
- WPA2 protected data 在 Wireshark 中需要正確的 WPA key/decryption 設定才能直接
  解碼內層 ARP/ICMP。
- Failure test 依賴本機的 `tshark` 解碼真實 pcap。
- `hostapd_cli deauthenticate` 使用 hostapd 2.10 help 公開的 command；不強制指定
  未文件化 reason 參數，而是從 capture 記錄實際 reason code。
- Network namespace 名稱固定為 `ap_ns` 與 `sta_ns`。若同名 namespace 已存在但
  沒有專案 ownership marker，script 會拒絕接管。

### Iteration 3 已知限制

- tracepoints 取決於 running kernel build；不存在時只會顯示 `NOT AVAILABLE`。
- Parser 是 report 分類器，不是完整 Linux trace parser，也不推導固定 call chain。
- Wrong PSK 通常由 PCAP/userspace log 最清楚；kernel 不一定有「wrong password」event。
- 發行版 wpa_supplicant 是否啟用 Linux tracing integration 無法由版本號保證；本輪
  不 rebuild userspace binary。
- `trace-cmd` 缺少或 tracefs 唯讀時，Iteration 3 是 blocked，但 Iteration 1/2 仍可用。

## mac80211_hwsim 的限制

`mac80211_hwsim` 適合研究：

- 802.11 management frame 流程
- Authentication 與 Association
- WPA handshake
- nl80211、cfg80211 與 mac80211 控制流程
- Linux SoftMAC driver 行為

它不能用來證明：

- 真實 RF performance
- 真實 SNR 或 RSSI 行為
- 天線效能
- 真實 RF interference
- 真實 4096-QAM performance
- 真實 320 MHz throughput
- Vendor firmware performance
- 實體 chipset DMA/IRQ 行為
