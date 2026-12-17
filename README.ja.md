<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="180" alt="Leg RISC Logo" />

# Leg RISC — プロセッサ・マルチコア接続 IP コア

特許期限切れの ARMv6 / ARMv7 と互換性を持つ、ゼロから設計したオープンソース SystemVerilog プロセッサ群とマルチコア接続 IP です。  
標準 `arm-none-eabi-gcc` でそのままビルドでき、Zynq-7020 実機で純正 FreeRTOS と Linux の動作を確認済みです。

[简体中文](./README.md) · [English](./README.en.md) · **日本語** · [組織ホーム](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA リポジトリ](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

> 免責事項：本プロジェクトは Arm Limited とは無関係の独立プロジェクトです。コア群は Leg Radix と命名し、Apache-2.0 で公開しています。

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
```

---

## 公開済み IP

### プロセッサコア（低消費電力 → 高性能順）

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**Radix-Embedded0**](./cores/radix-embedded0/) | v6-M (M0) | 3 段パイプライン + 32-IRQ | Zynq-7020 実機通過（18% LUT, FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded0Plus**](./cores/radix-embedded0plus/) | v6-M (M0+) | 2 段 + 1 周期 IOPORT + MPU | Zynq-7020 実機通過（21% LUT, 2C 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded3**](./cores/radix-embedded3/) | v7-M (M3) | 3 段ハーバード + 除算器 | Zynq-7020 1/4 コア実機通過（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-RT4**](./cores/radix-rt4/) | v7-R (R4) | 順序 2 発行 + TCM + FIQ | Zynq-7020 実機通過（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0**](./cores/radix-max0/) | v6 SMP (MPCore) | 1–4 コア SMP + MMU + VFP | Zynq-7020 実機通過（4C OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Performance**](./cores/radix-max0-performance/) | v7-A (A7 級) | 部分 2 発行 + MMU + VFPv3 | シミュ通過（A7 ロックステップ 100%） | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9**](./cores/radix-max9/) | v7-A (A9 級) | 順不同 2 発行 + MMU + VFPv3 | Zynq-7020 実機通過（1.92 IPC, Linux VMM） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

### マルチコア接続

| IP 名 | 役割 | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 コア共有接続 | 4 バンク SRAM + ロック + IPI | Zynq-7020 4 コア E3 実機通過（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 コア一貫性 SCU | 1 周期 D$ スヌープ + 排他監視 | シミュ通過（4,540 回スヌープ） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Leg-SoC-RT4-E3**](./cores/leg-soc-rt4-e3/) | 異種 AMP SoC | RT4 + E3 + ドアベル + ロック | シミュ通過（32 CRC, 5 周期 FIQ） | [README](./cores/leg-soc-rt4-e3/README.md) |
| [**Leg-SoC-bigLITTLE**](./cores/leg-soc-biglittle/) | 1+1 big.LITTLE SMP | LegSCU + RV 流スケジューラ + DTS | シミュ通過（ライブ移行 1.83x） | [README](./cores/leg-soc-biglittle/README.md) |

---

## 歩き方

- **シミュレーション・合成**：各 `cores/<ip>/` に `rtl/`、`tb/`、`fpga/`、FuseSoC `.core` が揃っています。
- **実機検証ログ**：Zynq-7020 の JTAG ログは各コアの `fpga/mizar_z7/` に格納されています。
- **更新履歴**：[`CHANGELOG.md`](./CHANGELOG.md) をご覧ください。
- **ISA 仕様・特許表**：[ISA リポジトリ](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) を参照してください。
