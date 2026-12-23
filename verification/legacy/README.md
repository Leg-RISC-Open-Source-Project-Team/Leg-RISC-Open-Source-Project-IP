# Processor IP Build & Boot Smoke Tests

[GitHub Actions](../../.github/workflows/ci.yml) builds the public top-level module of all 10 processor cores using the exact RTL source lists in `make lint`. Each core runs standalone for 256 cycles and checks instruction retirement, store addresses, store data, byte enables, and store count.

| Boot Mode | Processors |
|---|---|
| Thumb vector table | Embedded0, Embedded0Plus, Embedded3 |
| A32 | RT4, Max0, Max0Plus, Max0Performance, Max9, Max9Performance, Max9Ultra |

Every core computes `37 + 5` and stores `42` to address `0x40`. Embedded cores perform 1 store. A32 cores additionally check memory barriers, halfword multiply, dual-word load/store, extend/rotate, and byte exclusive stores (`RT4`: 8 stores). VFP-enabled Max cores additionally verify `VMSR`, `VABS`, `VPUSH`, `VPOP`, stack contents, and `SP` (13 stores).

`Max9Performance` and `Max9Ultra` also cross-check their FuseSoC IP manifests, ROB depths, and tag widths. See [Legv7Max Lockstep](../legv7max/) for full instruction-by-instruction verification.

Run from the IP repository root (defaults to Vivado XSIM; set `LEG_SIM=verilator` to match CI):

```bash
python verification/legacy/smoke.py radix-max9
python verification/legacy/smoke.py --help
```
