# LegFabric-MC マルチコア相互接続 IP および 2〜4コア Radix-Embedded3 クラスタ技術マニュアル

> **プロジェクト**：`Leg RISC Open Source Project` · **IP**：`LegFabric-MC`（`Leg2026-9`、`Apache-2.0`）

`LegFabric-MC`（`rtl/leg_fabric_mc.sv`）は、2〜8コア構成に対応するクリーンルーム設計の共有メモリ型マルチコア相互接続 IP です。4バンク・ワードインタリーブ共有 SRAM（ラウンドロビン調停＋同サイクル書き込みフォワーディング）、グローバル排他モニタ（`LDREX`/`STREX`）、32個のハードウェア原子スピンロック（`0x5000_0100`）、コア間割り込み（IPI ドアベル、`0x5000_0200`）、セカンダリコア起動制御（`CORE_BOOT_ENABLE`）を備え、2コア（`1.609 IPC`）・3コア（`2.445 IPC`）・4コア（`3.298 IPC`）の `Radix-Embedded3` クラスタ検証および **Mizar Z7（`xc7z020clg400-2`）実機 FPGA 4コア JTAG 検証**（`48,834 / 53,200` LUTs、`7,767` FFs、`16` DSP48E1、`WNS = +17.831 ns`、`Sig = 0x4D435041 'MCPA'`、`Active Mask = 0xF`、スピンロック `1600/1600`、グローバル `LDREX/STREX` `4800/4800`、実機 `3,009,090` 命令完走、`Err = 0`）を 100% パスしています。
