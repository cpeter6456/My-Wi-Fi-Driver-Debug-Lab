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

## 本輪功能範圍

本次 baseline 明確不實作：

```text
WPA3
EHT / 802.11be
MLO / Multi-Link
6 GHz
320 MHz
cfg80211/mac80211 kernel tracing
Kernel modification
mac80211_hwsim source modification
```

Iteration 2 只加入 Network Namespace、IP data path 與三個 failure injection。
其餘功能保留給後續 iteration，本輪不會自動開始實作。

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
