# Legv7 `Radix-RT4` テクニカルリファレンスマニュアル（日本語リファレンス）

- **ワーキンググループ**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **プロセッサファミリ**：**`Leg Radix`**（`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`）
- **格納パス**：`cores/radix-rt4/` · **リリース**：**`Leg2026-7`** · **ライセンス**：`Apache-2.0`
- **言語切替**：[**简体中文（完全版 / Full Spec）**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · **日本語**

---

## 1. アーキテクチャ概要

**`Radix-RT4`** は、標準 **IEEE 1800-2012 (SystemVerilog-2012)** でゼロからクリーンルーム実装されたベンダ非依存の **32 ビット 2 命令インオーダ・スーパスカラ硬リアルタイムプロセッサ IP コア**です。上流の **`Legv7Realtime`** プロファイル（`A32` と `T16`/`T32` のシームレスな Interworking、飽和／半語 DSP 演算、硬件 `SDIV`/`UDIV`、7 特権モード、CP15 8 領域 `PMSAv7` MPU）を完全サポートします。

- **2 命令インオーダ同時発行パイプライン**：0 ウェイト `ITCM` から毎サイクル 64 ビットをフェッチし、`ALU+ALU`、`DTCM Load/Store + ALU`、`ALU + 分岐` ペアをデータ／フラグハザードなしに単一サイクルで同時実行・リタイアします（`DTCM` Store-to-Load 4 バイトフォワーディング内蔵）。
- **7 モード＆専用バンク `FIQ`**：`FIQ` 専用の `R8_fiq–R14_fiq` によりスタック退避なしで即時応答を実現し、`SRS`/`RFE` および `LDM^`/`STM^` を完全実装しています。
- **CP15 8 領域 `PMSAv7` ハードウェア MPU**：`Region 7 > ... > Region 0` 優先度オーバーライド、`DRSR.SRD` 8 サブ領域マスク、`XN` 実行禁止 Prefetch Abort (`IFSR`/`IFAR`) および正確な Data Abort (`DFSR`/`DFAR`) からの復帰をサポートします。

---

## 2. FPGA 実機（Mizar Z7 `xc7z020-2`）および全 4 関門検収実績

- **Mizar Z7 実機 JTAG 検証**：`22,002` Slice LUT (`41.36%`)、`2,819` FF (`2.65%`)、`10` DSP48E1、`WNS +18.235 ns`、`0xA704CAFE` **PASS**、**実測カーネル `1.602 IPC`**（理論ピーク `2.000 IPC`）。
- **Gate 1（7 モード＋多重 `FIQ>IRQ>SVC>USR` 負荷試験）**：`2,865` 回の非同期 `FIQ` ＋ `1,164` 回の `IRQ` ＋ `800` 回の `SVC` でレジスタ干渉ゼロ（`failures = 0`）。
- **Gate 2（8 領域 `PMSAv7` MPU 違反／復帰試験）**：`9/9` サブテスト完全通過。
- **Gate 3（公式 EEMBC CoreMark 1.0 ＆ 未改変 FreeRTOS V11.1.0 `ARM_CRx_No_GIC`）**：
  - **CoreMark (`A32` `-marm -O3`)**：**`3.9183 CoreMark/MHz`**（`1.111 IPC`、`OFFICIAL CRC PASS 0x72be`）；
  - **CoreMark (`T32` `-mthumb -O3`)**：**`3.7447 CoreMark/MHz`**（`1.080 IPC`、コードサイズ `23.0%` 削減）；
  - **FreeRTOS Interworking**：`-marm` カーネルによる `-mthumb` タスク群のプリエンプティブスケジューリング完全動作。
- **Gate 4（`10,511` サンプル `FIQ` 最悪応答遅延 WCET / ジッタ）**：`ext_fiq` アサートから `0x1C` ベクタ命令発行まで **`Min = 1 サイクル`、`Max = 10 サイクル`、`Avg = 2.43 サイクル`、`Jitter = 9 サイクル`**。詳細仕様は[中国語完全版マニュアル](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md)をご参照ください。
