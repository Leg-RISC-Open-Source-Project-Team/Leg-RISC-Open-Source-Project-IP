# Radix-Max0 — 1–4 Core Cache-Coherent SMP Processor Cluster (`Leg v6` / `Legv6SMP`)

- **RTL**: [`rtl/radix_max0_core.sv`](./rtl/radix_max0_core.sv) · [`rtl/radix_max0_a32_decoder.sv`](./rtl/radix_max0_a32_decoder.sv) · [`rtl/radix_max0_cluster.sv`](./rtl/radix_max0_cluster.sv)
- **TRM**: [**简体中文**](./docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語**](./docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md)
- **Verified**: 4-Core Coherent SMP (`-mcpu=mpcore -mfpu=vfp -O2`, `MIDR = 0x4C0F_B024`, `PERIPHBASE = 0x1F00_0000`, `SCU_CFG = 0xF3`, `1,813` L1 D$ snoop invalidations, `2.706 Cluster IPC`, signature `0x114CCAFE`).
