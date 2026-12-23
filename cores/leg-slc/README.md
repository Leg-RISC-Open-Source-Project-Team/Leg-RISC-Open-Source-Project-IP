# LegSLC — Configurable Multi-Master Shared System-Level Cache (L3 SLC) IP

> **Project**: `Leg RISC Open Source Project` · **Release**: `Leg2026-24` · **License**: `Apache-2.0`  
> **FuseSoC**: [`leg_slc.core`](./leg_slc.core) (`leg:interconnect:leg_slc:1.0.0`) · **Manifest**: [`RELEASE_MANIFEST.json`](./RELEASE_MANIFEST.json)  
> **Technical Reference Manual**: [**English**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [**简体中文**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [**日本語**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md)

`LegSLC` ([`rtl/leg_slc.sv`](./rtl/leg_slc.sv)) is a standalone clean-room parameterized shared last-level cache (L3 SLC) interconnect IP designed for multi-core `Radix-Max9Performance`, `Radix-Max9Ultra`, and heterogeneous clusters:

- **Fully parameterized geometry**: Configurable `NUM_MASTERS` (1–8 round-robin masters), `SLC_KB` (`16` / `64` / `256` / `1024` KiB), `WAYS` (default 4-way set-associative), `LINE_BYTES` (default 32 B), and `CACHEABLE_HI4` (default `4'h4`).
- **Write-back, write-allocate, non-cacheable bypass & 1-cycle snoop broadcast**: Supports byte-enable writes, dirty eviction write-backs, pass-through bypass for uncacheable regions, and same-cycle peer snoop invalidation (`snoop_valid` / `snoop_paddr`).
- **FPGA & ASIC SRAM friendly**: Valid/dirty metadata stored in packed way-vectors; 1-cycle reset without resetting data/tag SRAM arrays.
- **MMIO control & telemetry window (`+0x00 .. +0x1C`)**: Enable/force write-through, full invalidate, full clean+invalidate, and `hits / misses / evictions / snoops` counters.

## Standalone Build & Simulation

### 1. Verilator (strict `-Werror-WIDTH -Werror-LATCH`)

```sh
verilator --binary --timing --sv -Wno-TIMESCALEMOD -Werror-WIDTH -Werror-LATCH   --top-module tb_leg_slc rtl/leg_slc.sv tb/tb_leg_slc.sv
./obj_dir/Vtb_leg_slc
```

Or from the IP repository root:

```sh
make lint
make sim
```

### 2. Vivado XSIM

```powershell
xvlog -sv rtl/leg_slc.sv tb/tb_leg_slc.sv
xelab tb_leg_slc -s sim_leg_slc
xsim sim_leg_slc -runall
```

Expected output: `LEG_SLC PASS hits=106 misses=103 evictions=79 snoops=117`.
