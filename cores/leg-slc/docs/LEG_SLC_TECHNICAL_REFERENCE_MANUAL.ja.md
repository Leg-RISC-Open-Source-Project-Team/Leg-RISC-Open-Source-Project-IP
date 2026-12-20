# LegSLC テクニカルリファレンスマニュアル

> **バージョン**：`Leg2026-24` · **VLNV**：`leg:interconnect:leg_slc:1.0.0` · **ライセンス**：`Apache-2.0`  
> **言語**：[简体中文](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [English](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · **日本語**

---

## 1. 概要

`LegSLC`（`cores/leg-slc/rtl/leg_slc.sv`）は、Leg RISC オープンソースプロジェクトが独立 IP として公開する**クリーンルーム設計・パラメータ化可能な共有システムレベルキャッシュ（L3 SLC）相互接続 IP** です。マルチコアプロセッサ群（`Radix-Max9Performance` / `Radix-Max9Ultra` や `LegSCU` 接続クラスタ、DMA マスタ）と外部 DRAM の間に配置され、ラウンドロビン調停・ライトバック／ライトアロケートキャッシュ・非キャッシュ領域バイパス・1 サイクル対向スヌープ無効化ブロードキャストを提供します。

`Radix-Max9Performance` または `Radix-Max9Ultra` で `L3_KB = 0` を指定するとコア内蔵 L3 が自動バイパスされ、複数コアで外部 `LegSLC` を共有できます。

---

## 2. パラメータ

| パラメータ | 型 | 既定値 | 説明 |
| :--- | :--- | ---: | :--- |
| `NUM_MASTERS` | `int` | `4` | 上位マスタポート数（`1..8`）、ラウンドロビン公平調停 |
| `SLC_KB` | `int` | `256` | SLC 総容量（KiB：`16` / `64` / `256` / `1024` など） |
| `WAYS` | `int` | `4` | セット連想ウェイ数（無効ウェイ優先割当＋セット別ラウンドロビン置換） |
| `LINE_BYTES` | `int` | `32` | ラインサイズ（バイト、4 の 2 べき倍数：`16` / `32` / `64` など） |
| `CACHEABLE_HI4` | `logic [3:0]` | `4'h4` | キャッシュ対象物理アドレス上位 4 ビット（それ以外はバイパス） |

---

## 3. ポート仕様

| グループ | 信号名 | 方向 | 幅 | 説明 |
| :--- | :--- | :---: | :--- | :--- |
| クロック・リセット | `clk`, `rst_n` | In | `1` | 立ち上がりクロック、負論理非同期リセット |
| 上位マスタ | `m_req`, `m_we` | In | `[NUM_MASTERS-1:0]` | 各マスタのリクエスト・ライトイネーブル |
| 上位マスタ | `m_be` | In | `[NUM_MASTERS-1:0][3:0]` | バイトイネーブル（部分バイト書き込み対応） |
| 上位マスタ | `m_addr`, `m_wdata` | In | `[NUM_MASTERS-1:0][31:0]` | 物理アドレス・32 ビット書き込みデータ |
| 上位マスタ | `m_ready`, `m_rvalid` | Out | `[NUM_MASTERS-1:0]` | 受付ハンドシェイク・完了／リード有効パルス |
| 上位マスタ | `m_rdata` | Out | `[NUM_MASTERS-1:0][31:0]` | リード応答データ |
| スヌープ通知 | `snoop_valid`, `snoop_paddr` | Out | `[NUM_MASTERS-1:0]` / `[31:2]` | コヒーレント書き込み時の 1 サイクル対向無効化通知 |
| 下位メモリ | `mem_req`, `mem_we`, `mem_be`, `mem_addr`, `mem_wdata` | Out | `1`/`1`/`4`/`32`/`32` | 下位 DRAM / RAM 向け 32 ビットビート要求 |
| 下位メモリ | `mem_ready`, `mem_rvalid`, `mem_rdata` | In | `1`/`1`/`32` | バックプレッシャおよび待機サイクル対応 |
| MMIO 制御 | `reg_we`, `reg_addr`, `reg_wdata`, `reg_rdata` | In/Out | `1`/`8`/`32`/`32` | 制御・テレメトリレジスタ窓口 |
| テレメトリ | `perf_hits`, `perf_misses`, `perf_evictions`, `perf_snoops`, `maint_busy` | Out | `32` × 4 / `1` | ハードウェアカウンタおよび保守ビジー信号 |

---

## 4. MMIO レジスタマップ

| オフセット | レジスタ名 | 権限 | 初期値 | 説明 |
| :--- | :--- | :---: | :--- | :--- |
| `+0x00` | `SLC_CTRL` | R/W | `0x0000_0001` | `bit[0]`: SLC 有効（既定 1）、`bit[1]`: 強制ライトスルー |
| `+0x04` | `SLC_CONFIG` | RO | エンコード値 | `{SLC_KB[15:0], WAYS[7:0], LINE_BYTES[7:0]}` |
| `+0x08` | `SLC_MAINT` | WO | `0x0000_0000` | `bit[0]=1`: 全無効化（1 サイクル）、`bit[1]=1`: 全クリーン＋無効化（処理中 `maint_busy=1`） |
| `+0x10` | `SLC_HITS` | RO | `0x0000_0000` | ヒット数 |
| `+0x14` | `SLC_MISSES` | RO | `0x0000_0000` | ミス数 |
| `+0x18` | `SLC_EVICTIONS` | RO | `0x0000_0000` | ダーティ追い出し／フラッシュ書き戻し数 |
| `+0x1C` | `SLC_SNOOPS` | RO | `0x0000_0000` | 対向スヌープブロードキャスト数 |

---

## 5. 単体検証結果

`tb/tb_leg_slc.sv`（4 マスタ・16 KiB・4 ウェイ・32B ライン・5 サイクルに 1 回のバックプレッシャ環境）で以下を全件検証済みです：
- `SLC_CONFIG` 読み出し、コールドミス充填とマスタ間共有ヒット、部分バイト書き込み（`4'b0110`）＋スヌープ通知、5 ウェイ競合によるダーティ書き戻し、非キャッシュ MMIO バイパス、200 回のランダム多マスタ負荷試験、`SLC_MAINT=0x2` 全フラッシュ後の 64 KiB DRAM 全ワード照合。

Vivado XSIM および Verilator（`-Werror-WIDTH -Werror-LATCH`）で通過：`LEG_SLC PASS hits=106 misses=103 evictions=79 snoops=117`。
