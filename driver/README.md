# mac80211_hwsim Driver Lab

本目錄是 Iteration 4 的本地研究與實驗空間。系統 stock module 位於
`/lib/modules/$(uname -r)/kernel/drivers/net/wireless/virtual/`；本專案不覆蓋它。

本 Lab 使用專案內 `kernel-src/linux-hwe-6.8-6.8.0/` 作為 source study baseline。
因此 `notes/` 的 callback table、TX path、RX path 與 virtual-air selection 都是從實際
`mac80211_hwsim.c` 閱讀而來，不再以 module symbol 猜測。

`driver/build/` 只接受使用者手動放入的 matching local source copy。`82_build_hwsim_module.sh`
在 source、UTS_RELEASE、instrumentation marker、dependency 任一不足時會輸出
`OUT_OF_TREE_BUILD_NOT_SUPPORTED`，不會 build、insmod 或取代系統 module。

目前 kernel build metadata 指向 `gcc-12`；driver doctor 會檢查該 compiler executable，而不是
只檢查泛用 `gcc`。若缺少，先安裝 `gcc-12` 後再執行 `make driver-lab`。

要 build local experimental module 時，先將 source baseline 的副本放到
`driver/build/kernel-source-$(uname -r)/`。build script 只會在 project-local copy 複製
running kernel config、執行 `prepare/modules_prepare` 並驗證 `UTS_RELEASE`；它不會安裝或
覆寫 kernel。

```bash
cp -a kernel-src/linux-hwe-6.8-6.8.0 \
  driver/build/kernel-source-$(uname -r)
```

上述命令只適用於目標目錄尚未放入其他 source 的情況；先執行
`make driver-source`，並在
`make driver-build` 顯示完全相同的 `UTS_RELEASE` 後，才可人工 review/apply instrumentation。
