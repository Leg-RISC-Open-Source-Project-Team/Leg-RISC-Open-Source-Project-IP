<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix & Leg11 Processor IP Cores

### Native Clean-Room Multi-Core Interconnect, Leg v7 & Leg v6 Processor IP Cores & SoC Platforms
*Vendor-Neutral SystemVerilog-2012 Hardware Portfolio (`LegFabric-MC` · `Radix-Embedded0/0+/3` · `Radix-RT4` · `Radix-Max9` · `Leg11-MPCore`)*

[**简体中文**](./README.md) · **English** · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--9-2563EB)](./CHANGELOG.md)
[![LegFabric-MC](https://img.shields.io/badge/LegFabric--MC-2..8_Core_Interconnect-0284C7)](./cores/leg-fabric-mc/)
[![Leg v7 Cores](https://img.shields.io/badge/Leg_v7-Embedded3_%7C_RT4_%7C_Max9-059669)](./cores/radix-max9/)
[![Leg v6 Cores](https://img.shields.io/badge/Leg_v6_(v7--Compat)-Embedded0_%7C_Embedded0Plus_%7C_Leg11--MPCore-16A34A)](./cores/leg11-mpcore/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

</div>

---

## Released Clean-Room IP Portfolio (`Leg2026-9`)

| IP Block | Profile / Class | Top-Level & Reference SoC Modules | Key Microarchitecture & Verified Metrics | Technical Reference Manual (TRM) |
| :--- | :---: | :--- | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | `2..8` Core Coherent Interconnect | `leg_fabric_mc.sv` · `radix_embedded3_mc_cluster.sv` | 4-bank word-interleaved LUTRAM SRAM + Global `LDREX`/`STREX` Monitor + 32 HW Spinlocks + IPI Matrix; **2/3/4-Core `Radix-Embedded3` verified (`1.609` / `2.445` / `3.298` Cluster IPC)** | [**EN**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Legv6Embedded` (M0, v7-Compat) | `radix_embedded0_core.sv` · `radix_embedded0_mcu_soc.sv` | 3-stage pipeline (`CPUID=0x4C06C200`), 2-bit `0xC0` 32-IRQ `LegVIC`, UART/GPIO/Timers; `-mcpu=cortex-m0` **`0.807 IPC` (`0xE600CAFE` PASS)** | [**EN**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Legv6Embedded` (M0+, v7-Compat) | `radix_embedded0plus_core.sv` · `radix_embedded0plus_dual_mcu_soc.sv` | **2-stage zero-bubble pipeline** (`CPUID=0x4C06C601`), SRAM `VTOR`, **1-Cycle Fast `IOPORT`**, **8-Region `PMSAv6` MPU**, RP2040-class **Dual-Core SoC (`0.977` / `1.906` IPC, `0xE60BCAFE` PASS)** | [**EN**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Leg11-MPCore`](./cores/leg11-mpcore/)** | `Legv6SMP` (`ARM11 MPCore`-Class, v7-Compat) | `leg11_core.sv` · `leg11_mpcore_cluster.sv` | **1–4 Core Cache-Coherent SMP** (`PERIPHBASE=0x1F000000`: **`LegSCU` L1 D$ Write-Snoop + `LegDIC` 3D `SGI`/`PPI #29` + Private Timers**) + 2-level MMU + VFP; `-mcpu=mpcore` **4-Core `2.706 IPC` (`0x114CCAFE` PASS)** | [**EN**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/leg11-mpcore/docs/LEG11_MPCORE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` | 3-stage Harvard 0-wait core + `SDIV`/`UDIV`; Mizar Z7 silicon **`0.879 IPC` + 8.89M cycles unmodified FreeRTOS V11.1.0 PASS + 2–4 Core `LegFabric-MC` SMP** | [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` | `radix_rt4_core.sv` · `rt4_soc.sv` | 2-wide in-order superscalar + `ITCM`/`DTCM` + 8-region `PMSAv7` MPU; Mizar Z7 silicon **`1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz** | [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` | 2-wide out-of-order (Tomasulo RAT + 8-entry ROB) + 2-level `VMSAv7` MMU + `VFPv3-D16`; Mizar Z7 silicon **`1.918 IPC` + Zynq `S_AXI_HP0` Linux VMM PASS** | [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**中文**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |
