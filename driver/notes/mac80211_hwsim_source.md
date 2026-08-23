# mac80211_hwsim Source Study

本 Lab 的 Iteration 4 source baseline 是
`/home/cpeter/kernel-src/linux-hwe-6.8-6.8.0/drivers/net/wireless/virtual/mac80211_hwsim.c`。
以下所有 function name、callback mapping 與 flow 都直接以這份實際 source 為準。

## 註冊與 radio object

`mac80211_hwsim_new_radio()` 選擇 `mac80211_hwsim_ops`、
`mac80211_hwsim_mchan_ops` 或 `mac80211_hwsim_mlo_ops`，再以
`ieee80211_alloc_hw_nm(sizeof(*data), ops, param->hwname)` 建立 hw/private state。
private radio object 是 `struct mac80211_hwsim_data`，可由 `hw->priv` 取回；`data->idx`
是 radio index。

同一函式稍後呼叫 `ieee80211_register_hw(hw)`。註冊成功後 radio state 位於全域
`hwsim_radios` list，該 list 由 `hwsim_radio_lock` 保護。`group`、`netgroup`、channel
與 `started` state 共同決定 virtual-air 的 receiver 是否合格。

## 實際 callback table

`HWSIM_COMMON_OPS` 將 `.tx` 指到 `mac80211_hwsim_tx`，`.start`/`.stop` 指到
`mac80211_hwsim_start`/`mac80211_hwsim_stop`，並將 interface/config callbacks 指到
同名 hwsim functions。一般 Baseline radio 使用 `mac80211_hwsim_ops`；本 Lab 不啟用
source 同時提供的 MLO operation table。

## TX 與 RX

`mac80211_hwsim_tx()` 是 `.tx` callback。沒有 wmediumd/virtio 的 perfect-medium path
會更新既有 TX stats、呼叫 `mac80211_hwsim_tx_frame_no_nl()`，最後使用
`ieee80211_tx_status_irqsafe()` 回報 TX status。

`mac80211_hwsim_tx_frame_no_nl()` 走訪 `hwsim_radios`，排除 sender、本身未 started 或
idle、不同 group/netgroup 與不相容 channel 的 radio。對合格 receiver 建立 skb copy，接著
呼叫 `mac80211_hwsim_rx(data2, &rx_status, nskb)`。

`mac80211_hwsim_rx()` 複製 RX status、更新 receiver RX stats，最後呼叫
`ieee80211_rx_irqsafe(data->hw, skb)` 把 skb 交回 mac80211。這是 source-confirmed RX
delivery API。
