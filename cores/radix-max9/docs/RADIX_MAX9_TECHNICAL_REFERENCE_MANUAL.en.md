# Legv7 `Radix-Max9` Technical Reference Manual (TRM) — English Reference

- **Working Group**: Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **Processor Family**: **`Leg Radix`** (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)
- **Repository Path**: `cores/radix-max9/` · **Release**: **`Leg2026-7`** · **License**: `Apache-2.0`
- **Language Navigation**: [**简体中文（完整版 / Full Spec）**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · **English** · [**日本語**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 1. 2-Wide Out-of-Order Superscalar Microarchitecture

**`Radix-Max9`** is the flagship **32-bit 2-wide out-of-order superscalar application processor IP core** of the **`Leg Radix`** family, written in 100% vendor-neutral **IEEE 1800-2012 SystemVerilog** and paired with a complete **Zynq-7020 `S_AXI_HP0` (64 MB DDR3) Linux SoC** (`cores/radix-max9/linux_soc/`).

- **Frontend & Branch Prediction**: 64-bit fetch + 1993 McFarling `gshare` PHT & BTB + dual `A32`/`T32` variable-length decoders (`PATENT_EPOCH = 2026` static quarantine).
- **Tomasulo Renaming & 2-Wide Commit ROB**: 3-domain Register Alias Tables (16-entry integer `RAT`, 32-entry single-precision `VRAT`, condition-flag `FRAT`) feeding an **8-entry Smith-Pleszkun Reorder Buffer (ROB)** with **2-wide in-order retirement (`2.000` Peak IPC)** and zero-cycle-`MOV`-free execution (compliant with `US10528355B2` & `US11194577B2` red-lines).
- **4 Concurrent Execution Pipes**:
  - `Pipe 0 (CDB0)` & `Pipe 1 (CDB1)`: Dual 1-cycle out-of-order integer/branch ALUs;
  - `Pipe 2 (CDB2)`: 32/64-bit multiplier/divider & **32-register IEEE-754 `VFPv3-D16` FPU** (with `FPEXC.EN` lazy context-switching trap to `MODE_UND` + `VLDM`/`VSTM`);
  - `Pipe 3 (LSU)`: L1 D$ + **8-entry `ASID`-tagged unified TLB + 2-level hardware `VMSAv7` Page Table Walker (`1MB Section` & `4KB Small Page`)**.

---

## 2. CP15 `VMSAv7` MMU & Linux Kernel Privilege Support

The `linux_soc/rtl/max9_core.sv` configuration implements the full CP15 & A32 exception architecture required by mainline ARMv7-A Linux:
- **Identification & Cache Geometry**: `MIDR = 0x4C0FC092`, `CTR = 0x8333C003`, `MPIDR = 0xC0000000`, `CLIDR`, `CCSIDR`, `CSSELR`, `ID_PFR0/1`, `ID_MMFR0`.
- **Virtual Memory & ASID/TLS**: `SCTLR` (`M/C/Z/I/V/TE`), `CPACR` (`cp10`/`cp11` gating), **`TTBR0` / `TTBR1` / `TTBCR.N (0..7)`** hardware user/kernel address-space split, `DACR` 16-domain controller, `DFSR`/`IFSR` (with `WnR` bit for COW) & `DFAR`/`IFAR`, **`VBAR`** vector relocation, **`CONTEXTIDR`** 8-bit `ASID` (+ PTE `nG` non-global matching), **`TPIDRURW`/`TPIDRURO`/`TPIDRPRW`** hardware TLS pointers, and full `c7`/`c8` cache & TLB maintenance (`TLBIALL`, `TLBIMVA`, `TLBIASID`, `ICIALLU`, `DCCMVAC`, `BPIALL`).
- **8 Modes & Exception Instructions**: `USR`, `SYS`, `SVC`, `IRQ`, `FIQ`, `ABT`, `UND`, `MON` (`SMC`), plus **`SRS`**, **`RFE`**, **`LDM^`/`STM^`**, `CPS`, and preemption-safe `LDREX`/`STREX`/`CLREX`.

---

## 3. Silicon, QEMU 11.1.0 Lockstep & Zynq Linux VMM Verification

- **Mizar Z7 (`xc7z020clg400-2`) Physical Silicon**: `51,549 / 53,200` Slice LUTs (`96.90%`), `10,023` FFs (`9.42%`), `12` DSP48E1s, **`WNS = +18.011 ns` (`WHS = +0.137 ns`)**; live JTAG readback **`0xA909CAFE` PASS**, `VA->PA = 0xABCD1234` (`3` 2-level PTWs), `VFPv3 S1 = 0x40B40000 (5.625f)`, **`1.918 IPC` measured kernel sustained IPC** (`170` dual-retire pairs, `33` OoO bypasses).
- **QEMU 11.1.0 (`cortex-a9`) Lockstep**: `227/227` steps zero PC divergence (`99.986%` register match) across `0xC000_0000` high-VA trampoline, 4KB PTW, `COW` Data Abort (`DFSR=0x81F`) & `SUBS PC, LR, #8` re-execution, L2 demand paging, and `DACR` Manager override.
- **Zynq `S_AXI_HP0` 64 MB DDR3 Linux VMM Acceptance (`linux_soc/`)**: **ALL PASS (`0x4C4E5839 "LNX9"`, `StageMask = 0xFF`)** across `head.S -> paging_init` (`TTBR0/TTBR1` `N=1`), `MODE_USR /init` (`ASID=0x2A`) EABI `SVC` `ttyS0` console output, 4KB `COW` page copy & `STR` re-execution, `FPEXC.EN=0` lazy `VFPv3` restore, and 64-round `LDREX`/`STREX` atomic locking under 14 preemptive timer IRQs.
