<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Processor IP Cores

### ネイティブ・クリーンルーム設計による Leg v7 プロセッサ IP コア＆SoC 検証基盤
*ベンダ非依存 SystemVerilog-2012 プロセッサ IP コア (`Embedded3` · `RT4` · `Max9`)*

[**简体中文**](./README.md) · [**English**](./README.en.md) · **日本語**

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--2-2563EB)](./CHANGELOG.md)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md)
[![RTL Standard](https://img.shields.io/badge/RTL-SystemVerilog--2012-0284C7)](#クリーンルーム-ip-コア仕様一覧)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**ワーキンググループ首頁**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**上流 ISA・特許ロードマップ倉庫**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md) · [**特許・商標ポリシー**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## リポジトリの位置づけ

本リポジトリは **Leg RISC Open Source Project** ワーキンググループにおける**ネイティブ・クリーンルーム設計プロセッサ IP コア専用リポジトリ**であり、上流の命令セット仕様・ツールチェーンリポジトリ [**`Leg-RISC-Open-Source-Project-ISA`**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.ja.md) と分離して管理されています：

- **100% ネイティブ・クリーンルーム設計**：RV32 に一切依存しない固定長内部マイクロ命令（`leg_uop_t`）を中核とし、スコアボード、Tomasulo レジスタリネーミング、Smith-Pleszkun ROB、MMU/MPU、割り込み制御回路のすべてを公知の教科書的アルゴリズムと満了済み特許から独自実装しています。
- **100% ベンダ非依存 RTL**：コア層は標準 SystemVerilog-2012 のみで記述され、特定 FPGA ベンダのプリミティブを含まないため、**Xilinx Zynq-7000 (`xc7z020`)**、**Intel Arria 10 (`10AX115H`)**、および ASIC 論理合成フローへそのまま移植可能です。
- **実機・OS 検収ファースト**：各 IP コアは **QEMU 命令単位ロックステップ検証 ＋ FPGA 実機 JTAG テレメトリ検証 ＋ 実 OS（未改変 FreeRTOS / Linux）高負荷試験** を通過・検収した後に RTL を公開ブランチへマージします。

---

## クリーンルーム IP コア仕様一覧

| 項目 | `Embedded3` | `RT4` | `Max9` |
| :--- | :--- | :--- | :--- |
| **対応プロファイル** | `Legv7Embedded`（v7-M 相当） | `Legv7RT`（v7-R 相当） | `Legv7Max`（v7-A 相当） |
| **フロントエンド** | ハーフワード整列フェッチ + 単発 `T16`/`T32` | 64-bit フェッチ + 2命令 `A32`/`T32` | 64-bit フェッチ + 2命令 `A32`/`T32` + 64エントリ `gshare`/BTB |
| **実行パイプライン** | 3段ハーバード順不同なし + マイクロシーケンサ | 2命令インオーダ・スーパスカラ（`ALU+ALU` / `DTCM LDR+ALU` / `ALU+分岐`） | **2命令アウトオブオーダ**（Tomasulo RAT + 8エントリ ROB + 4並列実行パイプ + 2命令同時リタイア） |
| **メモリ・保護機構** | 0ウェイト・ハーバード命令／データバス | 単一サイクル `ITCM`/`DTCM` + 8領域 `PMSAv7` MPU | ダイレクトマップ・ライトスルー 0ウェイト L1 + 8エントリ TLB + 2段ハードウェア `VMSAv7` PTW |
| **演算・浮動小数点** | バレルシフタ ALU + 32/64b 乗算 + `SDIV`/`UDIV` | `SDIV`/`UDIV` + `QADD`/`QDADD` 飽和 DSP | 整数 ALU×2 + パイプライン乗算 + **32レジスタ IEEE-754 `VFPv3-D16`** |
| **理論ピーク IPC** | **`1.000 IPC`** | **`2.000 IPC`** | **`2.000 IPC`** |
| **実測カーネル IPC** | **`0.879 IPC`** (`225 inst / 256 cyc`) | **`1.602 IPC`** (`258 inst / 161 cyc`) | **`1.918 IPC`** (`257 inst / 134 cyc`、4KB ページング有効時) |

---

## FPGA 実機＆OS 検証ダッシュボード（Mizar Z7 `xc7z020-2`）

| IP コア | `xc7z020-2` リソース使用量 | 配線後タイミング | FPGA 実機 JTAG 検証 | OS・ロックステップ高負荷試験 | RTL マージ状態 |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **`Embedded3`** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **PASS** (`0xE303CAFE`) | 未改変 **FreeRTOS V11.1.0** 3タスク＋3重割り込みネスト 185万サイクル 14/14 PASS、実機ビットストリーム合成中 | 検収待ち |
| **`RT4`** | `~20,331` Logic LUT (`~38.2%`) · `2,439` FF · `10` DSP | `WNS +18.24 ns` | **PASS** (`0xA704CAFE`) | 7モード多重 `FIQ`、8領域 MPU 違反／復帰、CoreMark (`A32`/`T32`)・`FIQ` ジッタ測定実行中 | 検収待ち |
| **`Max9`** | 省面積化 2命令 OoO ビットストリーム合成中 | 配置配線中 | `.bit` 生成中 | QEMU `cortex-a9` ロックステップ、`VMSAv7` 高位 VA トランポリン／COW・Zynq `AXI_HP0` DDR3 Linux 起動系検証中 | 検収待ち |
