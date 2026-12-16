<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor IP Cores

### ネイティブ・クリーンルーム設計による Leg Radix シリーズ IP コア＆SoC 検証基盤
*ベンダ非依存 SystemVerilog-2012 プロセッサ IP コア (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)*

[**简体中文**](./README.md) · [**English**](./README.en.md) · **日本語**

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--8-2563EB)](./CHANGELOG.md)
[![Radix-Embedded3](https://img.shields.io/badge/Radix--Embedded3-Released_(RTL_%2B_TRM)-059669)](./cores/radix-embedded3/)
[![Radix-RT4](https://img.shields.io/badge/Radix--RT4-Released_(RTL_%2B_TRM)-059669)](./cores/radix-rt4/)
[![Radix-Max9](https://img.shields.io/badge/Radix--Max9-Released_(RTL_%2B_Linux_SoC_%2B_TRM)-059669)](./cores/radix-max9/)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**ワーキンググループ首頁**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`Radix-Embedded3`**](./cores/radix-embedded3/) · [**`Radix-RT4`**](./cores/radix-rt4/) · [**`Radix-Max9`**](./cores/radix-max9/) · [**上流 ISA リポジトリ**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md) · [**特許・商標ポリシー**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## 公開済み `Leg Radix` IP コア＆技術マニュアル一覧（`Leg2026-7`）

3 つのベンダ非依存 SystemVerilog-2012 **`Leg Radix`** プロセッサコアすべてが QEMU 11.1.0 ロックステップ検証、Mizar Z7 (`xc7z020-2`) 実機 JTAG 検証、および実 OS（未改変 FreeRTOS / Linux VMM）検収を通過し、`Apache-2.0` ライセンスで正式公開されました：

| IP コア | RTL ディレクトリ | トップ＆リファレンス SoC モジュール | テクニカルリファレンスマニュアル (TRM) |
| :--- | :--- | :--- | :--- |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | [`cores/radix-embedded3/`](./cores/radix-embedded3/) | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` (FreeRTOS SoC) | [**日本語**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中国語完全版**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | [`cores/radix-rt4/`](./cores/radix-rt4/) | `radix_rt4_core.sv` · `rt4_soc.sv` (`ITCM`/`DTCM` + 8領域 MPU) | [**日本語**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中国語完全版**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | [`cores/radix-max9/`](./cores/radix-max9/) | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` (`S_AXI_HP0` Linux SoC) | [**日本語**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中国語完全版**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) |

---

## FPGA 実機＆OS 検証ダッシュボード（Mizar Z7 `xc7z020-2`）

| IP コア | `xc7z020-2` リソース使用量 | 配線後タイミング | FPGA 実機 JTAG 検証 | OS・ロックステップ高負荷試験 | RTL 公開状態 |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **PASS** (`0xE303CAFE` & `0x50415353`, **`0.879 IPC`**) | **未改変 FreeRTOS V11.1.0 実機連続 888.69 万サイクル 14/14 PASS** (`0.724` IPC, `HardFault=0`) + QEMU NVIC 100% 一致 | **公開済み ([`cores/radix-embedded3`](./cores/radix-embedded3/))** |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `22,002` Slice LUT (`41.36%`) · `2,819` FF · `10` DSP | `WNS +18.24 ns` | **PASS** (`0xA704CAFE`, **`1.602 IPC`**) | **全4関門 PASS**：`2,865` 回多重 `FIQ` ゼロ干渉 · 8領域 MPU `9/9` · **CoreMark `3.92`/`3.74` CM/MHz (`A32`/`T32`)** · 未改変 FreeRTOS `ARM_CRx` PASS · `FIQ` `1〜10` cyc | **公開済み ([`cores/radix-rt4`](./cores/radix-rt4/))** |
| **[`Radix-Max9`](./cores/radix-max9/)** | `51,549` Slice LUT (`96.90%`) · `10,023` FF · `12` DSP | `WNS +18.01 ns` | **PASS** (`0xA909CAFE`, **`1.918 IPC`**) | QEMU `cortex-a9` MMU+COW 227ステップ完全一致 PASS；**Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM + `/init` + COW + 遅延 VFP PASS (`0x4C4E5839`)** | **公開済み ([`cores/radix-max9`](./cores/radix-max9/))** |
