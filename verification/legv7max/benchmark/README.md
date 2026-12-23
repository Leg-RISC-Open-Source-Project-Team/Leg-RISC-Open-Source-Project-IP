**English** · [简体中文](./README.zh.md)

# CoreMark, FP64 N-Body, TAGE & OpenHW CVA6 Benchmarks

Identical A32 binary, XSIM zero-wait RAM, default memory configuration. Every core retires 295,635 instructions inside the timed region.

| Core | Cycles / Iter ↓ | IPC | Est. CoreMark/MHz ↑ |
| --- | ---: | ---: | ---: |
| Max0Plus | 308,830 | 0.957 | 3.238 |
| Max9Performance | 206,467 | 1.432 | 4.843 |
| Max9Ultra | 186,669 | 1.584 | 5.357 |

Built with Arm GCC 14.2.1 (`-O2 -marm -march=armv7-a -mtune=cortex-a9 -mfloat-abi=soft`), performance seeds `0, 0, 0x66`, 2,000 B dataset. All five CRCs match `e9f5 e714 1fd7 8e3a e714`. Estimated CoreMark/MHz equals `1,000,000 / cycles` (single-iteration RTL count; not an official 10-second EEMBC CoreMark submission).

## Long-History Branch Prediction (192-bit TAGE-SC-L)

Single branch PC alternating taken/not-taken with period `P`, 4,096 warmup iterations followed by 65,536 measured branches directly invoking the shared RTL predictor:

| Period | Base Table Mispredicts | TAGE-SC-L Mispredicts | 192-bit Table Providers |
| ---: | ---: | ---: | ---: |
| 4 | 49,152 | 0 | 0 |
| 12 | 21,846 | 0 | 0 |
| 32 | 8,192 | 0 | 0 |
| 64 | 4,096 | 0 | 0 |
| 96 | 2,730 | 0 | 683 |
| 192 | 1,366 | 0 | 683 |
| xorshift32 | 32,776 | 32,894 | 3 |

Random input accuracy is 49.84% (see [tage.json](tage.json) for per-table provider counts).

## Reproduction

Run from the IP repository root (requires Python 3, Arm GCC, and Vivado XSIM):

```sh
git clone https://github.com/eembc/coremark.git ../coremark
git -C ../coremark checkout 96a71e474305e2ba177bcc5427a46f5429582bc8
python verification/legv7max/benchmark/build.py ../coremark
python verification/legv7max/benchmark/sim.py plus
python verification/legv7max/benchmark/sim.py performance
python verification/legv7max/benchmark/sim.py ultra
python verification/legv7max/benchmark/tage.py
```

Set `LEG_STRICT=1` to verify binary SHA-256, loaded hex image, exact instruction count, all 5 CRCs, and cycle regression ceilings.

Set `LEG_OOO=1` to test the tagged out-of-order read port (cyclic 3/4/5/6-cycle latency, 1 word/cycle return, scoped to the RAM region in [LSU.md](../LSU.md)):

| Tagged OoO Read (`-march=armv7-a`) | Cycles / Iter | Read Reqs | Full Fwd | Partial Fwd | Flushed Drops | CRC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Max9Performance | 402,465 | 60,591 | 262 | 631 | 2,710 | 5/5 |
| Max9Ultra | 397,577 | 61,360 | 287 | 637 | 3,463 | 5/5 |

### Same-Latency Baseline Comparison & Stall Telemetry

| Core | Baseline (`5c44907`) | Current | IPC | DSB Hit Rate |
| --- | ---: | ---: | ---: | ---: |
| Max9Performance | 402,465 | 402,465 | 0.735 | 64.53% → 69.04% |
| Max9Ultra | 399,255 | 397,577 | 0.744 | 85.51% → 89.50% |

| Core | ROB Full | MSHR Full | SB Full | Slot-0 IQ Reject | LSU Scan Stop |
| --- | ---: | ---: | ---: | ---: | ---: |
| Max9Performance | 193,057 | 230 | 122 | 116 | 343,776 |
| Max9Ultra | 95,961 | 0 | 21 | 56,747 | 350,536 |

### Dhrystone 2.1

Arm GCC 14.2.1, A32, `-O2`, zero-wait RAM, 100 iterations (all globals/records/arrays/strings checked before exit):

| Max0Plus | Max9Performance | Max9Ultra |
| ---: | ---: | ---: |
| 58,104 | 46,857 | 43,717 |

```sh
git clone https://github.com/sifive/benchmark-dhrystone.git ../dhry
git -C ../dhry checkout 0ddff533cc9052c524990d5ace4560372053314b
python verification/legv7max/benchmark/dhry.py ../dhry ultra
```

### Hard-Float Double-Precision N-Body (`VFPv3-D16`)

Arm GCC 14.2.1, A32, `-O2 -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -fno-math-errno` (116 static VFP instructions, 0 soft-float `__aeabi_d*` calls), 5-body solar system integration for 500 steps (258,260–258,264 instructions). Initial and final orbital energy match the IEEE-754 double-precision reference to **0-ULP bit-exact** (`e0=0xbfc5a441459acc23`, `e1=0xbfc5a27f56d24110`, `FPSCR=0x00000010`).

With **pipelined FP64 OoO execution + 64-bit `vrat_hi` renaming + decoupled Radix-16 `VDIV`/`VSQRT` (14 cyc FP64 / 7 cyc FP32 on `CDB4`) + 8-entry Store-Address Disambiguation (full 8-byte `[addr, addr+7]` overlap check & strict unresolved-store stop)**:

