# LegSCU — Clean-Room 1–8 Core Snoop Control Unit Interconnect IP

> **Project**: `Leg RISC Open Source Project` · **Release**: `Leg2026-11` · **License**: `Apache-2.0`  
> **Technical Reference Manual**: [**English**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [**简体中文**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md)

`LegSCU` (`rtl/leg_scu.sv`) is a clean-room, parameterized 1–8 core cache coherency Snoop Control Unit designed for `Radix-Max0`, `Radix-Max0Performance`, and `Radix-Max9` multi-core clusters:

- **Patent-cleared write-through snoop invalidation**: Whenever any core writes to the shared coherent region, `LegSCU` broadcasts `snoop_paddr` in a single cycle and asserts `snoop_valid[c]` to peer cores with `ACTLR.SMP && SCTLR.C` enabled, invalidating stale L1 D-Cache lines with zero-cycle latency without touching 2029+ MOESI dirty-migration patents.
- **Centralized global exclusive monitor (`LDREX`/`STREX`/`CLREX`)**: Built-in round-robin arbitration for same-cycle `STREX` conflicts and automatic reservation invalidation on peer writes.
- **Standard `PERIPHBASE + 0x0000` register window**: Implements `SCU_CTRL`, `SCU_CONFIG`, `SCU_CPU_PWR` (secondary core reset release), `SCU_INV_ALL`, and hardware telemetry counters.

```powershell
xvlog -sv rtl/leg_scu.sv tb/tb_leg_scu.sv
xelab tb_leg_scu -s sim_leg_scu
xsim sim_leg_scu -runall
```
