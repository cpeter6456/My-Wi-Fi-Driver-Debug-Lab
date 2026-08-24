請閱讀 `PROJECT_SPEC.md`，了解整個 Linux Virtual Wi-Fi Driver Debug Lab + Wi-Fi 7 EHT/MLO 的最終架構。

但是這一次 **只實作 Phase 0～Phase 3 的最小 Baseline，不要實作 EHT、MLO、WPA3、kernel tracing、driver modification 或其他後續功能。**

## 本次只建立以下檔案

```text
README.md

scripts/
├── 00_doctor.sh
├── 02_load_hwsim.sh
├── 04_prepare_interfaces.sh
├── 10_start_wpa2_ap.sh
├── 11_start_wpa2_sta.sh
├── 12_verify_connection.sh
├── 30_capture_hwsim.sh
└── cleanup.sh

config/
└── wpa2/
    ├── hostapd.conf
    └── wpa_supplicant.conf

Makefile
```

## 本次目標

在目前 Ubuntu VM：

```text
Kernel: 6.8.0-124-generic
hostapd: 2.10
wpa_supplicant: 2.10
iw: 5.16
```

使用：

```text
mac80211_hwsim
        ↓
Virtual AP
        +
Virtual STA
        ↓
hostapd
+
wpa_supplicant
```

成功建立：

```text
Virtual AP
     |
     | 802.11
     |
Virtual STA
```

並完成 WPA2-PSK connection。

---

## Acceptance Test

必須能完成：

```text
1. 確認環境與必要工具
2. 載入 mac80211_hwsim radios=2
3. 自動找出兩個 hwsim Wi-Fi interface
4. 一個作為 AP
5. 一個作為 STA
6. hostapd 成功啟動
7. wpa_supplicant 成功連線 AP
8. iw dev <STA> link 顯示 connected
9. iw dev <AP> station dump 可以看到 STA
10. 可以從 hwsim monitor interface 擷取 pcap
11. pcap 可以用來分析 Authentication / Association / EAPOL 4-way handshake
12. cleanup.sh 可以還原這次 Lab 建立的資源
```

預期 Wi-Fi 流程：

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

## Implementation Rules

Shell script 使用：

```bash
set -euo pipefail
```

不要硬編碼：

```text
wlan0
wlan1
phy0
phy1
```

必須從 `iw dev` / `iw phy` 自動偵測由 `mac80211_hwsim` 建立的 interface。

不要：

```text
升級 kernel
修改 GRUB
reboot
停止整個 NetworkManager
刪除系統 hostapd
覆蓋系統 wpa_supplicant
修改 VMware ens33
```

如果 NetworkManager 管理 hwsim interface，只針對 hwsim Wi-Fi interface 做 unmanaged，不要影響 ens33。

cleanup 只能清理由本專案建立的：

```text
hostapd process
wpa_supplicant process
temporary files
hwsim resources
NetworkManager temporary changes
```

不要無差別：

```bash
pkill -9 hostapd
pkill -9 wpa_supplicant
```

必須記錄自己的 PID。

---

## WPA2 Test Configuration

AP：

```text
SSID = HWSIM_AP
Security = WPA2-PSK
Cipher = CCMP
Password = 12345678
```

STA 使用相同設定。

---

## Debug / Observability

hostapd 必須可以使用 debug mode：

```text
-dd
```

wpa_supplicant 也使用：

```text
-dd
```

log 存到：

```text
logs/
```

packet capture 存到：

```text
captures/
```

如果存在 hwsim monitor interface，例如：

```text
hwsim0
```

使用 tcpdump 擷取完整 802.11 frame。

---

## Makefile

至少支援：

```bash
make doctor
make load
make ap
make sta
make verify
make capture
make clean
```

---

## README

README 必須告訴我實際操作順序，例如：

```bash
make doctor
make load
make ap
make sta
make verify
```

以及如何另外開 terminal 執行 packet capture。

---

## 非常重要

**這一次不要實作：**

```text
WPA3
EHT
802.11be
MLO
6 GHz
320 MHz
Multi-Link
network namespace
cfg80211 trace
mac80211 trace
kernel modification
mac80211_hwsim source modification
```

即使 `PROJECT_SPEC.md` 裡有這些需求，也全部留到後續 iteration。

這一輪唯一目標是：

```text
mac80211_hwsim
        ↓
WPA2 AP + STA
        ↓
Association
        ↓
4-way handshake
        ↓
packet capture
```

完成後請：

1. 列出實際建立/修改的檔案。
2. 說明每個 script 的用途。
3. 提供我應該依序執行的 command。
4. 不要自動開始下一階段 EHT/MLO。
