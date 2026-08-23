# Wi-Fi Trace Analysis

本文件說明如何關聯 PCAP、userspace log 與 kernel trace。三者回答不同問題，不能
互相取代。

## 三層 Debug 模型

```text
PCAP                         802.11/EAPOL packet observation
hostapd / wpa_supplicant     userspace state-machine observation
cfg80211 / mac80211 trace    kernel wireless activity observation
```

## Correlation 方法

使用四個共同索引：

1. 同一個 connection attempt 的 timestamp window。
2. 動態偵測出的 AP/STA interface。
3. AP BSSID 與 STA MAC。
4. 同一個事件順序，例如 Association 後接 EAPOL，再接 CONNECTED。

例如：

```text
PCAP                 Association Response status=0
                          ↓ 相同時間/MAC
wpa_supplicant       associated/connection state
                          ↓ 相同時間/interface
cfg80211/mac80211    station/interface/state-related activity
```

這只能支持「這些 evidence 位於同一連線時間窗」；除非 trace payload 明確指出，不能
寫成「某個 kernel function 直接造成 Association 成功或失敗」。

## Successful Connection

```bash
make trace-connect
```

`logs/traces/success/<timestamp>/` 同時保存 environment、binary trace、文字 report、
hostapd/supplicant logs、STA link、AP station dump 與 summaries。成功條件是 STA link
connected、AP station present，且啟用的 Wi-Fi trace systems 至少產生一個 event。

## Success vs Wrong PSK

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
cfg80211     observed*     observed*
mac80211     observed*     observed*
```

`*` 只在當前 kernel 有該 tracepoints 且 report 實際包含 events 時成立；否則輸出
`NOT AVAILABLE` 或 `NOT OBSERVED`。Wrong PSK 的核心差異主要出現在 PCAP EAPOL
與 userspace security state，kernel trace 不一定直接知道 passphrase 錯誤。

## AP Restart

```bash
make trace-ap-restart
```

以 supplicant 中至少一次 DISCONNECTED 與兩次 CONNECTED 證明 reconnect；PCAP
觀察 deauthentication/disconnection/reassociation frames；kernel report 尋找相同時間窗
的 station/interface activity。

## Report 與 Parser

```bash
sudo ./scripts/47_trace_report.sh logs/traces/success/<timestamp>/trace.dat
python3 tools/parse_wifi_trace.py logs/traces/success/<timestamp>/trace.txt
python3 tools/trace_summary.py \
  --test 'WPA2 Successful Connection' \
  --trace logs/traces/success/<timestamp>/trace.txt \
  --hostapd logs/traces/success/<timestamp>/hostapd.log \
  --supplicant logs/traces/success/<timestamp>/wpa_supplicant.log
```

可選 report filters：

```bash
sudo ./scripts/47_trace_report.sh --cfg80211 trace.dat
sudo ./scripts/47_trace_report.sh --mac80211 --interface wlanX trace.dat
sudo ./scripts/47_trace_report.sh --mac 02:00:00:00:00:00 trace.dat
```

filter 只改文字輸出，不修改 `trace.dat`。Parser 是分類/統計工具，不是完整 Linux
trace parser；無法判定時會顯示 `UNKNOWN`，不猜測未知 failure。