| Core | Before (`Leg2026-26`) | After (`Leg2026-27`) | Speedup | IPC |
| --- | ---: | ---: | ---: | ---: |
| Max9 (16 ROB) | 1,883,095 (0.137 IPC) | **909,410** | **2.07×** | **0.284** |
| Max9Performance (32 ROB, 2-wide) | 1,872,626 (0.138 IPC) | **312,336** | **6.00×** | **0.827** |
| Max9Ultra (64 ROB, 4-wide) | 1,872,624 (0.138 IPC) | **252,086** | **7.43×** | **1.024** |

```sh
python verification/legv7max/benchmark/nbody.py ultra
```

### Same-Yardstick Open-Source RISC-V Comparison (OpenHW CVA6)

Identical unmodified CoreMark `96a71e47` (seeds `0, 0, 0x66`, 2,000 B dataset, GCC 14.2 `-O2`, all 5 CRCs `e9f5 e714 1fd7 8e3a e714`) on a **1-cycle synchronous SRAM** with same-cycle write-first forwarding (`LEG_SYNC=1` for Max9; `tb_cva6_obi.sv` OBI 1.6 SRAM for CVA6). CVA6 is pinned at `openhwgroup/cva6@bc70d82d`, compiled with xPack RISC-V GCC 14.2.0-3, and simulated on Verilator 5.54 (see [rv_ref/README.md](rv_ref/README.md)):

| Core | ISA / Config | 1-Cycle Sync SRAM Cycles ↓ | Retired Inst | IPC | Est. CM/MHz ↑ | CRC |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| OpenHW CVA6 `cv32a60x` (1-wide) | `rv32im` | 403,903 | 313,790 | 0.777 | 2.476 | 5/5 |
| OpenHW CVA6 `cv32a60x` (1-wide) | `rv32im_zba_zbb` | 395,539 | 303,041 | 0.766 | 2.528 | 5/5 |
| OpenHW CVA6 `cv32a60x` (1-wide) | `rv32imc_zba_zbb` | 367,395 | 303,041 | 0.825 | 2.722 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi` (2-wide) | `rv32im` | 271,513 | 313,790 | 1.156 | 3.683 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi` (2-wide) | `rv32im_zba_zbb` | 267,293 | 303,041 | 1.134 | 3.741 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi` (2-wide) | `rv32imc_zba_zbb` | 250,169 | 303,042 | 1.211 | 3.997 | 5/5 |
| **Max9Performance** (2-wide OoO, `LEG_SYNC=1`) | `armv7-a` (A32) | **226,990** | 295,635 | **1.302** | **4.405** | 5/5 |
| **Max9Ultra** (4-wide OoO, `LEG_SYNC=1`) | `armv7-a` (A32) | **220,212** | 295,635 | **1.342** | **4.541** | 5/5 |

> **Honest Caveat**: On equal per-cycle efficiency, `Max9Performance` leads 2-wide `CVA6 profile_perf32_obi` by **+19.6%** (`rv32im`) / **+17.8%** (`rv32im_zba_zbb`) / **+10.2%** (`rv32imc_zba_zbb`), and `Max9Ultra` leads by **+21.4% / +13.6%**. However, OpenHW CVA6 is a silicon-proven, timing-closed 6-stage core (~50–100+ MHz on XC7Z020 with full Sv32 Linux), whereas `Max9Performance` and `Max9Ultra` currently prioritize microarchitectural IPC and have not yet undergone deep high-Fmax FPGA pipelining or PRF separation. This table compares single-cycle microarchitectural efficiency only, not absolute board frequency or area. `NaxRiscv` (`9f452d50`) is pinned in [rv_ref/](rv_ref/) for future Scala/SpinalHDL generation; no NaxRiscv RTL cycles are claimed.

## Hardware Divide (`leg_fast_div`) & Reference Comparison

Max-series cores enable A32/Thumb-2 `SDIV`/`UDIV` under `PATENT_EPOCH=2026` using the modular Radix-4 + CLZ-skipping divider `cores/radix-max9/rtl/leg_fast_div.sv` (1-cycle fast path for `/0`, `|a|<|b|`, powers of 2; early trailing-zero exit; 2,455-vector unit test average **6.62 cycles**, worst **17 cycles**; `divide.py` 520/520 PASS across `base`/`performance`/`ultra`).

| Metric | Cortex-A5 | Cortex-A7 | Cortex-A9 | Cortex-A17 | Max0Plus | Max9Performance / Ultra |
| --- | --- | --- | --- | --- | --- | --- |
| Pipeline / Width | In-order 1W | In-order partial 2W | OoO 2W | OoO 2W multi-issue | In-order 1W | OoO 2W / 4W (`rat_hi` + non-head Load + SB fwd + 8B disambig) |
| HW `SDIV`/`UDIV` | No | Yes | No | Yes (Radix-4) | Yes | Yes (`leg_fast_div`, 1–17 cyc, avg 6.62) |
| Branch Predictor | Light BTB/BHT | 2-level + RAS | GHB + 4K BTB + RAS | Enhanced 2-level + RAS | Static/light | 192b TAGE-SC-L + 256 BTB + Loop + RAS (~2 cyc avg penalty) |
| CoreMark/MHz (Ideal/0-wait) | ~2.1–2.5 | ~2.5–3.2 | ~3.4–4.15 | ~4.5–4.8 | 3.24 | **4.84** (Perf) / **5.36** (Ultra) |
| CoreMark/MHz (Wait/Latency) | L1 miss stalled | In-order stall | 4-entry LFB | Non-blocking LSU + L2 | 0-wait only | `LEG_SYNC=1`: **4.41 / 4.54**; `LEG_OOO=1` (3–6 cyc): **2.49 / 2.52** |
| Known Trade-offs | Lowest power | In-order limit | No HW divide | Deeper pipe / area | Single issue | Commit-time branch flush; `LEG_OOO=1` single-word return port bandwidth |
