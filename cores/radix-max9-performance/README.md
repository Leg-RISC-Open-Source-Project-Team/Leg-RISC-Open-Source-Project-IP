# Leg Radix-Max9Performance · Legv7Max

[EN](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max9_performance_core.sv)

![Leg Radix-Max9 Series Microarchitecture](../../assets/max9_architecture.png)

32-entry ROB with four 12-entry partitioned issue queues (integer, branch, multiply/VFP, LSU). Supports speculative non-head loads, 8-entry store-address disambiguation (`[addr, addr+7]`), [8-entry store buffer, and 4-entry MSHR](../../verification/legv7max/LSU.md).

2-wide decode, dispatch, and retirement; up to 4-issue per cycle. Independent branch port enables parallel integer and branch execution. Integrates pipelined FP32/FP64 `VFPv3-D16` (`CDB2`) and decoupled Radix-4/Radix-16 `DIV`/`SQRT` (`CDB4`).

192-bit 5-table TAGE-SC-L predictor (4/12/36/96/192-bit histories) + 256-entry BTB + 8-deep RAS + 16-set 2-way DSB μop cache. The 128-bit prefetcher looks ahead up to four lines prioritizing predicted targets (only asserts `pf_ready` for side-effect-free instruction memory).

[XSIM + QEMU](../../verification/legv7max/) · 54,287/54,287 · Peak 2.00 IPC · CoreMark 4.84 CM/MHz (0-wait) / 4.41 (sync) · FP64 `nbody` 0.827 IPC (6.00×)

## Standalone Build

Run `python verification/legacy/smoke.py radix-max9-performance` from the repository root (defaults to XSIM; set `LEG_SIM=verilator` for Verilator CI). Checks reset boot, 32-entry ROB, register dependencies, and a full 32-bit store. Source order is defined in [radix_max9_performance.core](radix_max9_performance.core).

[Build & Smoke CI](../../.github/workflows/ci.yml) · [51-Case Lockstep & Trap Verification](../../.github/workflows/legv7max.yml)
