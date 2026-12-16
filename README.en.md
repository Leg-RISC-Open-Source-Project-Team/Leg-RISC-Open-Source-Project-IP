<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor IP Cores

### Native Clean-Room Leg Radix Processor IP Cores & SoC Verification Platform
*Vendor-Neutral SystemVerilog-2012 Processor IP Cores (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)*

[**简体中文**](./README.md) · **English** · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--7-2563EB)](./CHANGELOG.md)
[![Radix-Embedded3](https://img.shields.io/badge/Radix--Embedded3-Released_(RTL_%2B_TRM)-059669)](./cores/radix-embedded3/)
[![Radix-RT4](https://img.shields.io/badge/Radix--RT4-Released_(RTL_%2B_TRM)-059669)](./cores/radix-rt4/)
[![Radix-Max9](https://img.shields.io/badge/Radix--Max9-Released_(RTL_%2B_Linux_SoC_%2B_TRM)-059669)](./cores/radix-max9/)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.en.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**Working Group Homepage**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`Radix-Embedded3`**](./cores/radix-embedded3/) · [**`Radix-RT4`**](./cores/radix-rt4/) · [**`Radix-Max9`**](./cores/radix-max9/) · [**Upstream ISA Repo**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA/blob/main/README.en.md) · [**Patent & Trademark Policy**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## Released `Leg Radix` IP Cores & Technical Reference Manuals (`Leg2026-7`)

All three **100% vendor-neutral, clean-room SystemVerilog-2012 `Leg Radix` processor cores** have passed QEMU 11.1.0 lockstep, live Mizar Z7 (`xc7z020-2`) physical silicon JTAG verification, and unmodified FreeRTOS / Linux VMM acceptance, and are now released under `Apache-2.0`:

| Core | RTL Directory | Top-Level & Reference SoC Modules | Technical Reference Manual (TRM) |
| :--- | :--- | :--- | :--- |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | [`cores/radix-embedded3/`](./cores/radix-embedded3/) | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` (FreeRTOS SoC) | [**English**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文完整版**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | [`cores/radix-rt4/`](./cores/radix-rt4/) | `radix_rt4_core.sv` · `rt4_soc.sv` (`ITCM`/`DTCM` + 8-region MPU) | [**English**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文完整版**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | [`cores/radix-max9/`](./cores/radix-max9/) | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` (`S_AXI_HP0` Linux SoC) | [**English**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文完整版**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

## Silicon & OS Verification Dashboard (Mizar Z7 `xc7z020-2`)

| Core | Post-Route `xc7z020-2` Utilization | Post-Route Timing | Physical FPGA JTAG Test | OS & Lockstep Stress Verification | RTL Status |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **PASSED** (`0xE303CAFE` & `0x50415353`, **`0.879 IPC`**) | **8.89M live silicon cycles of unmodified FreeRTOS V11.1.0 (`14/14` PASS, `0.724` IPC, `0` HardFault)** + 100% QEMU NVIC lockstep | **Released ([`cores/radix-embedded3`](./cores/radix-embedded3/))** |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `22,002` Slice LUT (`41.36%`) · `2,819` FF · `10` DSP | `WNS +18.24 ns` | **PASSED** (`0xA704CAFE`, **`1.602 IPC`**) | **All 4 Gates PASSED**: `2,865` nested `FIQ` 0-crosstalk · 8-region MPU `9/9` · **CoreMark `3.92`/`3.74` CM/MHz (`A32`/`T32`)** · FreeRTOS `ARM_CRx` PASS · `FIQ` `1–10` cyc | **Released ([`cores/radix-rt4`](./cores/radix-rt4/))** |
| **[`Radix-Max9`](./cores/radix-max9/)** | `51,549` Slice LUT (`96.90%`) · `10,023` FF · `12` DSP | `WNS +18.01 ns` | **PASSED** (`0xA909CAFE`, **`1.918 IPC`**) | QEMU 11.1.0 `cortex-a9` MMU+COW 227/227 PASS; **Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM + `/init` + COW + Lazy VFP PASS (`0x4C4E5839`)** | **Released ([`cores/radix-max9`](./cores/radix-max9/))** |
