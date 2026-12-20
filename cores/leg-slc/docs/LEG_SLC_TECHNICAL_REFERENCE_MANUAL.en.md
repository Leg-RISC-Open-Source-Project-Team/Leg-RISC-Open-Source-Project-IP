# LegSLC Technical Reference Manual

> **Version**: `Leg2026-24` · **VLNV**: `leg:interconnect:leg_slc:1.0.0` · **License**: `Apache-2.0`  
> **Languages**: [简体中文](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · **English** · [日本語](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 1. Overview

`LegSLC` (`cores/leg-slc/rtl/leg_slc.sv`) is a standalone, clean-room, parameterizable **System-Level Cache (Shared L3 SLC) interconnect IP** released under the Leg RISC Open Source Project. Sitting between a multi-core CPU cluster (`Radix-Max9Performance`, `Radix-Max9Ultra`, or `LegSCU`-coherent clusters / DMA masters) and external DRAM, it provides round-robin multi-master arbitration, write-back/write-allocate caching, non-cacheable bypass, and 1-cycle peer snoop invalidation broadcasts.

When instantiating `Radix-Max9Performance` or `Radix-Max9Ultra` with `L3_KB = 0`, each core's private internal L3 is bypassed so multiple cores share a single external `LegSLC`.

---

## 2. Parameters

| Parameter | Type | Default | Description |
| :--- | :--- | ---: | :--- |
| `NUM_MASTERS` | `int` | `4` | Number of upstream master ports (`1..8`), round-robin arbitrated |
| `SLC_KB` | `int` | `256` | Total SLC capacity in KiB (e.g. `16`, `64`, `256`, `1024`) |
| `WAYS` | `int` | `4` | Set associativity (invalid-way-first allocation, per-set round-robin eviction) |
| `LINE_BYTES` | `int` | `32` | Cache line size in bytes (power-of-2 multiple of 4, e.g. `16`, `32`, `64`) |
| `CACHEABLE_HI4` | `logic [3:0]` | `4'h4` | Upper 4-bit physical address prefix treated as cacheable (all others bypass) |

---

## 3. Port Interface

| Group | Signals | Dir | Width | Description |
| :--- | :--- | :---: | :--- | :--- |
| Clock / Reset | `clk`, `rst_n` | In | `1` | Rising-edge clock, active-low async reset |
| Upstream Masters | `m_req`, `m_we` | In | `[NUM_MASTERS-1:0]` | Per-master request and write enable |
| Upstream Masters | `m_be` | In | `[NUM_MASTERS-1:0][3:0]` | Byte enables (supports partial byte-merge writes) |
| Upstream Masters | `m_addr`, `m_wdata` | In | `[NUM_MASTERS-1:0][31:0]` | Physical address and 32-bit write data |
| Upstream Masters | `m_ready`, `m_rvalid` | Out | `[NUM_MASTERS-1:0]` | Request accept handshake and completion/read-valid pulse |
| Upstream Masters | `m_rdata` | Out | `[NUM_MASTERS-1:0][31:0]` | Read return data |
| Peer Snoop | `snoop_valid` | Out | `[NUM_MASTERS-1:0]` | 1-cycle peer invalidation mask on coherent writes |
| Peer Snoop | `snoop_paddr` | Out | `[31:2]` | Physical word address of coherent write |
| Downstream Memory | `mem_req`, `mem_we`, `mem_be` | Out | `1` / `1` / `4` | Backing memory 32-bit beat request interface |
| Downstream Memory | `mem_addr`, `mem_wdata` | Out | `32` | Backing physical address and writeback/bypass data |
| Downstream Memory | `mem_ready`, `mem_rvalid`, `mem_rdata` | In | `1` / `1` / `32` | Supports arbitrary downstream backpressure and wait states |
| MMIO Window | `reg_we`, `reg_addr`, `reg_wdata`, `reg_rdata` | In/Out | `1` / `8` / `32` / `32` | Control & telemetry register port |
| Telemetry | `perf_hits`, `perf_misses`, `perf_evictions`, `perf_snoops`, `maint_busy` | Out | `32` × 4 / `1` | Hardware counters and maintenance busy flag |

---

## 4. Microarchitecture

- **Arbitration & Hit Path**: In `S_IDLE`, a rotating pointer `rr_ptr` grants one requesting master. Cache hits complete in 1 cycle (when not in force-write-through mode), broadcasting `snoop_valid` to all peer masters on coherent writes.
- **Miss & Eviction Pipeline**:
  1. Allocates an invalid way in the target set first; otherwise selects the victim via `repl_ptr[set]`.
  2. Dirty victims are written back word-by-word in `S_WB_REQ` (`perf_evictions++`).
  3. The requested line is filled from downstream memory (`S_FILL_REQ` / `S_FILL_WAIT`), merging partial byte-enable write data on write misses and marking the line dirty.
  4. Coherent writes broadcast `snoop_valid` / `snoop_paddr` to peer masters upon completion.
- **Non-Cacheable Bypass & Force Write-Through**: Requests outside `CACHEABLE_HI4` or while `slc_enable=0` traverse `S_BYPASS`; writes while `force_wt=1` also commit downstream via `S_WT_WRITE`.
- **O(1) Reset & SRAM Friendliness**: `way_valid` and `way_dirty` are packed per-way bitvectors cleared in 1 cycle; `tag_mem` and `data_mem` have no reset logic for clean FPGA BRAM / ASIC SRAM inference.

---

## 5. MMIO Control & Telemetry Register Map

| Offset | Register | Access | Reset | Description |
| :--- | :--- | :---: | :--- | :--- |
| `+0x00` | `SLC_CTRL` | R/W | `0x0000_0001` | `bit[0]`: SLC enable (default 1); `bit[1]`: force write-through |
| `+0x04` | `SLC_CONFIG` | RO | Encoded | `{SLC_KB[15:0], WAYS[7:0], LINE_BYTES[7:0]}` |
| `+0x08` | `SLC_MAINT` | WO | `0x0000_0000` | `bit[0]=1`: invalidate all (1 cycle); `bit[1]=1`: clean + invalidate all (`maint_busy=1` while scanning) |
| `+0x10` | `SLC_HITS` | RO | `0x0000_0000` | Cache hit counter |
| `+0x14` | `SLC_MISSES` | RO | `0x0000_0000` | Cache miss counter |
| `+0x18` | `SLC_EVICTIONS` | RO | `0x0000_0000` | Dirty eviction / flush writeback counter |
| `+0x1C` | `SLC_SNOOPS` | RO | `0x0000_0000` | Peer snoop broadcast counter |

---

## 6. Standalone Verification Summary

`tb/tb_leg_slc.sv` verifies a 4-master 16 KiB 4-way 32B-line instance with periodic downstream backpressure (`mem_ready` stalled 1 out of every 5 cycles) across:
1. `SLC_CONFIG` readback;
2. Cold read miss fill and cross-master shared hit;
3. Partial byte-enable (`4'b0110`) write hit and peer snoop broadcast verification;
4. 5-way set conflict forcing dirty eviction writeback to backing DRAM;
5. Non-cacheable MMIO bypass read/write;
6. 200-operation randomized multi-master stress (mixed reads, partial-BE writes, set conflicts);
7. Full Clean + Invalidate maintenance (`SLC_MAINT=0x2`) followed by bit-exact verification of all 64 KiB backing DRAM.

Observed result (both Vivado XSIM and Verilator `-Werror-WIDTH -Werror-LATCH`): `LEG_SLC PASS hits=106 misses=103 evictions=79 snoops=117`.
