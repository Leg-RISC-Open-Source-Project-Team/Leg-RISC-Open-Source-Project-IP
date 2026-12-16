# Radix-Embedded0 (M0) および Radix-Embedded0Plus (M0+) 技術リファレンスマニュアル

> **プロジェクト**：`Leg RISC Open Source Project` · **プロファイル**：`Legv6Embedded`（`Leg v7` 下位互換設計） · **リリース**：`Leg2026-9`

- **`Radix-Embedded0` (`CPUID = 0x4C06_C200`)**：3段インオーダパイプライン（実測 `0.807 IPC`）、2ビット優先度（`0xC0`）32入力 `LegVIC`、`-mcpu=cortex-m0 -mthumb` バイナリ完全互換（`0xE600CAFE` PASS）。
- **`Radix-Embedded0Plus` (`CPUID = 0x4C06_C601`)**：**2段ゼロバブル・パイプライン**（分岐ペナルティ削減により単コア **`0.977 IPC`**、デュアルコア **`1.906 IPC`**）、SRAM 再配置対応 **`SCB->VTOR`**、**1サイクル高速 `IOPORT`（`0xD000_0000` 原子 `SET`/`CLR`/`XOR`）**、**8領域 `PMSAv6` MPU**、および RP2040 クラスの**デュアルコア `LegFabric-MC` MCU SoC**（`0xE60BCAFE` PASS）。
