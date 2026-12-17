<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="180" alt="Leg RISC Logo" />

# Leg RISC — Processor & Multi-Core Interconnect IPs

Open-source SystemVerilog processor cores and multi-core interconnects built from scratch, compatible with patent-expired ARMv6 / ARMv7.  
Compile directly with standard `arm-none-eabi-gcc` — verified on Zynq-7020 FPGA running unmodified FreeRTOS and Linux.

[简体中文](./README.md) · **English** · [日本語](./README.ja.md) · [Org Home](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA Repo](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

> Disclaimer: Independent open-source project unaffiliated with Arm Limited. Cores are named Leg Radix, implement only patent-expired features, and are licensed under Apache-2.0.

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
```

---

## Open-Source IPs

### Processor Cores (Low to High)

| Core | Profile | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**Radix-Embedded0**](./cores/radix-embedded0/) | v6-M (M0) | 3-stage pipeline + 32-IRQ | Zynq-7020 passed (18% LUT, FreeRTOS) | [ZH](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded0Plus**](./cores/radix-embedded0plus/) | v6-M (M0+) | 2-stage + 1-cycle IOPORT + MPU | Zynq-7020 passed (21% LUT, dual 1.65 IPC) | [ZH](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded3**](./cores/radix-embedded3/) | v7-M (M3) | 3-stage Harvard + HW divide | Zynq-7020 1/4-core passed (FreeRTOS) | [ZH](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-RT4**](./cores/radix-rt4/) | v7-R (R4) | In-order dual-issue + TCM + FIQ | Zynq-7020 passed (CoreMark 3.92) | [ZH](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0**](./cores/radix-max0/) | v6 SMP (MPCore) | 1–4 core coherent SMP + MMU + VFP | Zynq-7020 passed (4-core OS 2.96 IPC) | [ZH](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Performance**](./cores/radix-max0-performance/) | v7-A (A7-class) | Partial dual-issue + MMU + VFPv3 | Sim passed (A7 lockstep 100%, 2C 1.84 IPC) | [ZH](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9**](./cores/radix-max9/) | v7-A (A9-class) | Out-of-order dual-issue + MMU | Zynq-7020 passed (1.92 IPC, Linux VMM) | [ZH](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

### Multi-Core Interconnects

| IP | Scope | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 Core Fabric | 4-bank SRAM + spinlocks + IPI | Zynq-7020 4-core E3 passed (92% LUT) | [ZH](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 Core SCU | 1-cycle D$ snoop + exclusive mon | Sim passed (4,540 HW snoops) | [ZH](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Leg-SoC-RT4-E3**](./cores/leg-soc-rt4-e3/) | Heterogeneous AMP | RT4 + E3 + doorbells + spinlocks | Sim passed (32 CRC frames, 5-cyc FIQ) | [README](./cores/leg-soc-rt4-e3/README.md) |
| [**Leg-SoC-bigLITTLE**](./cores/leg-soc-biglittle/) | 1+1 big.LITTLE SMP | LegSCU + RV-style sched + Linux DTS | Sim passed (1.83x live migration) | [README](./cores/leg-soc-biglittle/README.md) |

---

## How to Browse

- **Simulate or synthesize**: each `cores/<ip>/` contains self-contained `rtl/`, `tb/`, `fpga/`, and FuseSoC `.core` files.
- **FPGA signoff logs**: Zynq-7020 JTAG reports live under each core's `fpga/mizar_z7/` folder.
- **Release history**: see [`CHANGELOG.md`](./CHANGELOG.md) for all `Leg2026-x` milestones.
- **ISA & patent audit**: see the upstream [ISA repository](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA).
