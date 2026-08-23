# Wi-Fi Stack 與 Call Flow

本文件描述概念層級，不宣稱每個 kernel/version 都使用固定 function call chain。
實際可觀察 event 必須以 `make trace-list` 和該次 trace 為準。

## 元件分層

```text
wpa_supplicant / hostapd
          |
       nl80211
          |
       cfg80211
          |
       mac80211
          |
   mac80211_hwsim
```

- `nl80211`：userspace 與 kernel 間的 wireless netlink control API。
- `cfg80211`：kernel wireless configuration/regulatory/management framework。
- `mac80211`：為 SoftMAC driver 提供 IEEE 802.11 state、TX/RX 與 driver API framework。
- `mac80211_hwsim`：註冊為 SoftMAC wireless driver，透過 mac80211 driver API 收送
  simulated frames，因此在 Linux stack 中仍是一個 driver；它不模擬真實 RF。

## Scan 概念流程

```text
iw / wpa_supplicant
        |
     nl80211 request
        |
     cfg80211
        |
     mac80211
        |
mac80211_hwsim
        |
 virtual air / Beacon / Probe
```

觀察點：PCAP 顯示 Beacon/Probe；supplicant log 顯示 scan/result selection；kernel
trace 顯示該時間窗中實際存在的 cfg80211/mac80211 activity。除非 running trace
明確顯示，文件不指定某個固定 kernel function。

## Authentication 與 Association

```text
STA Authentication
       ↓
Association Request/Response
       ↓
mac80211/cfg80211 station or interface activity
       ↓
userspace associated state
```

| 層級 | 可以直接觀察的證據 |
|---|---|
| 802.11 / PCAP | Authentication、Association Request/Response、status code |
| Userspace | hostapd station message、wpa_supplicant associated/connected event |
| Kernel | 當前 kernel 提供的 station/interface/state trace events |

Kernel trace 可證明同一時間窗有 wireless state activity，但若 payload 不足，不能單靠
event 名稱宣稱某個 frame 或 function 是 failure 根因。

## WPA2 Key Establishment

Association 後由 hostapd 與 supplicant 完成 EAPOL M1～M4。PCAP 最適合辨識 message
方向與 Key Information bits；userspace log 最適合辨識 MIC/key establishment 結果；
kernel trace 只有在當前 build 暴露 key-related event 時才可提供額外 key evidence。

Wrong PSK 的典型跨層差異是：

```text
PCAP:       Authentication/Association 成功，EAPOL 嘗試但無成功連線
Userspace:  wrong-key/handshake failure，沒有 CTRL-EVENT-CONNECTED
Kernel:     同一 attempt 的 wireless activity；不一定有明確「wrong PSK」event
```

## AP Restart

AP process 停止後，STA userspace 應看到 disconnect；AP 回復後會重新 scan/connect。
mac80211/cfg80211 trace 可能顯示 station/interface/state activity，但 event 名稱與詳細
payload 由 running kernel 決定。應以 timestamp、interface 與 MAC 和 userspace log
做關聯，而不是假定固定 call chain。
