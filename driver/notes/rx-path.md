# RX Path

概念資料流：

```text
virtual air → mac80211_hwsim_rx → ieee80211_rx_irqsafe → mac80211
            → net_device → Linux network stack → Application
```

sender 的 `mac80211_hwsim_tx_frame_no_nl()` 對每個合格 receiver 建立 `nskb`：當 packet
小於 page size 且 `paged_rx` 啟用時建立 page-backed skb，否則使用 `skb_copy()`。它設定
receiver-specific `rx_status.mactime` 後，呼叫 `mac80211_hwsim_rx(data2, &rx_status, nskb)`。

`mac80211_hwsim_rx()` 對 Management/Data unicast 更新 station link activity，將
`rx_status` 放進 skb RX control block，更新 `data->rx_pkts/rx_bytes`，最後交由
`ieee80211_rx_irqsafe()`。該 API 接收 skb ownership，呼叫端不可在之後 free 或再使用 skb。
