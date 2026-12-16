# Radix-Embedded0 (M0) & Radix-Embedded0Plus (M0+) Technical Reference Manual

> **Project**: `Leg RISC Open Source Project` · **Profile**: `Legv6Embedded` (Engineered on the backward-compatible `Leg v7` foundation) · **Release**: `Leg2026-9`

- **`Radix-Embedded0` (`CPUID = 0x4C06_C200`)**: 3-stage in-order pipeline (`0.807 IPC`), 2-bit `0xC0` priority `LegVIC` (32 IRQs + `SVC`/`PendSV`/`SysTick`), verified with `-mcpu=cortex-m0 -mthumb` in both `Leg v7` upward-compatible and strict `v6-M` modes (`0xE600CAFE`).
- **`Radix-Embedded0Plus` (`CPUID = 0x4C06_C601`)**: True **2-stage zero-bubble pipeline** (`0.977` single-core IPC / `1.906` dual-core IPC), **relocatable `SCB->VTOR`** (ROM & SRAM), **1-cycle dedicated `IOPORT` (`0xD000_0000` atomic `SET`/`CLR`/`XOR`)**, **8-region `PMSAv6` hardware MPU** (`0xE000_ED90..0xE000_EDA0`), and a turnkey **RP2040-class Dual-Core `Radix-Embedded0Plus` + `LegFabric-MC` MCU SoC** (`0xE60BCAFE`).
