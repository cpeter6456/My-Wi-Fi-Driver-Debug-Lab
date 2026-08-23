# 宣告這些名稱是動作目標，不讓同名檔案阻止指令執行。
.PHONY: doctor load ap sta verify capture namespace ns-ap ns-sta ns-ip ns-test ns-lab \
	test-wrong-psk test-ap-restart test-deauth failure-tests trace-doctor trace-list \
	trace-cfg80211 trace-mac80211 trace-connect trace-wrong-psk trace-ap-restart trace-lab \
	driver-doctor driver-source driver-build driver-load driver-log driver-test driver-frame-test driver-restore driver-lab clean

# Manual subsystem trace 的預設秒數，可用 make TRACE_DURATION=30 覆寫。
TRACE_DURATION ?= 20

# 執行不需 root 的環境與必要工具檢查。
doctor:
	./scripts/00_doctor.sh

# 載入兩個 hwsim radio，並動態選出 AP 與 STA interface。
load:
	sudo ./scripts/02_load_hwsim.sh

# 啟動本專案的 WPA2 hostapd instance。
ap:
	sudo ./scripts/10_start_wpa2_ap.sh

# 啟動本專案的 WPA2 wpa_supplicant instance。
sta:
	sudo ./scripts/11_start_wpa2_sta.sh

# 同時從 STA 與 AP 端驗證 association 結果。
verify:
	sudo ./scripts/12_verify_connection.sh

# 在前景執行 tcpdump，按 Ctrl-C 後完成 pcap 寫入。
capture:
	sudo ./scripts/30_capture_hwsim.sh

# 只建立 ap_ns/sta_ns 並把對應 hwsim PHY 搬入，不隱含啟動服務。
namespace:
	sudo ./scripts/20_create_namespaces.sh

# 在 ap_ns 內啟動使用既有 WPA2 template 的 hostapd。
ns-ap:
	sudo ./scripts/21_start_ns_ap.sh

# 在 sta_ns 內啟動使用既有 WPA2 template 的 wpa_supplicant。
ns-sta:
	sudo ./scripts/22_start_ns_sta.sh

# 為兩個獨立 network stack 設定固定 IPv4 位址。
ns-ip:
	sudo ./scripts/23_configure_ip.sh

# 驗證 STA→AP 與 AP→STA 雙向 ICMP data path。
ns-test:
	sudo ./scripts/24_test_data_path.sh

# 依固定順序建立可直接測試的完整 namespace lab；每一步仍會輸出 log/path。
ns-lab:
	$(MAKE) load
	$(MAKE) namespace
	$(MAKE) ns-ap
	$(MAKE) ns-sta
	$(MAKE) ns-ip
	$(MAKE) ns-test

# 注入錯誤 PSK，預期 association 成功但 key establishment 失敗。
test-wrong-psk:
	sudo ./scripts/50_test_wrong_psk.sh

# 停止並重啟 project AP，確認 STA disconnect 後自動 reconnect。
test-ap-restart:
	sudo ./scripts/51_test_ap_restart.sh

# 透過當前 hostapd_cli 支援的 command 發送 deauthentication。
test-deauth:
	sudo ./scripts/52_test_deauth.sh

# 依序執行三個 failure injection；需先完成 make load 與 make namespace。
failure-tests:
	$(MAKE) test-wrong-psk
	$(MAKE) test-ap-restart
	$(MAKE) test-deauth

# 檢查 tracefs、kernel config、trace-cmd 與實際 Wi-Fi tracepoints。
trace-doctor:
	sudo ./scripts/40_trace_doctor.sh

# 列出並保存目前 kernel 真正提供的 cfg80211/mac80211 events。
trace-list:
	sudo ./scripts/41_list_wifi_tracepoints.sh

# 在有限時間內記錄 cfg80211 subsystem。
trace-cfg80211:
	sudo ./scripts/42_trace_cfg80211.sh --duration $(TRACE_DURATION)

# 在有限時間內記錄可用的 mac80211/mac80211_msg subsystems。
trace-mac80211:
	sudo ./scripts/43_trace_mac80211.sh --duration $(TRACE_DURATION)

# 自動記錄一次成功的 namespace WPA2 connection。
trace-connect:
	sudo ./scripts/44_trace_connection.sh

# 在 combined kernel trace 中執行 Iteration 2 Wrong PSK test。
trace-wrong-psk:
	sudo ./scripts/45_trace_wrong_psk.sh

# 在 combined kernel trace 中執行 AP restart/reconnect test。
trace-ap-restart:
	sudo ./scripts/46_trace_ap_restart.sh

# 完整 Iteration 3 workflow：先 capability gate，再重建 namespace topology 並 trace connection。
trace-lab:
	$(MAKE) trace-doctor
	$(MAKE) clean
	$(MAKE) doctor
	$(MAKE) load
	$(MAKE) namespace
	$(MAKE) trace-list
	$(MAKE) trace-connect

# 檢查 matching headers、module 與 build dependencies；不安裝套件。
driver-doctor:
	sudo ./scripts/80_driver_doctor.sh

# 允許指定僅供 study 的 full source root；build 仍限定在 project driver/build。
HWSIM_SOURCE_ROOT ?=

# 尋找本機 matching full source，不自動下載 kernel source。
driver-source:
	sudo HWSIM_SOURCE_ROOT="$(HWSIM_SOURCE_ROOT)" ./scripts/81_locate_kernel_source.sh

# 僅在使用者提供 driver/build 下的 matching local source copy 時 build。
driver-build:
	sudo ./scripts/82_build_hwsim_module.sh

# 明確載入 local experimental module；需 I_UNDERSTAND_EXPERIMENTAL_MODULE=1。
driver-load:
	# 透過 sudo 明確傳遞確認旗標，避免 sudo 預設清除環境變數而誤判未確認。
	sudo I_UNDERSTAND_EXPERIMENTAL_MODULE="$(I_UNDERSTAND_EXPERIMENTAL_MODULE)" ./scripts/83_load_debug_hwsim.sh

# 前景追蹤 hwsim-lab: kernel log；按 Ctrl-C 停止觀察。
driver-log:
	sudo ./scripts/85_monitor_driver_log.sh

# 使用 namespace ping 驗證 instrumentation 的 TX/RX evidence。
driver-test:
	sudo ./scripts/86_test_driver_txrx.sh

# 重新連線並檢查 instrumentation 的 Management/Data 分類。
driver-frame-test:
	sudo ./scripts/87_test_frame_types.sh

# 停止 project lab、移除 local debug module，再載回 stock hwsim。
driver-restore:
	sudo ./scripts/88_restore_stock_hwsim.sh

# 僅做 source/build capability study；絕不自動載入 experimental module。
driver-lab:
	$(MAKE) driver-doctor
	$(MAKE) driver-source
	$(MAKE) driver-build

# 精準清除本專案記錄的 process、NM 變更與 hwsim 資源。
clean:
	sudo ./scripts/cleanup.sh
