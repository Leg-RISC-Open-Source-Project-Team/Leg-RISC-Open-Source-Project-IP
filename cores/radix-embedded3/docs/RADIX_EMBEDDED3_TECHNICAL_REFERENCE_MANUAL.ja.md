# Legv7 `Radix-Embedded3` テクニカルリファレンスマニュアル（日本語リファレンス）

- **ワーキンググループ**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **格納パス**：`cores/radix-embedded3/` · **リリース**：**`Leg2026-4`** · **ライセンス**：`Apache-2.0`
- **言語切替**：[**简体中文（完全版 / Full Spec）**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · **日本語**

---

## 1. アーキテクチャ概要とクリーンルーム特許コンプライアンス

**`Radix-Embedded3`** は、標準 **IEEE 1800-2012 (SystemVerilog-2012)** のみでゼロからクリーンルーム設計されたベンダ非依存の 32 ビット・ハーバード型マイクロコントローラ IP コアです。上流の **`Legv7Embedded`** プロファイル（16/32 ビット混在 `T16`/`T32` 命令セット）を実装し、`arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb` でビルドしたベアメタルプログラムおよび**ソース未改変の公式 FreeRTOS-Kernel（`portable/GCC/ARM_CM3/port.c`）**がそのまま動作します。

- **RV32 非依存のネイティブ内部マイクロ命令（`leg_uop_t`）**：`NZCVQ` フラグ、`IT[7:0]` 条件実行ブロック、前後インデックス付きベース書き戻し、64 ビット乗算（`UMULL`/`SMULL`）、ハードウェア除算（`SDIV`/`UDIV`）をネイティブ実行します。
- **特許ゲート（`PATENT_EPOCH = 2026`）とクリーンルーム回避設計**：
  - 2024 年に満了した `US7178011B2`（Thumb-2 `IT` 条件実行ブロック）等の公知技術を活用しつつ、6 サイクル重複テールチェイニング専用ステートマシンや固定アドレス Bit-Band エイリアス回路を回避し、確定的な 8 ワード AAPCS 順次スタック退避／復帰マイクロシーケンサと `LDREX`/`STREX` で実装しています。
  - `PATENT_EPOCH = 2026` 時点で保護期間内の `v7E-M` SIMD／飽和 DSP 命令エンコーディングはデコーダで静的に隔離され、実行時に `HardFault (#3)` へ正確にトラップします。

---

## 2. 3 段ハーバード・パイプラインと性能指標

1. **命令フェッチ段 (`IF`)**：ワード整列アドレス `imem_addr` から連続 2 ワード（`imem_rdata_lo` / `imem_rdata_hi`）を同時取得し、ワード境界を跨ぐ 32 ビット `T32` 命令もストールなしで整列・供給します。
2. **デコード・レジスタ読み出し段 (`ID`)**：`legv7_t32_decoder` と汎用レジスタ `R0–R12`、`MSP`/`PSP`、`LR`、`PC` を並列読み出しします。
3. **実行・メモリアクセス段 (`EX/MEM`)**：バレルシフタ＋ALU＋乗除算器に加え、組み合わせ論理アドレス `dmem_raddr` による **0 ウェイト 1 サイクル `LDR`** と **直前ストアからの 4 バイト・レーン・フォワーディング（`STR -> LDR` バイパス）**を備えます。

- **理論ピーク IPC**：**`1.000 IPC`**
- **実測カーネル IPC**：**`0.879 IPC`**（`225 inst / 256 cyc`）
- **未改変 FreeRTOS V11.1.0 連続稼働 IPC**：**`0.724 IPC`**（割り込み退避／復帰オーバーヘッド込み）

---

## 3. 例外モデルと内蔵 `LegVIC`（`0xE000_E000` PPB レジスタマップ）

上位 4 ビット有効の **16 段階動的優先度調停（`PRIO_MASK = 8'hF0`）**、`BASEPRI` / `BASEPRI_MAX` / `PRIMASK` / `FAULTMASK` マスク制御、および `SCB->CCR.STKALIGN = 1`（8 バイト自動スタック整列・`xPSR[9]` 記録）を内蔵しています。`NVIC_IPR` へ `0xFF` を書き込んで読み戻すと正確に **`0xF0`** が返り、FreeRTOS `xPortStartScheduler()` の `configASSERT` チェックをそのまま通過します。

| アドレス | レジスタ名 | 種別 | リセット値 | 主な機能 |
| :---: | :--- | :---: | :---: | :--- |
| `0xE000_E010..E018` | `SYST_CSR` / `RVR` / `CVR` | R/W | `0x4` / `0` / `0` | 24 ビット `SysTick` タイマ（`COUNTFLAG` リードクリア、`CVR` 書き込みクリア対応） |
| `0xE000_E100` / `E180` | `NVIC_ISER0` / `ICER0` | R/W1S/C | `0x0000_0000` | 外部割り込み `IRQ7..IRQ0`（`#16..#23`）有効化／無効化 |
| `0xE000_E200` / `E280` | `NVIC_ISPR0` / `ICPR0` | R/W1S/C | `0x0000_0000` | 外部割り込み `IRQ7..IRQ0` ペンディング設定／解除 |
| `0xE000_E300` | `NVIC_IABR0` | RO | `0x0000_0000` | `IRQ7..IRQ0` アクティブ状態ビットマップ |
| `0xE000_E400..E404` | `NVIC_IPR0..IPR1` | R/W (Byte) | `0x0000_0000` | `IRQ0..IRQ7` バイト単位アクセス対応優先度レジスタ（上位 4 ビット有効） |
| `0xE000_ED00` | `SCB_CPUID` | RO | `0x4C07_C230` | クリーンルーム `Legv7 Radix-Embedded3` CPUID |
| `0xE000_ED04` | `SCB_ICSR` | R/W | `0x0000_0000` | `PENDSVSET` (`[28]`), `PENDSVCLR` (`[27]`), `VECTPENDING` (`[20:12]`), `VECTACTIVE` (`[8:0]`) |
| `0xE000_ED08` / `ED0C` | `SCB_VTOR` / `AIRCR` | R/W | `INIT_VTOR` / `0xFA05_0000` | ベクタテーブル再配置（128B 境界）／`VECTKEY=0x05FA` 付き `PRIGROUP` 設定 |
| `0xE000_ED14` | `SCB_CCR` | RO | `0x0000_0200` | `STKALIGN = 1`（例外突入時の 8 バイト境界自動整列） |
| `0xE000_ED1C` / `ED20` | `SCB_SHPR2` / `SHPR3` | R/W (Byte) | `0x0000_0000` | `SVCall` (`ED1F`)、`PendSV` (`ED22`)、`SysTick` (`ED23`) バイト優先度 |

---

## 4. 検証および FPGA 実機（Mizar Z7 `xc7z020-2`）稼働実績

- **QEMU 11.1.0 (`cortex-m3`) 命令単位ロックステップ検証**：`m3_t_nvic` スイートにて **106/106 ステップ（3,159/3,159 項目 = 100.000% 完全一致）**を達成。
- **Mizar Z7 (`xc7z020clg400-2`) 実機検証**：ベアメタル構成で `8,537` Logic LUT (`16.05%`)、`1,555` FF (`1.46%`)、`10` DSP48E1、`WNS +18.534 ns` を達成。16KB ROM + 16KB SRAM 統合 FreeRTOS MCU SoC 構成にて、未改変 FreeRTOS V11.1.0 が **実機上で連続 8,886,904 クロックサイクル無停止稼働**し、14/14 検収チェック完全通過（`0x3FFF`、`0x50415353 "PASS"`、キュー CRC `0x54F6A2B9` 完全一致、`IRQ1` 多重割り込み `869` 回、`HardFault = 0`）を実証済みです。詳細仕様は[中国語完全版マニュアル](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md)をご参照ください。
