<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor & Interconnect IP Cores

### Native Clean-Room Multi-Core Coherency Interconnect, `Leg v7` & `Leg v6` Processor IP Portfolio
*9 Open-Source SystemVerilog-2012 IP Blocks (`LegFabric-MC` · `LegSCU` · `Radix-Embedded0/0+/3` · `Radix-RT4` · `Radix-Max0` · `Radix-Max0Performance` · `Radix-Max9`)*

[**简体中文**](./README.md) · **English** · [**日本語**](./README.ja.md)

[![Release](https://img.shields.io/badge/Release-Leg2026--11-2563EB)](./CHANGELOG.md)
[![Interconnect](https://img.shields.io/badge/Interconnect-LegFabric--MC_%7C_LegSCU-0284C7)](./cores/leg-scu/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

</div>

---

## Released Clean-Room IP Portfolio (`Leg2026-11`)

| IP Block | Profile / Class | Top-Level Modules | Verified QEMU Lockstep, OS & Silicon Signoff | TRM |
| :--- | :---: | :--- | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | `2..8` Core Interconnect | `leg_fabric_mc.sv` | Mizar Z7 4-Core E3 silicon PASS (`0x4D435041`, `WNS +17.83 ns`) + 4-Core FreeRTOS V11.1.0 (`2.742 IPC`) | [**EN**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`LegSCU`](./cores/leg-scu/)** | `1..8` Core Snoop Control Unit | `leg_scu.sv` | Standalone 4-core TB PASS + 4-Core `Radix-Max0` `LegSMP-OS` (`4,540` HW L1 D$ snoop invalidations) | [**EN**](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Legv6Embedded` (M0) | `radix_embedded0_core.sv` | QEMU `cortex-m0` `15/15` `100.000%` + Unmodified FreeRTOS `GCC/ARM_CM0` (`STRICT_V6M=1`, `0.721 IPC`) | [**EN**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Legv6Embedded` (M0+) | `radix_embedded0plus_core.sv` | 2-stage zero-bubble + `VTOR` + 1-cycle `IOPORT` + 8-region MPU; QEMU `7/7` `100.000%` + Dual-Core FreeRTOS (`1.646 IPC`) | [**EN**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Max0`](./cores/radix-max0/)** | `Legv6SMP` (`MPCore`) | `radix_max0_core.sv` · `radix_max0_cluster.sv` | QEMU `arm11mpcore` `4/4` `100.000%` + 4-Core Preemptive `LegSMP-OS` (`375` switches, `473` migrations, `4KB COW`, `2.962 IPC`) | [**EN**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Max0Performance`](./cores/radix-max0-performance/)** | `Legv7Max` (A7 Partial Dual-Issue) | `radix_max0_perf_core.sv` · `radix_max0_perf_cluster.sv` | Restricted dual-decode + partial dual-issue (`MIDR=0x4C0FC075`); QEMU `cortex-a7` `99.9874%` (`1.560` single-core IPC) + Dual-Core SMP (`2,791` dual-issues, `0xA702CAFE`) | [**EN**](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` (M3) | `radix_embedded3_core.sv` | Mizar Z7 silicon FreeRTOS V11.1.0 `8.89M` cycles PASS + 4-Core Mizar Z7 JTAG PASS | [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` (R4) | `radix_rt4_core.sv` | Mizar Z7 silicon `1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz + FreeRTOS `ARM_CRx` | [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` (A9 OoO) | `radix_max9_core.sv` | Mizar Z7 silicon `1.918 IPC` + Zynq `S_AXI_HP0` DDR3 Linux VMM PASS | [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) |
