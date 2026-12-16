<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor IP Cores

### Native Clean-Room Leg v7 Leg Radix Processor IP Cores & SoC Verification Platform
*Vendor-Neutral SystemVerilog-2012 Leg Radix Processor IP Cores (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)*

[**简体中文**](./README.md) · **English** · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--6-2563EB)](./CHANGELOG.md)
[![Radix-Embedded3](https://img.shields.io/badge/Radix--Embedded3-Released_(RTL_%2B_TRM)-059669)](./cores/radix-embedded3/)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.en.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**Working Group Homepage**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`Radix-Embedded3` RTL Directory**](./cores/radix-embedded3/) · [**`Radix-Embedded3` Technical Reference Manual**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**Upstream ISA Repo**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.en.md) · [**Patent & Trademark Policy**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## Scope

This repository hosts the **native, clean-room processor hardware IP cores** of the **Leg RISC Open Source Project**, decoupled from the upstream specification and toolchain repository [**`Leg-RISC-Open-Source-Project-ISA`**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.en.md):

- **100% Native Clean-Room Microarchitecture**: Built around an internal fixed-width micro-op (`leg_uop_t`) with zero RV32 dependency; all scoreboards, Tomasulo register rename tables, Smith-Pleszkun ROB, MMU/MPU walkers, and interrupt controllers are designed from scratch from textbook computer architecture literature and expired patents.
- **100% Vendor-Neutral RTL**: Written in pure SystemVerilog-2012 with zero vendor hard-macro primitives inside core modules—portable directly across **Xilinx Zynq-7000 (`xc7z020`)**, **Intel Arria 10 (`10AX115H`)**, and ASIC synthesis flows.
- **Silicon-First Acceptance Gate**: Every core undergoes **QEMU instruction-by-instruction lockstep + physical FPGA JTAG readback + unmodified OS torture testing (FreeRTOS / Linux)** prior to RTL release.

---

## Released Core: `Radix-Embedded3` (`Leg2026-3`)

> **`Radix-Embedded3` has passed full QEMU 11.1.0 lockstep, bare-metal silicon benchmarking, and 8.89M live silicon cycles of unmodified FreeRTOS V11.1.0 (`GCC/ARM_CM3/port.c`) on Mizar Z7 (`xc7z020-2`), and is now officially released!**
> - **Core & Reference SoC RTL**: [`cores/radix-embedded3/rtl/`](./cores/radix-embedded3/rtl/) (`embedded3_core.sv`, `embedded3_mcu_soc.sv`, `embedded3_soc.sv`)
> - **Technical Reference Manual (TRM)**: [**English Reference**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**Full Chinese Spec**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)
> - **Testbenches, FreeRTOS Demo & FPGA Flow**: [`cores/radix-embedded3/tb/`](./cores/radix-embedded3/tb/) · [`cores/radix-embedded3/sw/freertos_demo/`](./cores/radix-embedded3/sw/freertos_demo/) · [`cores/radix-embedded3/fpga/mizar_z7/`](./cores/radix-embedded3/fpga/mizar_z7/)

---

## Clean-Room IP Core Specifications

| Dimension | [`Radix-Embedded3`](./cores/radix-embedded3/) | `Radix-RT4` | `Radix-Max9` |
| :--- | :--- | :--- | :--- |
| **Target Profile** | `Legv7Embedded` (v7-M class) | `Legv7RT` (v7-R class) | `Legv7Max` (v7-A class) |
| **Frontend** | Halfword-aligned fetch + 1-wide `T16`/`T32` | 64-bit fetch + 2-wide `A32`/`T32` | 64-bit fetch + 2-wide `A32`/`T32` + 64-entry `gshare`/BTB |
| **Execution Engine** | In-order 3-stage Harvard + 0-wait `LDR` + Store-to-Load bypass + micro-sequencer | 2-wide in-order superscalar (`ALU+ALU` / `DTCM LDR+ALU` / `ALU+Branch`) | **2-wide out-of-order** (Tomasulo RAT + 8-entry ROB + 4 execution pipes + 2-wide in-order retire) |
| **Memory & Protection** | Zero-wait Harvard instruction/data buses | Single-cycle `ITCM`/`DTCM` + 8-region `PMSAv7` MPU | Direct-mapped write-through 0-wait L1 + 8-entry TLB + 2-level hardware `VMSAv7` PTW |
| **Arithmetic & FPU** | Barrel-shift ALU + 32/64b MUL + `SDIV`/`UDIV` | `SDIV`/`UDIV` + `QADD`/`QDADD` saturating DSP | Dual integer ALUs + pipelined MUL + **32-reg IEEE-754 `VFPv3-D16`** |
| **Theoretical Peak IPC** | **`1.000 IPC`** | **`2.000 IPC`** | **`2.000 IPC`** |
| **Measured Kernel IPC** | **`0.879 IPC`** (`225 inst / 256 cyc`) | **`1.602 IPC`** (`258 inst / 161 cyc`) | **`1.918 IPC`** (`257 inst / 134 cyc`, 4KB paging active) |

---

## Silicon & OS Verification Dashboard (Mizar Z7 `xc7z020-2`)

| Core | Post-Route `xc7z020-2` Utilization | Post-Route Timing | Physical FPGA JTAG Test | OS & Lockstep Stress Verification | RTL Merge |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **PASSED** (`0xE303CAFE` & `0x50415353`) | **8.89M live silicon cycles of unmodified FreeRTOS V11.1.0 (`14/14` PASS, `0.724` IPC, `0` HardFault)** + 100% QEMU 11.1.0 NVIC lockstep | **Released ([`cores/radix-embedded3`](./cores/radix-embedded3/))** |
| **`Radix-RT4`** | `22,002` Slice LUT (`41.36%`) · `2,819` FF · `10` DSP | `WNS +18.24 ns` | **PASSED** (`0xA704CAFE`) | **All 4 Gates PASSED**: 7-mode `2,865` nested `FIQ` 0-crosstalk · 8-region MPU `9/9` · **CoreMark `3.92`/`3.74` CM/MHz (`A32`/`T32`)** · Unmodified FreeRTOS `ARM_CRx` A32/T32 PASS · `10,511` `FIQ` latency `1–10` cyc | Pending sign-off |
| **`Radix-Max9`** | `51,549` Slice LUT (`96.90%`) · `10,023` FF · `12` DSP | `WNS +18.01 ns` | **PASSED** (`0xA909CAFE`, **`1.918 IPC`**) | QEMU 11.1.0 `cortex-a9` MMU+COW 227/227 PASS; Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM + `/init` + COW + Lazy VFP PASS (`0x4C4E5839`) | Pending sign-off |
