# Leg Radix-Embedded0Plus — Leg v6 (M0+ Series) 2-Stage Core & Dual-Core RP2040-Class MCU SoC

- **RTL**: [`rtl/radix_embedded0plus_core.sv`](./rtl/radix_embedded0plus_core.sv) · [`rtl/radix_embedded0plus_dual_mcu_soc.sv`](./rtl/radix_embedded0plus_dual_mcu_soc.sv)
- **TRM**: [**简体中文**](./docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語**](./docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md)
- **Verified**: `-mcpu=cortex-m0plus -mthumb -O2` (`CPUID = 0x4C06_C601`, **`0.977` Single-Core IPC / `1.906` Dual-Core IPC**, SRAM `VTOR` relocation, 1-Cycle Fast `IOPORT`, 8-Region `PMSAv6` MPU fault catch, signature `0xE60BCAFE`).
