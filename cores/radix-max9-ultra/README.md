# Leg Radix-Max9Ultra · Legv7Max

[EN](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max9_ultra_core.sv)

![Leg Radix-Max9 Series Microarchitecture](../../assets/max9_architecture.png)

64-entry ROB with four 16-entry partitioned issue queues (integer, branch, multiply/VFP, LSU). Supports speculative non-head loads, 8-entry store-address disambiguation (`[addr, addr+7]`), [16-entry store buffer, and 8-entry MSHR](../../verification/legv7max/LSU.md).

128-bit fetch (4×A32 words) with 4-wide decode, dispatch, and retirement, plus two additional narrow integer lanes for up to 6-issue per cycle (4 INT + 1 MUL/VFP + 1 LSU). Thumb, page crossings, or legacy I-cache paths fall back cleanly to 2-wide. Integrates pipelined FP32/FP64 `VFPv3-D16` (`CDB2`) and decoupled Radix-4/Radix-16 `DIV`/`SQRT` (`CDB4`).

192-bit 5-table TAGE-SC-L predictor (4/12/36/96/192-bit histories) + 256-entry BTB + 16-deep RAS + 32-set 2-way DSB μop cache. The 128-bit prefetcher looks ahead up to four lines prioritizing predicted targets (only asserts `pf_ready` for side-effect-free instruction memory).

[XSIM + QEMU](../../verification/legv7max/) · 54,287/54,287 · Peak 4.00 IPC · CoreMark 5.36 CM/MHz (0-wait) / 4.54 (sync) · FP64 `nbody` 1.024 IPC (7.43×)

## Standalone Build

Run `python verification/legacy/smoke.py radix-max9-ultra` from the repository root (defaults to XSIM; set `LEG_SIM=verilator` for Verilator CI). Checks reset boot, 64-entry ROB, register dependencies, and a full 32-bit store. Source order is defined in [radix_max9_ultra.core](radix_max9_ultra.core).

[Build & Smoke CI](../../.github/workflows/ci.yml) · [51-Case Lockstep & Trap Verification](../../.github/workflows/legv7max.yml)
