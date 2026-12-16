# Leg11-MPCore（1〜4コア・キャッシュコヒーレント SMP クラスタ）技術リファレンスマニュアル

> **プロジェクト**：`Leg RISC Open Source Project` · **プロファイル**：`Legv6SMP`（`Leg v7` 下位互換基盤上の `ARM11 MPCore` クラス SMP） · **リリース**：`Leg2026-9`

`Leg11-MPCore` は、プライベートメモリ領域（`CBAR / PERIPHBASE = 0x1F00_0000`）に **`LegSCU`**（L1 Dキャッシュ書き込みスヌープ無効化＋4コア排他モニタ）、**`LegDIC`**（送信元×宛先×SGI番号の3次元 `SGI 0..15`、プライベートタイマ `PPI #29`、`SPI 32..63`）、2段 `VMSAv6/v7` MMU、ハードウェア VFP FP32 を統合した 1〜4コア SMP クラスタです。`-mcpu=mpcore -mfpu=vfp -O2` による 4コア SMP 検証で **`2.706 Cluster IPC`**、スヌープ無効化 `1,813` 回、VFP 演算一致（`0x114CCAFE` PASS）を達成しています。
