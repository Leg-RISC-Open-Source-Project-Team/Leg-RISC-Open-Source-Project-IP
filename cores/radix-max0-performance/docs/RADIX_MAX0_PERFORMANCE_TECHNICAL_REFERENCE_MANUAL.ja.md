# Radix-Max0Performance（Cortex-A7 相当 `Legv7Max` 部分2命令発行 SMP プロセッサ）技術マニュアル

> **プロジェクト**：`Leg RISC Open Source Project` · **プロファイル**：`Legv7Max` · **MIDR**：`0x4C0F_C075` · **リリース**：`Leg2026-23`

`Radix-Max0Performance` は `Radix-Max0` を完全な **`Legv7Max`（Cortex-A7 クラス）** へ引き上げた高効率マルチコア応用プロセッサです。96-bit フェッチ窓、非対称制限付き2命令デコーダ、およびインオーダ部分2命令発行パイプライン（`ALU+ALU` / `MOVW+MOVT` 融合 / 分岐フォールディング / `LSU+ALU`）を備え、QEMU `-cpu cortex-a7` ロックステップ（26/26、278,710/278,710、`100%`、`1,468` 回の部分2発行、単コア熱核 `1.560 IPC`）およびデュアルコア SMP クラスタ検証（`0xA702CAFE`、`2,791` 回の部分2発行）をパスしています。
