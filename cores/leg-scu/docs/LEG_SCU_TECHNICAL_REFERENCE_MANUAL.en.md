# LegSCU Clean-Room Multi-Core Snoop Control Unit (SCU) Technical Reference Manual

> **Project**: `Leg RISC Open Source Project` · **Release**: `Leg2026-11` · **Module**: `leg_scu` (`rtl/leg_scu.sv`)

`LegSCU` is a clean-room, vendor-neutral SystemVerilog-2012 **1..8 core Snoop Control Unit IP** providing:
1. **1-Cycle Hardware Write-Through L1 D-Cache Snoop Invalidation** (`snoop_valid[c]` + `snoop_paddr`) for all peer cores with `ACTLR.SMP && SCTLR.C`, verified across **4-Core `Radix-Max0` `LegSMP-OS` (`4,540` snoop invalidations across `473` cross-CPU migrations)** and **Dual-Core `Radix-Max0Performance`**;
2. **Centralized Multi-Core Global `LDREX`/`STREX`/`CLREX` Exclusive Monitor** with rotating Round-Robin same-cycle tie-breaking and store-snoop invalidation;
3. **Standard `PERIPHBASE + 0x0000` Register Map**: `SCU_CTRL (+0x00)`, `SCU_CONFIG (+0x04)`, `SCU_CPU_PWR (+0x08)`, `SCU_INV_ALL (+0x0C)`, `SCU_SNOOP_BCASTS (+0x10)`, `SCU_EXCL_COMMITS (+0x14)`, `SCU_EXCL_COLLISIONS (+0x18)`.
