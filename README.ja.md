<div align="center">

<img src="./assets/leg_risc_horizontal.svg" width="420" alt="Leg RISC Logo" />

# Leg RISC — プロセッサとマルチコア相互接続 IP

SystemVerilog プロセッサ 10 種と相互接続 IP 3 種。システム統合、ファームウェア、ボード設計は SoC リポジトリにあります。

[English](./README.md) · [简体中文](./README.zh.md) · **日本語** · [組織ホーム](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA リポジトリ](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
make lockstep
```

`make sim` はオープンソースの Verilator で実行できます。`make lockstep` には Python 3、Vivado XSIM、QEMU、Arm GCC が必要です。

[プロセッサ起動テスト](verification/legacy/) · [実行環境と検証結果](verification/legv7max/README.md)

---

## 公開済み IP

### プロセッサシリーズ

Max9、Max9Performance、Max9Ultra は同じバックエンドを共有します。Max0Plus と Max0Performance は別の共通 RTL を使います。Max0 は独立実装です。

<details open>
<summary><strong>Leg Radix-Max9 Series</strong>　Max9Ultra · Max9Performance · Max9</summary>

![Leg Radix-Max9 Series Microarchitecture](./assets/max9_architecture.png)

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**Max9Ultra**](./cores/radix-max9-ultra/)<br>`Simulation Verified` | Legv7Max | A32 4 命令デコード · 最大 6 命令発行<br>4 命令リタイア · ROB 64 項目 · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>例外 **11/11** · ピーク **4.00 IPC** | [中](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9Performance**](./cores/radix-max9-performance/)<br>`Simulation Verified` | Legv7Max | A32 2 命令デコード · 実測 4 命令発行<br>2 命令リタイア · ROB 32 項目 · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>例外 **11/11** · ピーク **2.00 IPC** | [中](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9**](./cores/radix-max9/)<br>`Simulation Verified` · ROB 16 | Legv7Max | 順不同 2 発行 + MMU + IEEE-754 VFPv3-D16 | QEMU 50,202/50,202；初版 8 エントリ ROB での実機結果（1.92 IPC, Linux-Ready VMM/MMU 動作検証（カーネル全体の起動は未検証）） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Max0 Series</strong>　Max0Performance · Max0Plus · Max0</summary>

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**Max0Performance**](./cores/radix-max0-performance/)<br>`Simulation Verified` | Legv7Max | 部分 2 発行 + MMU + VFPv3 | QEMU A7 **26/26** · 100%<br>2 コア 1.84 IPC | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0Plus**](./cores/radix-max0-plus/)<br>`FPGA OOC` | Legv7Max | シングル発行、TLB 4 項目 | QEMU 54,156/54,156 · CRC32 ✓<br>2 コア **1.54 IPC** · XC7Z020 **38,210 LUT**¹ | [中](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0**](./cores/radix-max0/)<br>`Board Tested` | Legv6Max | 1–4 コア SMP + MMU + VFP | Zynq-7020 実機通過（4C OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-RT Series</strong>　RT4</summary>

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**RT4**](./cores/radix-rt4/)<br>`Board Tested` | Legv7Realtime | 順序 2 発行 + TCM + FIQ | Zynq-7020 実機通過（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Embedded Series</strong>　Embedded3 · Embedded0Plus · Embedded0</summary>

| コア名 | アーキテクチャ | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**Embedded3**](./cores/radix-embedded3/)<br>`Board Tested` | Legv7Embedded | 3 段ハーバード + 除算器 | Zynq-7020 1/4 コア実機通過（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0Plus**](./cores/radix-embedded0plus/)<br>`Board Tested` | Legv6Embedded | 2 段 + 1 周期 IOPORT + MPU | Zynq-7020 実機通過（21% LUT, 2C 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0**](./cores/radix-embedded0/)<br>`Board Tested` | Legv6Embedded | 3 段パイプライン + 32-IRQ | Zynq-7020 実機通過（18% LUT, FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

### マルチコア接続

| IP 名 | 役割 | 主な特徴 | 検証状況 | マニュアル |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 コア共有接続 | 4 バンク SRAM + ロック + IPI | Zynq-7020 4 コア E3 実機通過（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 コア一貫性 SCU | 1 周期 D$ スヌープ + 排他監視 | シミュ通過（8 コア 512/512 STREX、4,540 回スヌープ） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSLC**](./cores/leg-slc/) | 1–8 マスタ共有 L3 SLC | 可変容量 WB + バイパス + 1 周期スヌープ | Verilator 厳格 / XSIM 通過（106 ヒット、79 書き戻し、117 スヌープ） | [中](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

新規 3 コアでは 260 KiB をバイト単位で照合し、CRC32 を記録。例外試験には ROB 満杯時の IRQ とロールバックを含みます。ピークは独立 ADD、2 コア IPC は合計、LUT は単体合成値です。

[**CoreMark · 1 回の RTL サイクル数**](verification/legv7max/benchmark/) · [TAGE](verification/legv7max/benchmark/tage.json)

| Max0Plus | Max9Performance | Max9Ultra |
| ---: | ---: | ---: |
| 308,830 | 206,467（`LEG_SYNC=1` 226,990） | 186,669（`LEG_SYNC=1` 220,212） |

¹ Max0Plus の面積は浮動小数点パイプライン変更前の単体合成値です。

[Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [Policy](PATENT_AND_TRADEMARK_POLICY.md)

---

設計判断、特許確認、検証結果の承認は人が担当します。RTL、テストベクトル、3 言語の文書作成には AI を活用します。結果の根拠は QEMU ロックステップ、Verilator / XSIM、合成または実機の報告です。
