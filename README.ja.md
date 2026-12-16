<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor IP Cores

### ネイティブ・クリーンルーム設計による Leg Radix シリーズ IP コア＆SoC 検証基盤
*ベンダ非依存 SystemVerilog-2012 プロセッサ IP コア (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)*

[**简体中文**](./README.md) · [**English**](./README.en.md) · **日本語**

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--6-2563EB)](./CHANGELOG.md)
[![Radix-Embedded3](https://img.shields.io/badge/Radix--Embedded3-Released_(RTL_%2B_TRM)-059669)](./cores/radix-embedded3/)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**ワーキンググループ首頁**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`Radix-Embedded3` RTL ディレクトリ**](./cores/radix-embedded3/) · [**`Radix-Embedded3` 技術リファレンスマニュアル**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**上流 ISA リポジトリ**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md) · [**特許・商標ポリシー**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## リポジトリの位置づけ

本リポジトリは **Leg RISC Open Source Project** ワーキンググループにおける**ネイティブ・クリーンルーム設計プロセッサ IP コア専用リポジトリ**であり、上流の命令セット仕様・ツールチェーンリポジトリ [**`Leg-RISC-Open-Source-Project-ISA`**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md) と分離して管理されています：

- **100% ネイティブ・クリーンルーム設計**：RV32 に一切依存しない固定長内部マイクロ命令（`leg_uop_t`）を中核とし、スコアボード、Tomasulo レジスタリネーミング、Smith-Pleszkun ROB、MMU/MPU、割り込み制御回路のすべてを公知の教科書的アルゴリズムと満了済み特許から独自実装しています。
- **100% ベンダ非依存 RTL**：コア層は標準 SystemVerilog-2012 のみで記述され、特定 FPGA ベンダのプリミティブを含まないため、**Xilinx Zynq-7000 (`xc7z020`)**、**Intel Arria 10 (`10AX115H`)**、および ASIC 論理合成フローへそのまま移植可能です。
- **実機・OS 検収ファースト**：各 IP コアは **QEMU 命令単位ロックステップ検証 ＋ FPGA 実機 JTAG テレメトリ検証 ＋ 実 OS（未改変 FreeRTOS / Linux）高負荷試験** を通過・検収した後に RTL を公開ブランチへマージします。

---

## 公開済み IP コア：`Radix-Embedded3` (`Leg2026-3`)

> **`Radix-Embedded3` は QEMU 11.1.0 ロックステップ検証、ベアメタル実機検証、および Mizar Z7 (`xc7z020-2`) 実機上での未改変 FreeRTOS V11.1.0 連続 888.69 万サイクル稼働試験（14/14 PASS）を完了し、正式公開されました！**
> - **コア＆リファレンス SoC RTL**：[`cores/radix-embedded3/rtl/`](./cores/radix-embedded3/rtl/)（`embedded3_core.sv`、`embedded3_mcu_soc.sv`、`embedded3_soc.sv`）
> - **テクニカルリファレンスマニュアル (TRM)**：[**日本語リファレンス**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) · [**中国語完全版**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md)
> - **テストベンチ・FreeRTOS デモ・FPGA 実機スクリプト**：[`cores/radix-embedded3/tb/`](./cores/radix-embedded3/tb/) · [`cores/radix-embedded3/sw/freertos_demo/`](./cores/radix-embedded3/sw/freertos_demo/) · [`cores/radix-embedded3/fpga/mizar_z7/`](./cores/radix-embedded3/fpga/mizar_z7/)

---

## クリーンルーム IP コア仕様一覧

| 項目 | [`Radix-Embedded3`](./cores/radix-embedded3/) | `Radix-RT4` | `Radix-Max9` |
| :--- | :--- | :--- | :--- |
| **対応プロファイル** | `Legv7Embedded`（v7-M 相当） | `Legv7RT`（v7-R 相当） | `Legv7Max`（v7-A 相当） |
| **フロントエンド** | ハーフワード整列フェッチ + 単発 `T16`/`T32` | 64-bit フェッチ + 2命令 `A32`/`T32` | 64-bit フェッチ + 2命令 `A32`/`T32` + 64エントリ `gshare`/BTB |
| **実行パイプライン** | 3段ハーバード + 0ウェイト `LDR` + Store-to-Load バイパス + マイクロシーケンサ | 2命令インオーダ・スーパスカラ（`ALU+ALU` / `DTCM LDR+ALU` / `ALU+分岐`） | **2命令アウトオブオーダ**（Tomasulo RAT + 8エントリ ROB + 4並列実行パイプ + 2命令同時リタイア） |
| **メモリ・保護機構** | 0ウェイト・ハーバード命令／データバス | 単一サイクル `ITCM`/`DTCM` + 8領域 `PMSAv7` MPU | ダイレクトマップ・ライトスルー 0ウェイト L1 + 8エントリ TLB + 2段ハードウェア `VMSAv7` PTW |
| **演算・浮動小数点** | バレルシフタ ALU + 32/64b 乗算 + `SDIV`/`UDIV` | `SDIV`/`UDIV` + `QADD`/`QDADD` 飽和 DSP | 整数 ALU×2 + パイプライン乗算 + **32レジスタ IEEE-754 `VFPv3-D16`** |
| **理論ピーク IPC** | **`1.000 IPC`** | **`2.000 IPC`** | **`2.000 IPC`** |
| **実測カーネル IPC** | **`0.879 IPC`** (`225 inst / 256 cyc`) | **`1.602 IPC`** (`258 inst / 161 cyc`) | **`1.918 IPC`** (`257 inst / 134 cyc`、4KB ページング有効時) |

---

## FPGA 実機＆OS 検証ダッシュボード（Mizar Z7 `xc7z020-2`）

| IP コア | `xc7z020-2` リソース使用量 | 配線後タイミング | FPGA 実機 JTAG 検証 | OS・ロックステップ高負荷試験 | RTL マージ状態 |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **PASS** (`0xE303CAFE` & `0x50415353`) | **未改変 FreeRTOS V11.1.0 実機連続 888.69 万サイクル 14/14 PASS** (`0.724` IPC, `HardFault=0`) + QEMU 11.1.0 NVIC ロックステップ 100% 一致 | **公開済み ([`cores/radix-embedded3`](./cores/radix-embedded3/))** |
| **`Radix-RT4`** | `22,002` Slice LUT (`41.36%`) · `2,819` FF · `10` DSP | `WNS +18.24 ns` | **PASS** (`0xA704CAFE`) | **全4関門 PASS**：7モード `2,865` 回多重 `FIQ` ゼロ干渉 · 8領域 MPU `9/9` · **CoreMark `3.92`/`3.74` CM/MHz (`A32`/`T32`)** · 未改変 FreeRTOS `ARM_CRx` PASS · `10,511` 回 `FIQ` 遅延 `1〜10` サイクル | 検収待ち |
| **`Radix-Max9`** | `51,549` Slice LUT (`96.90%`) · `10,023` FF · `12` DSP | `WNS +18.01 ns` | **PASS** (`0xA909CAFE`, **`1.918 IPC`**) | QEMU `cortex-a9` MMU+COW 227ステップ完全一致 PASS；Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM + `/init` + COW + 遅延 VFP PASS (`0x4C4E5839`) | 検収待ち |
