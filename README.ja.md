<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix プロセッサ＆相互接続 IP コア

### ネイティブ・クリーンルーム設計によるマルチコア一貫性相互接続・`Leg v7` / `Leg v6` 全9 IP ポートフォリオ

[**简体中文**](./README.md) · [**English**](./README.en.md) · **日本語**

[![Release](https://img.shields.io/badge/Release-Leg2026--11-2563EB)](./CHANGELOG.md)
[![Interconnect](https://img.shields.io/badge/Interconnect-LegFabric--MC_%7C_LegSCU-0284C7)](./cores/leg-scu/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

</div>

---

## 公開済み IP コア＆検証実績一覧（全9モジュール · `Leg2026-11`）

| IP 名 | プロファイル | 主な検証実績（QEMU ロックステップ / OS / 実機） | 技術マニュアル |
| :--- | :---: | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | `2..8` コア相互接続 | Mizar Z7 4コア E3 実機 PASS (`WNS +17.83 ns`) + 4コア FreeRTOS V11.1.0 (`2.742 IPC`) | [**JA**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`LegSCU`](./cores/leg-scu/)** | `1..8` コア SCU | 独立 4コア検証 PASS + 4コア `Radix-Max0` `LegSMP-OS` (`4,540` 回スヌープ無効化) | [**JA**](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Legv6Embedded` (M0) | QEMU `cortex-m0` `15/15` `100.000%` + 未改変 FreeRTOS `GCC/ARM_CM0` PASS (`0.721 IPC`) | [**JA**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Legv6Embedded` (M0+) | QEMU `7/7` `100.000%` + 2コア FreeRTOS (`VTOR`+MPU+1サイクル `IOPORT`、`1.646 IPC`) | [**JA**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max0`](./cores/radix-max0/)** | `Legv6SMP` (`MPCore`) | QEMU `arm11mpcore` `4/4` `100.000%` + 4コア `LegSMP-OS` (`473` 回マイグレーション、`2.962 IPC`) | [**JA**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max0Performance`](./cores/radix-max0-performance/)** | `Legv7Max` (A7 部分2発行) | QEMU `cortex-a7` `99.9874%`（単コア `1.560 IPC`）+ デュアルコア SMP (`2,791` 回2発行、`0xA702CAFE`) | [**JA**](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` (M3) | Mizar Z7 実機 FreeRTOS V11.1.0 888.69万サイクル PASS + 4コア実機 PASS | [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` (R4) | Mizar Z7 実機 `1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz + FreeRTOS `ARM_CRx` | [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` (A9 OoO) | Mizar Z7 実機 `1.918 IPC` + Zynq `S_AXI_HP0` DDR3 Linux VMM PASS | [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |
