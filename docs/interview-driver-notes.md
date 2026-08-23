# SoftMAC Driver Interview Notes

1. **hwsim 為什麼是 driver？** 它註冊 `ieee80211_hw`，實作 mac80211 driver callback
   interface，並以 virtual air 模擬 radio frame delivery。
2. **mac80211 如何和 driver 溝通？** 透過 `struct ieee80211_ops` callback table，例如
   TX、lifecycle、configuration callbacks。
3. **`ieee80211_ops` 是什麼？** mac80211 → SoftMAC driver 的 operations contract。
4. **TX callback 何時被呼叫？** mac80211 已準備 802.11 skb 並要交給 driver transmission
   path 時；此 source 的 `HWSIM_COMMON_OPS` 明確指定 `.tx = mac80211_hwsim_tx`。
5. **frame 怎麼分類？** Frame Control type bits：Management、Control、Data。
6. **Authentication/Association？** 都是 Management frame。
7. **EAPOL 是 Management frame 嗎？** 否；它是 802.11 Data frame payload。
8. **如何 debug？** PCAP 看 frame；hostapd/supplicant 看 userspace state；trace-cmd 看
   cfg80211/mac80211；instrumentation 看 driver point。
9. **hwsim 與 vendor driver 差異？** hwsim 是 virtual SoftMAC driver，沒有 firmware、DMA、
   interrupt handling 或真實 RF/PHY behavior。
10. **為何不能代表真實 RF？** 不模擬 antenna、SNR、interference、calibration、firmware
    scheduling 或 hardware throughput。
