# Legv7 `Radix-Max9` テクニカルリファレンスマニュアル（日本語リファレンス）

- **ワーキンググループ**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **プロセッサファミリ**：**`Leg Radix`**（`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`）
- **格納パス**：`cores/radix-max9/` · **リリース**：**`Leg2026-7`** · **ライセンス**：`Apache-2.0`
- **言語切替**：[**简体中文（完全版 / Full Spec）**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · **日本語**

---

## 1. 2 命令アウトオブオーダ・スーパスカラ構成

**`Radix-Max9`** は **`Leg Radix`** ファミリのフラッグシップとなる **32 ビット 2 命令同時発行アウトオブオーダ（2-Wide Out-of-Order Superscalar）アプリケーションプロセッサ IP コア**であり、標準 SystemVerilog-2012 コア（`rtl/`）に加えて **Zynq-7020 `S_AXI_HP0` (64MB DDR3) Linux SoC サブシステム**（`linux_soc/`）を同梱しています。

- **Tomasulo レジスタリネーミング＋16 エントリ 2 命令同時リタイア ROB**：整数 `RAT`、32 単精度レジスタ `VRAT`、フラグ `FRAT` の 3 ドメインリネーミングと 4 並列実行パイプ（整数 ALU×2、乗除算＋**IEEE-754 `VFPv3-D16`**、L1 D$＋**2 段ハードウェア `VMSAv7` PTW**）を備え、理論ピーク **`2.000 IPC`**・Mizar Z7 実機計測 **`1.918 IPC`** を達成しています。
- **Linux 対応 CP15 `VMSAv7` MMU＆遅延 VFP 切替**：`TTBR0`/`TTBR1` (`TTBCR.N`) アドレス空間分割、8-bit `ASID` (`CONTEXTIDR` + `nG` ビット)、`VBAR` 高位仮想ベクタ、`TPIDR*` TLS レジスタ、`TLBIMVA`/`TLBIASID`、`SRS`/`RFE`、`LDM^`/`STM^`、および `FPEXC.EN=0` トラップによる**遅延浮動小数点コンテキストスイッチ（Lazy VFP Switch）**を完全実装しています。

---

## 2. FPGA 実機（Mizar Z7 `xc7z020-2`）・QEMU ロックステップ・Zynq Linux VMM 検証実績

- **Mizar Z7 実機 JTAG 検証**：単一 `xc7z020-2` に **`51,549 / 53,200` Slice LUT (`96.90%`)**、`10,023` FF (`9.42%`)、`12` DSP48E1、**`WNS = +18.011 ns`** で完全収容・タイミング収束し、実機 JTAG にて **`0xA909CAFE` PASS**、4KB ページ変換 `0xABCD1234`、`VFPv3 S1 = 0x40B40000 (5.625f)`、**実測カーネル `1.918 IPC`**（2 命令同時リタイア `170` ペア、OoO バイパス `33` 回）を実証済みです。
- **QEMU 11.1.0 (`cortex-a9`) ロックステップ検証**：`max9_a_mmu`（`0xC000_0000` 高位仮想空間・4KB PTW・`COW` 再実行）にて **227/227 ステップ PC 乖離ゼロ**を達成。
- **Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM 検収（`linux_soc/`）**：`head.S -> paging_init` -> `MODE_USR /init` (`ASID=0x2A`) `SVC` シリアル出力 -> 4KB `COW` ページコピー再実行 -> `FPEXC.EN` 遅延 VFP 復帰 -> タイマ割り込み下での `LDREX`/`STREX` アトミックロック試験まで全項目 **PASS (`0x4C4E5839 "LNX9"`, `StageMask = 0xFF`)**。詳細仕様は[中国語完全版マニュアル](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md)をご参照ください。
