# TX Path

概念資料流：

```text
Application → socket/IP stack → net_device → mac80211 → ieee80211_ops.tx
            → mac80211_hwsim_tx → virtual air
```

source 明確指定 `.tx = mac80211_hwsim_tx`。它從 `hw->priv` 取得
`mac80211_hwsim_data`，選擇 channel、檢查 idle/channel/rate constraints；正常
perfect-medium path 呼叫 `mac80211_hwsim_tx_frame_no_nl()`。

`mac80211_hwsim_tx_frame_no_nl()` 在 `hwsim_radio_lock` 下巡覽 radios。receiver 必須
不是 sender、已 started、通過 power-save、group/netgroup 與 channel compatibility 檢查；
source 接著複製 skb 並走 receiver RX helper。

`.tx` path 最後以 `ieee80211_tx_status_irqsafe()` 回報 ACK status。若使用 wmediumd 或
virtio，source 會改走 `mac80211_hwsim_tx_frame_nl()`；本 Lab driver test 範圍是沒有
wmediumd 的 baseline。
