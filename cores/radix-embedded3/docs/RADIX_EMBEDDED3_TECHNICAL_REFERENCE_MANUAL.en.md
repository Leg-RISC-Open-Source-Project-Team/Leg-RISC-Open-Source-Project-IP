# Legv7 `Radix-Embedded3` Technical Reference Manual (TRM) — English Reference

- **Working Group**: Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **Repository Path**: `cores/radix-embedded3/` · **Release**: **`Leg2026-4`** · **License**: `Apache-2.0`
- **Language Navigation**: [**简体中文（完整版 / Full Chinese Spec）**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · **English** · [**日本語**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 1. Architecture & Clean-Room Patent Baseline

**`Radix-Embedded3`** is a 100% vendor-neutral, clean-room 32-bit Harvard microcontroller IP core written in **IEEE 1800-2012 SystemVerilog**, implementing the **`Legv7Embedded`** profile (`T16`/`T32` mixed 16/32-bit instruction stream, binary-compatible with `arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb` and unmodified **FreeRTOS-Kernel `portable/GCC/ARM_CM3/port.c`**).

- **Native Micro-Op Architecture**: Decodes `T16`/`T32` directly into internal `leg_uop_t` packets with zero RISC-V translation layer.
- **Clean-Room Patent Safeguards (`PATENT_EPOCH = 2026`)**:
  - Builds upon expired foundational Thumb-2 patents (including `US7178011B2` `IT` predication block, expired 2024).
  - Cleanly avoids proprietary 6-cycle overlap tail-chaining FSMs and fixed bit-band alias hardware (`0x2200_0000`/`0x4200_0000`), implementing a deterministic 8-word AAPCS sequential stacking/unstacking micro-sequencer and standard `LDREX`/`STREX` + byte-lane stores.
  - Statically quarantines active `v7E-M` SIMD/saturating DSP opcodes at `PATENT_EPOCH = 2026`, trapping them deterministically to `HardFault (#3)`.

---

## 2. Microarchitecture, Pipeline & Cycle Timing

- **3-Stage Harvard Pipeline**:
  1. **Fetch (`IF`)**: Outputs word-aligned `imem_addr` and receives `imem_rdata_lo` (`word[n]`) + `imem_rdata_hi` (`word[n+1]`), assembling arbitrary halfword-aligned `T16` (+2) and cross-word `T32` (+4) instructions with zero alignment bubbles.
  2. **Decode & Issue (`ID`)**: Combinational `legv7_t32_decoder` + 16-entry architectural register read (`R0–R12`, banked `MSP`/`PSP`, `LR`, `PC`).
  3. **Execute & Commit (`EX/MEM`)**: Single-cycle barrel shifter + ALU + 32/64-bit multiplier + unified unsigned-magnitude `SDIV`/`UDIV` + **zero-wait-state combinational data read address (`dmem_raddr`) with 4-byte-lane Store-to-Load forwarding** (`STR -> LDR` back-to-back executes at `1.000 IPC`).
- **Measured Performance**:
  - Theoretical Peak: **`1.000 IPC`**
  - Bare-Metal Compute Kernel: **`0.879 IPC`** (`225 inst / 256 cyc`)
  - Unmodified FreeRTOS V11.1.0 Preemptive Multi-Tasking: **`0.724 IPC`** (including `SysTick`, `PendSV`, and nested `IRQ0`/`IRQ1` stacking overhead)

| Operation Class | Instructions | Cycles |
| :--- | :--- | :---: |
| ALU / Shift / Bitfield / Extend / Mul / Div | `ADD`, `ORN`, `MOVW`, `MOVT`, `BFI`, `UBFX`, `CLZ`, `RBIT`, `REV*`, `MUL`, `UMULL`, `SMULL`, `SDIV`, `UDIV` | **1** |
| Single Load / Store / Exclusive | `LDR`/`LDRB`/`LDRH`/`LDRSB`/`LDRSH`, `STR`/`STRB`/`STRH`, `LDREX`, `STREX` (0-wait SRAM/PPB) | **1** |
| Taken Branch / Not-Taken Branch | `B`, `BL`, `BX`, `BLX`, `CBZ`/`CBNZ` (Taken / Not-Taken) | **2 / 1** |
| Dual-Word / Table Branch | `LDRD` / `STRD` / `TBB` & `TBH` | **4 / 3 / 3** |
| Burst Load / Store ($N$ regs) | `LDM` & `POP` / `STM` & `PUSH` | **$2N+3$ / $N+3$** |
| Exception Entry / `EXC_RETURN` | 8-word AAPCS push + vector fetch / 8-word pop + `STKALIGN` restore | **12 / 10** |

---

## 3. Exception Model & `LegVIC` Private Peripheral Bus (`0xE000_E000`)

`Radix-Embedded3` implements **4 priority bits (`PRIO_MASK = 8'hF0`, 16 preemption levels `0x00..0xF0`)** across `#11 SVCall`, `#14 PendSV`, `#15 SysTick`, and `#16..#23 External IRQ0..IRQ7` (plus fixed-priority `#1 Reset` and `#3 HardFault`). Writing `0xFF` to `NVIC_IPR` reads back **`0xF0`**, passing FreeRTOS `configASSERT` hardware priority-bit auto-detection out of the box.

| Address | Register | Access | Reset | Description |
| :---: | :--- | :---: | :---: | :--- |
| `0xE000_E010` | `SYST_CSR` | R/W | `0x0000_0004` | `[16] COUNTFLAG` (clear-on-read), `[2] CLKSOURCE`, `[1] TICKINT`, `[0] ENABLE` |
| `0xE000_E014` | `SYST_RVR` | R/W | `0x0000_0000` | `[23:0]` 24-bit SysTick reload value |
| `0xE000_E018` | `SYST_CVR` | R/W | `0x0000_0000` | `[23:0]` Current count; any write clears counter and `COUNTFLAG` |
| `0xE000_E100` / `E180` | `NVIC_ISER0` / `ICER0` | R/W1S/C | `0x0000_0000` | `[7:0]` Enable / disable external `IRQ7..IRQ0` |
| `0xE000_E200` / `E280` | `NVIC_ISPR0` / `ICPR0` | R/W1S/C | `0x0000_0000` | `[7:0]` Set / clear pending state for `IRQ7..IRQ0` |
| `0xE000_E300` | `NVIC_IABR0` | RO | `0x0000_0000` | `[7:0]` Active status bitmap for `IRQ7..IRQ0` |
| `0xE000_E400..E404` | `NVIC_IPR0..IPR1` | R/W (Byte) | `0x0000_0000` | Byte-accessible priority registers for `IRQ0..IRQ7` (`bits[7:4]` implemented) |
| `0xE000_ED00` | `SCB_CPUID` | RO | `0x4C07_C230` | Clean-room `Legv7 Radix-Embedded3` CPUID |
| `0xE000_ED04` | `SCB_ICSR` | R/W | `0x0000_0000` | `[28] PENDSVSET`, `[27] PENDSVCLR`, `[26] PENDSTSET`, `[25] PENDSTCLR`, `[20:12] VECTPENDING`, `[8:0] VECTACTIVE` |
| `0xE000_ED08` | `SCB_VTOR` | R/W | `INIT_VTOR` | `[31:7]` Vector table base offset |
| `0xE000_ED0C` | `SCB_AIRCR` | R/W | `0xFA05_0000` | Write requires `VECTKEY = 0x05FA` to update `[10:8] PRIGROUP` |
| `0xE000_ED14` | `SCB_CCR` | RO | `0x0000_0200` | `[9] STKALIGN = 1` (automatic 8-byte exception frame alignment via `xPSR[9]`) |
| `0xE000_ED1C` / `ED20` | `SCB_SHPR2` / `SHPR3` | R/W (Byte) | `0x0000_0000` | Byte-accessible priorities for `SVCall` (`ED1F`), `PendSV` (`ED22`), `SysTick` (`ED23`) |
| `0xE000_ED24` | `SCB_SHCSR` | RO | `0x0000_0000` | `[11] SYSTICKACT`, `[10] PENDSVACT`, `[7] SVCALLACT` |

---

## 4. Top-Level Ports, FreeRTOS Integration & Silicon Verification

- **Core Top Module (`rtl/embedded3_core.sv`)**: Zero-wait Harvard instruction port (`imem_addr`, `imem_rdata_lo`, `imem_rdata_hi`), zero-wait data port (`dmem_raddr`, `dmem_rdata`, `dmem_req`, `dmem_we`, `dmem_be[3:0]`, `dmem_addr`, `dmem_wdata`), `ext_irq[7:0]`, and non-intrusive debug/IPC counters (`dbg_*`, `perf_*`).
- **FreeRTOS Reference MCU SoC (`rtl/embedded3_mcu_soc.sv`)**: `0x0000_0000` 16 KB dual-bank ROM, `0x2000_0000` 16 KB SRAM, `0x4000_0000` 32-word JTAG/LED telemetry mailbox, `0x4000_1000` dual 32-bit reload timers (`TMR0 -> IRQ0`, `TMR1 -> IRQ1`). Compile firmware with `-mcpu=cortex-m3 -mthumb -mno-unaligned-access` and `configPRIO_BITS = 4`.
- **Verification Summary**:
  - **QEMU 11.1.0 (`cortex-m3`) Lockstep**: `106/106` steps (`3,159/3,159` register & flag checks = **100.000% match**) on `m3_t_nvic` (`STKALIGN`, `PSP`/`MSP`, `BASEPRI_MAX`, `PendSV`, `IRQ0`).
  - **Mizar Z7 (`xc7z020clg400-2`) Silicon**: `8,537` Logic LUTs (`16.05%`), `1,555` FFs (`1.46%`), `10` DSP48E1s (`WNS +18.534 ns`); **8,886,904 live silicon cycles** of unmodified FreeRTOS V11.1.0 with `14/14` checks (`0x3FFF`), `0x50415353 ("PASS")`, `TX_CRC == RX_CRC == 0x54F6A2B9`, `869` nested `IRQ1` preemptions, and `0` HardFaults.
