<div align="center">

<img src="./assets/leg_risc_horizontal.svg" width="420" alt="Leg RISC Logo" />

# Leg RISC — プロセッサとマルチコア相互接続 IP

SystemVerilog プロセッサ 10 種と相互接続 IP 2 種。システム統合、ファームウェア、ボード設計は SoC リポジトリにあります。

[简体中文](./README.md) · [English](./README.en.md) · **日本語** · [組織ホーム](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA リポジトリ](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim      # Verilator / LegSCU
make lockstep # XSIM + QEMU / Legv7Max
python3 verification/legacy/smoke.py radix-max9
```

[7 コアの起動テスト](verification/legacy/) · [実行環境と検証結果](verification/legv7max/README.md)

---

## 公開済み IP

### プロセッサコア（低消費電力 → 高性能順）

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**Radix-Embedded0**](./cores/radix-embedded0/) | Legv6Embedded | 3 段パイプライン + 32-IRQ | Zynq-7020 実機通過（18% LUT, FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded0Plus**](./cores/radix-embedded0plus/) | Legv6Embedded | 2 段 + 1 周期 IOPORT + MPU | Zynq-7020 実機通過（21% LUT, 2C 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded3**](./cores/radix-embedded3/) | Legv7Embedded | 3 段ハーバード + 除算器 | Zynq-7020 1/4 コア実機通過（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-RT4**](./cores/radix-rt4/) | Legv7Realtime | 順序 2 発行 + TCM + FIQ | Zynq-7020 実機通過（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0**](./cores/radix-max0/) | Legv6Max | 1–4 コア SMP + MMU + VFP | Zynq-7020 実機通過（4C OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Plus**](./cores/radix-max0-plus/) | Legv7Max | シングル発行、TLB 4 項目 | QEMU 4,186/4,186 · ピーク 1.00 IPC | [中](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Performance**](./cores/radix-max0-performance/) | Legv7Max | 部分 2 発行 + MMU + VFPv3 | シミュ通過（A7 ロックステップ 100%） | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9**](./cores/radix-max9/) | Legv7Max | 順不同 2 発行 + MMU + VFPv3 | Zynq-7020 実機通過（1.92 IPC, Linux VMM） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9Performance**](./cores/radix-max9-performance/) | Legv7Max | 2 命令デコード、ROB 32 項目、分岐専用ポート | QEMU 4,186/4,186 · ピーク 2.00 IPC | [中](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9Ultra**](./cores/radix-max9-ultra/) | Legv7Max | A32 4 命令デコード、ROB 64 項目、最大 6 発行 | QEMU 4,186/4,186 · ピーク 4.00 IPC | [中](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) |

### マルチコア接続

| IP 名 | 役割 | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 コア共有接続 | 4 バンク SRAM + ロック + IPI | Zynq-7020 4 コア E3 実機通過（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 コア一貫性 SCU | 1 周期 D$ スヌープ + 排他監視 | シミュ通過（8 コア 512/512 STREX、4,540 回スヌープ） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

新規コアは RTL シミュレーションで検証。ピーク IPC は独立した整数加算で測定。

[Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [Policy](PATENT_AND_TRADEMARK_POLICY.md)
