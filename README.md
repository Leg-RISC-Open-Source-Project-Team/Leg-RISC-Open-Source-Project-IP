<div align="center">

<img src="./assets/leg_risc_horizontal.svg" width="420" alt="Leg RISC Logo" />

# Leg RISC — Processor and interconnect IP

Ten SystemVerilog processor cores and three interconnect IPs. System integration, firmware and board projects live in the SoC repository.

**English** · [简体中文](./README.zh.md) · [日本語](./README.ja.md) · [Org Home](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA Repo](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
make lockstep
```

`make sim` uses open-source Verilator. `make lockstep` requires Python 3, Vivado XSIM, QEMU and Arm GCC.

[Processor boot tests](verification/legacy/) · [Requirements and instruction traces](verification/legv7max/README.md)

---

## Open-Source IPs

### Processor families

Max9, Max9Performance and Max9Ultra share a parameterized backend. Max0Plus and Max0Performance share a separate design. Max0 is independent.

<details open>
<summary><strong>Leg Radix-Max9 Series</strong>　Max9Ultra · Max9Performance · Max9</summary>

![Leg Radix-Max9 Series Microarchitecture](./assets/max9_architecture.png)

| Core | Profile | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**Max9Ultra**](./cores/radix-max9-ultra/)<br>`Simulation Verified` | Legv7Max | A32 4-wide decode · up to 6 issue<br>4-wide retirement · 64-entry ROB · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>Traps **11/11** · Peak **4.00 IPC** | [EN](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9Performance**](./cores/radix-max9-performance/)<br>`Simulation Verified` | Legv7Max | A32 2-wide decode · 4 issued in tests<br>2-wide retirement · 32-entry ROB · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>Traps **11/11** · Peak **2.00 IPC** | [EN](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9**](./cores/radix-max9/)<br>`Simulation Verified` · ROB 16 | Legv7Max | Out-of-order dual-issue + MMU + IEEE-754 VFPv3-D16 | QEMU 50,202/50,202; Original 8-entry ROB on Zynq-7020 (1.92 IPC, Linux-Ready VMM/MMU behavior tests (no full kernel boot)) | [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Max0 Series</strong>　Max0Performance · Max0Plus · Max0</summary>

| Core | Profile | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**Max0Performance**](./cores/radix-max0-performance/)<br>`Simulation Verified` | Legv7Max | Partial dual-issue + MMU + VFPv3 | QEMU A7 **26/26** · 100%<br>2 cores 1.84 IPC | [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0Plus**](./cores/radix-max0-plus/)<br>`FPGA OOC` | Legv7Max | Single issue, 4-entry TLB | QEMU 54,156/54,156 · CRC32 ✓<br>2 cores **1.54 IPC** · XC7Z020 **38,210 LUT**¹ | [EN](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0**](./cores/radix-max0/)<br>`Board Tested` | Legv6Max | 1–4 core coherent SMP + MMU + VFP | Zynq-7020 passed (4-core OS 2.96 IPC) | [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-RT Series</strong>　RT4</summary>

| Core | Profile | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**RT4**](./cores/radix-rt4/)<br>`Board Tested` | Legv7Realtime | In-order dual-issue + TCM + FIQ | Zynq-7020 passed (CoreMark 3.92) | [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Embedded Series</strong>　Embedded3 · Embedded0Plus · Embedded0</summary>

| Core | Profile | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**Embedded3**](./cores/radix-embedded3/)<br>`Board Tested` | Legv7Embedded | 3-stage Harvard + HW divide | Zynq-7020 1/4-core passed (FreeRTOS) | [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0Plus**](./cores/radix-embedded0plus/)<br>`Board Tested` | Legv6Embedded | 2-stage + 1-cycle IOPORT + MPU | Zynq-7020 passed (21% LUT, dual 1.65 IPC) | [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0**](./cores/radix-embedded0/)<br>`Board Tested` | Legv6Embedded | 3-stage pipeline + 32-IRQ | Zynq-7020 passed (18% LUT, FreeRTOS) | [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

### Multi-Core Interconnects

| IP | Scope | Key Features | Verification Status | TRM |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 Core Fabric | 4-bank SRAM + spinlocks + IPI | Zynq-7020 4-core E3 passed (92% LUT) | [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 Core SCU | 1-cycle D$ snoop + exclusive mon | Sim passed (8C 512/512 STREX, 4,540 snoops) | [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSLC**](./cores/leg-slc/) | 1–8 Master L3 SLC | Configurable WB + bypass + 1-cycle snoop | Verilator strict / XSIM passed (106 hits, 79 evictions, 117 snoops) | [EN](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

All three new cores compare 260 KiB byte by byte and record CRC32. Trap tests include IRQ at full ROB and rollback. Peak IPC uses independent ADDs. Dual-core IPC is aggregate. LUTs are for one synthesized core.

[**CoreMark · RTL cycles per iteration**](verification/legv7max/benchmark/) · [TAGE](verification/legv7max/benchmark/tage.json)

| Max0Plus | Max9Performance | Max9Ultra |
| ---: | ---: | ---: |
| 308,830 | 206,467 (`LEG_SYNC=1` 226,990) | 186,669 (`LEG_SYNC=1` 220,212) |

¹ Max0Plus area was measured before the FP pipeline change.

[Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [Policy](PATENT_AND_TRADEMARK_POLICY.md)

---

People own architecture decisions, patent review and sign-off. AI assists with RTL, test vectors and documentation in three languages. Results rely on QEMU lockstep, Verilator / XSIM simulations, synthesis or board reports.
