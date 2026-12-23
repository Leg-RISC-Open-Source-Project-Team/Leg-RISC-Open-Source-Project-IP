**English** · [简体中文](./README.zh.md)

# Legv7Max · XSIM / Verilator + QEMU Lockstep

[Out-of-Order LSU & Interface](LSU.md) · [CoreMark, FP64 N-Body, TAGE & CVA6 Benchmarks](benchmark/)

Run from the IP repository root. Requires Python 3.9+, Arm GNU Embedded (`arm-none-eabi-gcc`), `qemu-system-arm`, and Vivado XSIM (or set `LEG_SIM=verilator` with Verilator 5.54). All tools must be in `PATH`.

```bash
LEG_RANDOM=1 python verification/legv7max/run.py
```

| Core | Decode Width | Peak Observed Issue | Retire Width | 1,024 Independent ADDs | Instruction-by-Instruction Match |
|---|---:|---:|---:|---:|---:|
| Max0Plus | 1 | 1 | 1 | 1,024 cycles | 54,156 / 54,156 |
| Max9Performance | 2 | 4 | 2 | 512 cycles | 54,287 / 54,287 |
| Max9Ultra | 4 | 6 | 4 | 256 cycles | 54,287 / 54,287 |

## Reading the Results

- `Max9Performance` and `Max9Ultra` run 51 suites (including `fp64`/`fp64_flags`/`fp64_mem`/`fp64_alias`, 54,287 instructions); `Max0Plus` runs 47 suites (54,156 instructions); the 16-entry ROB `Max9` runs 33 suites (50,202 instructions). `LEG_RANDOM=1` adds 16 fixed-seed A32/Thumb-2 random ALU + mixed-width memory streams and carry-flag loops. QEMU `cortex-a9` serves as the shared 32-bit architectural reference, verifying initial state, per-step PC, `R0–R15`, `CPSR`, `S0–S31`, `FPSCR`, trace length, and termination PC. Intermediate states of multi-retire packets are reconstructed from the ROB; the final instruction reads architectural state directly.
- `peak` executes 1,088 independent ADDs and measures a 1,024-instruction window after ≥32 warmup instructions (total runtime 1,088 / 547 / 275 cycles; zero-wait microbenchmark, not application IPC).
- `ports` wakes multiple consumers from a multiply; Ultra issues 4 INT + 1 MUL + 1 Load in the same cycle. Issue counts include speculative execution; retire counts include only committed instructions.
- `pattern` exercises alternating branches and loop exits. `Max9Performance` logs 192 A32 direct branches, 7 redirects, and 1 tagged-table hit; `Max9Ultra` (deeper 4-wide speculation window) logs 40 redirects and 61 tagged hits.
- Every suite compares the full 4 KiB vector area and 256 KiB RAM byte-for-byte after completion and records CRC32.

[Results JSON](results.json) · [Runner](run.py) · [Comparator](compare.py)

Fresh outputs are stored under `build/`. To re-verify existing traces without re-simulating, run `python verification/legv7max/run.py check`.

[mix.c](mix.c) compiled with Arm GCC `-O2` (64 rounds unsigned arithmetic): `Max0Plus` takes 458 cycles; `Max9Performance` takes 334 cycles (A32) and `Max9Ultra` takes 333 cycles (A32), with Thumb-2 at 458 inst / 457 cycles (1.00 IPC).

## A32 & Thumb-2 Regression Coverage

| Suite | Coverage |
| --- | --- |
| `v7_order` · `v7_excl` | `DMB` / `DSB ISH`, `ISB`, byte and halfword exclusive accesses |
| `v7_pair` · `v7_stack` | `LDRD` / `STRD` with writeback, `VMSR` / `VMRS`, `VABS`, `VPUSH` / `VPOP` and `SP` |
| `v7_ext` · `v7_mac` | Extend & rotate, `REV16`, `REVSH`, `RBIT`, `MLS`, `UMLAL`, `SMLAL` |
| `v7_dsp` · `v7_it` | `SMULxy`, `SMLAxy` with sticky `Q` flag, conditional `BX` after Thumb `IT` |
| `fp64` · `fp64_flags` · `fp64_mem` · `fp64_alias` | Full IEEE-754 `VFPv3-D16` (pipelined FP32/FP64 arithmetic, decoupled Radix-16 `VDIV`/`VSQRT`, `VCVT`/`VCVTR`, 4 rounding modes, 5 sticky `FPSCR` flags, CP11 `VLDR`/`VSTR`/`VLDM`/`VSTM`/`VPUSH`/`VPOP`, plus 8-byte `[addr, addr+7]` cross-width store-load aliasing and unresolved-store strict blocking) |

## ROB & Trap Verification

`fill` runs 192 consecutive loads to verify 32-entry and 64-entry ROB wrap-around. `page` starts 8 bytes before a page boundary to test Ultra narrowing. `line` crosses a 16 B boundary with 4 ADDs checking RAW/WAW. `slot4` verifies 4th-slot branch fallback to 2-wide. `mixed`, `switch`, and `patch` cover predication, dependencies, ISA switching, and self-modifying `DSB`/`ISB`.

Each big core also runs 11 directed RTL trap tests (undefined encoding, `SVC`, and Data Abort placed in slots 2/3/4 of an aligned group behind a full ROB, IRQ assertion at full ROB drain, and L1 descriptor-invalid Prefetch Abort), checking `LR`, `SPSR`, rename tables, ROB rollback, and zero wrong-path writes.

## Branch & Memory Stress

Each big core executes 4,096 rounds of `xorshift32` conditional branches (8,192 direct branches): `Max9Performance` records 2,071 redirects / 4,082 tagged hits (49.83%, avg 2.00 lost cycles); `Max9Ultra` records 2,046 redirects / 4,091 tagged hits (49.94%, avg 2.00 lost cycles). See [stress.json](stress.json).

`memory` runs 122 instructions (96 loads/stores) under injected wait states on head memory operations (step-by-step state and RAM checked at every latency):

| Extra Wait Cycles | Total Cycles | IPC |
|---|---:|---:|
| 0 | 123 | 0.992 |
| 10 | 1,083 | 0.113 |
| 30 | 3,003 | 0.041 |
| 60 | 5,883 | 0.021 |
| LFSR 0–63 | 3,102 | 0.039 |

## XC7Z020 Single-Core Synthesis (OOC)

Vivado 2026.1, `xc7z020clg400-2`, standalone out-of-context synthesis (10 ns target not met):

| Core | LUT | FF | BRAM | DSP | WNS (ns) |
|---|---:|---:|---:|---:|---:|
| Max0Performance | 75,078 | 8,082 | 0 | 6 | −166.748 |
| Max0Plus | 38,210 | 5,026 | 0 | 6 | −158.639 |

Run `vivado -mode batch -source /path/to/synth.tcl -tclargs plus` in an empty build directory (or `baseline` / `performance` / `ultra`). Legacy Cortex-A7 lockstep details for `Max0Performance` are in [cortex_a7.json](cortex_a7.json) (26/26 suites).

## Max0Plus Dual-Core SMP Simulation

Clone [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/tree/main/socs/radix-max0-performance) and run `python verification/legv7max/plus_smp.py /path/to/SoC`. XSIM passes with signature `0xA702CAFE`, `LDREX`/`STREX` 600/600, 1× 4 KiB COW, 6 snoops, 16 page walks, 9,354 + 5,252 retired instructions in 9,490 cycles (**1.539 cluster IPC**).
