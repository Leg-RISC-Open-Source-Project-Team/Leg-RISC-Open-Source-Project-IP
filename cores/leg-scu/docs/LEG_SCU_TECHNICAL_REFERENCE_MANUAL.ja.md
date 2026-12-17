# LegSCU クリーンルーム マルチコア・スヌープ制御ユニット (SCU) 技術マニュアル

> **プロジェクト**：`Leg RISC Open Source Project` · **リリース**：`Leg2026-11` · **モジュール**：`leg_scu`（`rtl/leg_scu.sv`）

`LegSCU` は 1〜8 コア SMP クラスタ向けの独立再利用可能なクリーンルーム・キャッシュ一貫性制御 IP です。1サイクルのライトスルー L1 D-Cache スヌープ無効化ブロードキャスト、ラウンドロビン調停付きグローバル `LDREX`/`STREX` 排他モニタ、および標準 `PERIPHBASE + 0x0000` レジスタインタフェースを備え、4コア `Radix-Max0` プリエンプティブ SMP OS（`4,540` 回のハードウェアスヌープ無効化）とデュアルコア `Radix-Max0Performance` の双方で 100% 検証済みです。
