# Driver Correlation

Iteration 4 使用三層 evidence：

```text
PCAP                 packet level: Authentication/Association/EAPOL/Data
mac80211 trace       framework level: cfg80211/mac80211 activity
hwsim-lab log        driver level: confirmed instrumentation TX/RX/lifecycle
```

以同一 timestamp、interface、AP BSSID 與 STA MAC 對照。例如 Wireshark 看到
Authentication frame 時，找同一時間窗的 mac80211 trace，再找
`hwsim-lab: TX type=management subtype=authentication`。三者相近時間可支持
correlation；除非 log payload 明確證明，不能斷言單一 driver callback 是 frame 的原因。

如果 instrumentation 沒看到某 subtype，結論是 `NOT OBSERVED at this instrumentation
point`，不是 frame 沒有在空中傳輸。
