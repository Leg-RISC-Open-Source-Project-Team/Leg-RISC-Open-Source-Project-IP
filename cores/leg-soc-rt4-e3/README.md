# Leg SoC — Radix-RT4 + Radix-Embedded3 Heterogeneous AMP

Clean-room asymmetric multiprocessing (AMP) SoC pairing a **Radix-RT4** (`Legv7Realtime`, 2-wide in-order + TCM + 8-region MPU + deterministic `FIQ`) with a **Radix-Embedded3** (`Legv7Embedded`, 3-stage Harvard + `LegVIC` + Thumb-2).

## Highlights

- **Shared 4 KB Dual-Port IPC SRAM** (`0x3000_0000`) for zero-wait ring buffers.
- **Bidirectional Hardware Doorbells** (`0x3000_2000`): `E3 → RT4 FIQ` (5-cycle minimum latency) and `RT4 → E3 LegVIC IRQ #0`.
- **Write-to-Claim Hardware Spinlocks**: zero read-side-effect atomic locks immune to core store-to-load forwarding (`128/128` contention stress passed).
- **Open-Source Dual-Firmware IPC Stack** (`sw/leg_amp_ipc.h`, `sw/rt4_realtime_fw.c`, `sw/e3_housekeeping_fw.c`): compiles directly with `arm-none-eabi-gcc -mcpu=cortex-r4` and `-mcpu=cortex-m3`.

## XSIM Signoff

- Signature: `0x5234E301` (`PASS=1, FAIL=0`)
- Round-trip CRC32 frames: `32/32` (`0` errors)
- Shared hardware spinlocks: `128/128`
- Combined cluster throughput: `1.790 IPC` (`RT4` 4,514 inst / 648 dual-issues + `E3` 3,779 inst in 4,634 cycles)
