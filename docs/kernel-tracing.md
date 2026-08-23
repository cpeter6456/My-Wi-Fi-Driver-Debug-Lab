# Linux Wi-Fi Kernel Tracing

本文件說明 Iteration 3 如何在不修改 kernel、driver 或 hostap userspace binary 的
前提下，使用 Linux tracefs 與 `trace-cmd` 觀察 cfg80211/mac80211 activity。

## 觀察架構

```text
hostapd / wpa_supplicant
            |
         nl80211
            |
         cfg80211       ← cfg80211 tracepoints
            |
         mac80211       ← mac80211/mac80211_msg tracepoints
            |
    mac80211_hwsim
```

`trace-cmd` 記錄的是 kernel event/state/driver API interaction，不是空中封包。
Authentication、Association、EAPOL 或 encrypted Data frame 應使用 hwsim monitor
PCAP 觀察。

## Capability Gate

先執行：

```bash
make trace-doctor
make trace-list
```

doctor 檢查：

- `CONFIG_TRACING=y`
- `CONFIG_EVENT_TRACING=y`
- `CONFIG_FTRACE=y`
- `trace-cmd` 是否存在
- `/sys/kernel/tracing`，或舊 layout `/sys/kernel/debug/tracing`
- tracefs 的 `tracing_on` 是否可寫
- 當前 kernel 真正列出的 cfg80211/mac80211 events

scripts 不會自動安裝套件、mount/remount filesystem 或修改 kernel。缺少核心條件時
輸出 `BLOCKED_BY_KERNEL_CONFIGURATION`；單一 subsystem 沒有 events 時輸出
`NOT AVAILABLE`/`SKIP`。

## Manual Duration Trace

在另一個 terminal 觸發 Wi-Fi 操作，同時執行：

```bash
sudo ./scripts/42_trace_cfg80211.sh --duration 20
sudo ./scripts/43_trace_mac80211.sh --duration 20
```

輸出：

```text
logs/traces/cfg80211.dat
logs/traces/cfg80211.txt
logs/traces/mac80211.dat
logs/traces/mac80211.txt
```

duration 必須是正整數。Recorder PID 保存於 `.lab-state/trace-cmd.pid`，因此
Ctrl+C 或 `make clean` 只會停止本專案的 recorder。

## Key Installation

`make trace-list` 的實際輸出才是目前 kernel 的權威清單。若清單含 key-related
event，可在 trace 中搜尋 `key`；若沒有，應報告：

```text
Key-specific tracepoint: NOT AVAILABLE
```

即使沒有 key tracepoint，仍可用 EAPOL PCAP、hostapd log、supplicant log 與
`CTRL-EVENT-CONNECTED` 判斷 security handshake。不得把「沒有 key event」解讀為
kernel 沒有安裝金鑰。

## Userspace Linux Tracing

發行版 wpa_supplicant 是否以 `CONFIG_DEBUG_LINUX_TRACING` build 無法只靠版本號
確定。Doctor 只在目前 binary 的 `wpa_supplicant -h` 明確列出 `-T` 時報告
`AVAILABLE`；否則標記 `SKIP / NOT AVAILABLE`。本 iteration 不 rebuild supplicant，
核心範圍仍是 cfg80211 與 mac80211 tracepoints。

## 安全與限制

- 不升級 kernel、不修改 GRUB、不 reboot。
- 不修改 tracepoint 定義或 mac80211_hwsim source。
- 不使用 eBPF、ftrace function graph 或 driver printk instrumentation。
- tracepoint 名稱與 payload 會隨 kernel build 改變，parser 只做保守分類。
- tracing 會增加系統負載；scripts 使用 bounded duration。
