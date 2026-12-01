# Beats App (com.apple.bnd) — Engineering Analysis

Reverse-engineering notes on how the Android **Beats** app controls noise cancelling /
listening mode on **Beats Solo Pro**, and why the same control is not reachable from
Windows user mode.

**Target:** `com.apple.bnd` v2.10.1 (24100) · SHA256 `D30FA57F...BACFCC49`
**Device:** Beats Solo Pro — `product_id 8204`, `protocol_id 4` -> **B2P** transport

## What is in here

| Path | Content |
|---|---|
| `docs/ANALYSIS.md` | Full write-up: transport, command table, payloads, CRC, failed Windows probes |
| `scripts/b2p_list.ps1` | Enumerate paired BLE / classic devices via WinRT (works, no deps) |
| `scripts/b2p_probe.ps1` | BLE GATT connect + service/characteristic enumeration |
| `scripts/b2p_rfcomm.ps1` | Winsock `AF_BTH` RFCOMM channel scan |

## Key findings (short version)

- The app speaks **three** transports: `BCD`, `B2P`, `BTP`. Solo Pro uses **B2P**.
- Listening mode command: opcode `0x015A`, payload `[mode, 0x64]`,
  `mode = 0 (off) / 1 (ANC) / 2 (transparency)`, frame protected by **CRC-32** (init 0).
- This is **not** the AirPods AAP protocol (classic L2CAP PSM `0x1001`) that the
  community `MagicAAP` driver implements — that driver is irrelevant for Beats.
- On Windows, both public access paths fail: `BluetoothLEDevice.FromBluetoothAddressAsync`
  returns `null` for all address types, and RFCOMM channels 1–20 are all refused.

## Method & compliance

Findings were obtained by **static analysis** (jadx + capstone) of an APK the author owns.
**No Apple binaries, decompiled sources or APK are distributed in this repository** —
only observations and independently written code. Trade marks belong to their owners.

For interoperability research only. Not affiliated with or endorsed by Apple Inc.
No warranty; use at your own risk.

## License

MIT — see `LICENSE`.
