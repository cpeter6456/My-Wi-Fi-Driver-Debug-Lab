# IEEE 802.11 Frame Control

Frame Control 是 16-bit 欄位：type 在 bits 2–3，subtype 在 bits 4–7。使用：

```bash
python3 tools/frame_control_decode.py 0x0080
```

`0x0080` 解碼為 Management / Beacon。類別：

| Type | 說明 |
|---|---|
| Management | Beacon、Probe、Authentication、Association、Deauthentication、Disassociation。 |
| Control | ACK、RTS、CTS、Block Ack 等 MAC control frame。 |
| Data | 一般 data 與 QoS data；payload 可以是 IP、ARP 或 EAPOL。 |

Authentication 與 Association 是 Management frame。EAPOL M1/M2/M3/M4 不是 Management
frame：它們是 802.11 Data frame payload。driver instrumentation 只看 Frame Control 時，
最多正確分類為 `type=data`，不能把 M1～M4 當 management subtype。
