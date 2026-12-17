# Radix-Max0Performance (Cortex-A7-Class `Legv7Max` Partial Dual-Issue SMP Processor) TRM

> **Project**: `Leg RISC Open Source Project` · **Profile**: `Legv7Max` · **MIDR**: `0x4C0F_C075` · **Release**: `Leg2026-11`

`Radix-Max0Performance` upgrades `Radix-Max0` to the full **`Legv7Max` (ARMv7-A / Cortex-A7-class)** architecture with a **96-bit cross-boundary fetch window**, **asymmetric restricted dual-decoder** (`rtl/radix_max0_perf_dual_decoder.sv`), and **in-order partial dual-issue pipeline** (`rtl/radix_max0_perf_core.sv`: Pipe 0 Full ALU/MAC/DIV + Pipe 1 Lightweight ALU + `MOVW+MOVT` 1-cycle fusion + Branch Folding + Single LSU + `VFPv3-D16` + 2-level `VMSAv7` MMU with `TTBR0/TTBR1/ASID`).

- **QEMU `-cpu cortex-a7` Lockstep**: `278,487 / 278,522` bit-level checks (`99.9874%`, `23/26` suites `100.000%` zero-diff including `a7_a_mmu` `245/245`), `1,499` dual-issue pairs, **`1.560` Single-Core IPC** on A32/T32 C kernels.
- **Dual-Core Coherent SMP (`NUM_CORES = 2`)**: `0xA702CAFE` PASS (`MIDR = 0x4C0FC075`, `SCU_CFG = 0x31`, `LegSCU` write-snoop coherency, `LegDIC` `SGI`/`PPI #29`, `SVC` + 4KB `COW`, `LDREX/STREX = 600/600`, `VFPv3 = 1212.0f`, `2,791` dual-issue pairs).
