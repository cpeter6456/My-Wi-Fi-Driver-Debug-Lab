# `struct ieee80211_ops`

`struct ieee80211_ops` 定義於 source 的 `include/net/mac80211.h`。它是 mac80211 呼叫
SoftMAC driver 的 callback contract，並非 hostapd/wpa_supplicant 的 userspace API。

| Callback | mac80211 呼叫時機 | hwsim implementation |
|---|---|---|
| `.tx` | 交付要傳送的 802.11 skb | `mac80211_hwsim_tx` |
| `.start` / `.stop` | 啟動或停止 radio | `mac80211_hwsim_start` / `mac80211_hwsim_stop` |
| `.add_interface` | 新增 virtual interface | `mac80211_hwsim_add_interface` |
| `.change_interface` | interface type 改變 | `mac80211_hwsim_change_interface` |
| `.remove_interface` | 移除 virtual interface | `mac80211_hwsim_remove_interface` |
| `.config` | channel、idle、power-save config 改變 | `mac80211_hwsim_config` |
| `.configure_filter` | MAC receive filter 改變 | `mac80211_hwsim_configure_filter` |
| `.vif_cfg_changed` / `.link_info_changed` | vif/link BSS config 改變 | `mac80211_hwsim_vif_info_changed` / `mac80211_hwsim_link_info_changed` |
| `.conf_tx` | TX queue parameter 改變 | `mac80211_hwsim_conf_tx` |
| `.get_survey` | 請求 channel survey statistic | `mac80211_hwsim_get_survey` |
| `.flush` | 清除或等待 pending TX | `mac80211_hwsim_flush` |

這些 mappings 由 source 中的 `HWSIM_COMMON_OPS` macro 明確指定。
`mac80211_hwsim_ops` 另外加入 station/TSF/scan callbacks；mchan/MLO variants 再加入
不同 callback。WPA2 Baseline 僅依一般 AP/STA flow 工作。
