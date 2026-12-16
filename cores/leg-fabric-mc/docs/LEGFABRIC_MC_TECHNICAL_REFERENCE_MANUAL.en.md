# LegFabric-MC Multi-Core Interconnect IP & 2–4 Core Radix-Embedded3 Cluster TRM

> **Project**: `Leg RISC Open Source Project` · **IP**: `LegFabric-MC` (`Leg2026-9`, `Apache-2.0`)

`LegFabric-MC` (`rtl/leg_fabric_mc.sv`) is a clean-room, vendor-neutral SystemVerilog-2012 coherent shared-memory interconnect supporting **2 to 8 symmetric or asymmetric cores**. It provides zero-wait multi-port instruction fetch, a 4-bank word-interleaved shared SRAM (`addr[3:2]`) with per-bank rotating Round-Robin write arbiters and same-cycle cross-core write-to-read byte forwarding, a centralized **Global Exclusive Monitor** (`LDREX`/`STREX`), **32 atomic hardware Test-and-Set Spinlocks** (`0x5000_0100`), an **Inter-Processor Interrupt (IPI) Doorbell Matrix** (`0x5000_0200`), per-core banked `CORE_ID` (`0x5000_0000`), and `CORE_BOOT_ENABLE` (`0x5000_0008`).

| Cluster Configuration | Active Mask | Spinlock Torture | Global `LDREX`/`STREX` | 512-Elem Map-Reduce | Cluster Throughput | Bank Write Stalls |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **2-Core `Radix-Embedded3`** | `0x3` | `800 / 800` | `2400 / 2400` (`797` retries) | `0x101FB680` PASS | **`1.609 IPC`** | `1` cycle |
| **3-Core `Radix-Embedded3`** | `0x7` | `1200 / 1200` | `3600 / 3600` (`2,393` retries) | `0x101FB680` PASS | **`2.445 IPC`** | `3` cycles |
| **4-Core `Radix-Embedded3`** | `0xF` | `1600 / 1600` | `4800 / 4800` (`4,783` retries) | `0x101FB680` PASS | **`3.298 IPC`** | `6` cycles |

## Physical Mizar Z7 (`xc7z020clg400-2`) 4-Core Silicon Signoff
- **Post-Route Utilization & Timing**: `48,834 / 53,200` Slice LUTs (`91.79%`, including `1,536` `RAM64M` multi-port LUTRAMs), `7,767 / 106,400` FFs (`7.30%`, `0` latches), `16 / 220` DSP48E1 (`7.27%`), `WNS = +17.831 ns`, `TNS = 0.000 ns`, `WHS = +0.054 ns`.
- **Live JTAG `BSCANE2 USER4` Telemetry**: `Magic = 0x4C464D43` (`'LFMC'`), `Sig = 0x4D435041` (`'MCPA'`), `Active Mask = 0xF` (all 4 cores online), Spinlock `1600/1600`, Global `LDREX/STREX` `4800/4800` (`3,475` HW collisions caught), 4-Core Map-Reduce `0x101FB680 == 0x101FB680`, `3,009,090` instructions retired on live silicon with `Err = 0x00000000`.
