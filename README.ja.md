<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix & Leg11 プロセッサ IP コア

### ネイティブ・クリーンルーム設計によるマルチコア相互接続・Leg v7 / Leg v6 全系列 IP コア＆SoC 基盤

[**简体中文**](./README.md) · [**English**](./README.en.md) · **日本語**

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--9-2563EB)](./CHANGELOG.md)
[![LegFabric-MC](https://img.shields.io/badge/LegFabric--MC-2..8_Core_Interconnect-0284C7)](./cores/leg-fabric-mc/)
[![Leg v7 Cores](https://img.shields.io/badge/Leg_v7-Embedded3_%7C_RT4_%7C_Max9-059669)](./cores/radix-max9/)
[![Leg v6 Cores](https://img.shields.io/badge/Leg_v6_(v7--Compat)-Embedded0_%7C_Embedded0Plus_%7C_Leg11--MPCore-16A34A)](./cores/leg11-mpcore/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

</div>

---

## 公開済み IP コア＆技術マニュアル一覧（`Leg2026-9`）

| IP 名 | プロファイル | トップ＆SoC モジュール | 主な特徴・検証実績 | 技術マニュアル (TRM) |
| :--- | :---: | :--- | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | `2..8` コア相互接続 | `leg_fabric_mc.sv` · `radix_embedded3_mc_cluster.sv` | 4バンク共有 LUTRAM SRAM + グローバル `LDREX`/`STREX` + 32 HW スピンロック + IPI；**2/3/4コア `Radix-Embedded3` (`1.609`/`2.445`/`3.298` IPC) PASS** | [**JA**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Legv6Embedded` (M0) | `radix_embedded0_core.sv` · `radix_embedded0_mcu_soc.sv` | v7互換 3段パイプライン (`0.807 IPC`)、2ビット優先度 32入力 `LegVIC`、`-mcpu=cortex-m0` PASS (`0xE600CAFE`) | [**JA**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Legv6Embedded` (M0+) | `radix_embedded0plus_core.sv` · `radix_embedded0plus_dual_mcu_soc.sv` | **2段ゼロバブルパイプライン** (`0.977` 単コア / `1.906` デュアルコア IPC)、SRAM `VTOR`、**1サイクル `IOPORT`**、**8領域 `PMSAv6` MPU**、RP2040クラス 2コア SoC (`0xE60BCAFE`) | [**JA**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Leg11-MPCore`](./cores/leg11-mpcore/)** | `Legv6SMP` (`ARM11 MPCore` 級) | `leg11_core.sv` · `leg11_mpcore_cluster.sv` | **1〜4コア キャッシュ一貫性 SMP** (`PERIPHBASE=0x1F000000`：`LegSCU` L1 D$ スヌープ + `LegDIC` 3D `SGI`/`PPI #29`) + 2段 MMU + VFP；4コア **`2.706 IPC`** (`0x114CCAFE`) | [**JA**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` | 3段ハーバード 0ウェイト；Mizar Z7 実機 **`0.879 IPC` + 未改変 FreeRTOS V11.1.0 連続 888.69万サイクル PASS + 2〜4コア `LegFabric-MC` 対応** | [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` | `radix_rt4_core.sv` · `rt4_soc.sv` | 2命令インオーダ + `ITCM`/`DTCM` + 8領域 MPU；実機 **`1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz** | [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` | 2命令アウトオブオーダ + 2段 `VMSAv7` MMU + `VFPv3-D16`；実機 **`1.918 IPC` + Zynq `S_AXI_HP0` Linux VMM PASS** | [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中文**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) |
