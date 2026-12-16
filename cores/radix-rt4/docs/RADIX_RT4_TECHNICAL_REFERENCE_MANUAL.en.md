# Legv7 `Radix-RT4` Technical Reference Manual (TRM) — English Reference

- **Working Group**: Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **Processor Family**: **`Leg Radix`** (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)
- **Repository Path**: `cores/radix-rt4/` · **Release**: **`Leg2026-7`** · **License**: `Apache-2.0`
- **Language Navigation**: [**简体中文（完整版 / Full Spec）**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · **English** · [**日本語**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 1. Architecture & Clean-Room Hard Real-Time Design

**`Radix-RT4`** is a 100% vendor-neutral, clean-room **2-wide in-order superscalar 32-bit hard real-time processor IP core** written in **IEEE 1800-2012 SystemVerilog**, implementing the **`Legv7Realtime`** profile (`A32` + `T16`/`T32` interworking, saturating/halfword DSP, 7 banked privileged modes, and CP15 8-region `PMSAv7` MPU).

- **Deterministic Dual-Issue Superscalar Pipeline**: Fetches 64 bits/cycle from zero-wait `ITCM`, decodes two `A32` or mixed `T16`/`T32` instructions in parallel, and dual-issues hazard-free pairs (`ALU+ALU`, `DTCM Load/Store + ALU`, `ALU + Branch`) with combinational flag forwarding and sticky `CPSR.Q` accumulation.
- **Clean-Room Patent Safeguards (`PATENT_EPOCH = 2026`)**: Zero proprietary delayed-lockstep or ECC RMW-retry logic; static in-order issue discipline (compliant with `US11194577B2` red-line); static quarantine of active post-2026 opcodes (`HVC`/`ERET` until 2032) to `MODE_UND`.

---

## 2. Programmer's Model & CP15 8-Region `PMSAv7` MPU

- **7 Modes & Fast Banked `FIQ`**: Full banked registers across `USR`, `SYS`, `SVC`, `IRQ`, `FIQ` (**private `R8_fiq–R14_fiq` + `SPSR_fiq`**), `ABT`, and `UND`, with full `SRS`/`RFE` and `LDM^`/`STM^` support.
- **CP15 Register Summary**:
  - `MIDR` (`c0,c0,0` = `0x4C0FC140`), `MPUIR` (`c0,c0,4` = `0x00000800`, 8 unified regions);
  - `SCTLR` (`c1,c0,0`: `[0] M` MPU enable, `[17] BR` privileged background region, `[13] V` high vectors);
  - `DFSR`/`IFSR` (`c5,c0,0/1`) and `DFAR`/`IFAR` (`c6,c0,0/2`): exact fault status (`WnR`, `0xD` Permission Fault, `0x0` Background Fault) and fault address;
  - `DRBAR` (`c6,c1,0`), `DRSR` (`c6,c1,2` with 8-bit `SRD` sub-region disable mask & `RSIZE` 32B..4GB), `DRACR` (`c6,c1,4` with `[12] XN` Execute-Never & `[10:8] AP[2:0]`), `RGNR` (`c6,c2,0`, priority `Region 7 > ... > Region 0`);
  - `PMCR` / `PMCCNTR` (`c9,c12,0` / `c9,c13,0`): 32-bit cycle counter.

---

## 3. Top-Level Interface, Silicon & 4-Gate Verification Summary

- **Ports (`rtl/radix_rt4_core.sv`)**: 64-bit `ITCM` (`itcm_addr`, `itcm_rdata0`, `itcm_rdata1`), 0-wait `DTCM` (`dtcm_raddr`, `dtcm_rdata` with 4-byte-lane Store-to-Load bypass, `dtcm_req`, `dtcm_we`, `dtcm_be[3:0]`, `dtcm_addr`, `dtcm_wdata`), `ext_fiq`, `ext_irq`, debug (`dbg_*`), and superscalar telemetry (`perf_cycles`, `perf_instret`, `perf_dual_issues`, `perf_mpu_aborts`).
- **Measured Metrics**:
  - **Mizar Z7 (`xc7z020-2`) Silicon**: `22,002` Slice LUTs (`41.36%`), `2,819` FFs (`2.65%`), `10` DSP48E1s, `WNS = +18.235 ns`, JTAG `0xA704CAFE` PASS, **`1.602 IPC` Kernel** (`2.000` Peak).
  - **Official EEMBC CoreMark 1.0**: **`3.9183 CoreMark/MHz` (`-marm -O3`, `1.111 IPC`)** and **`3.7447 CoreMark/MHz` (`-mthumb -O3`, `1.080 IPC`, 23% smaller code)** — `OFFICIAL CRC PASS (0x72be)`.
  - **Unmodified FreeRTOS V11.1.0 (`GCC/ARM_CRx_No_GIC`)**: `-marm` kernel scheduling mixed `-mthumb`/`-marm` tasks under nested `IRQ` + `FIQ` (`0` errors).
  - **Hard Real-Time `FIQ` WCET (`10,511` samples)**: `ext_fiq` assert to `0x1C` vector issue **`Min = 1 cyc`, `Max = 10 cyc`, `Avg = 2.43 cyc`, `Jitter = 9 cyc`**.
