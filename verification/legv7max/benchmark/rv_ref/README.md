# RISC-V comparison inputs (`rv_ref`)

Same-yardstick open-source RISC-V reference benchmark using pinned CoreMark
`96a71e474305e2ba177bcc5427a46f5429582bc8`, performance seeds `0, 0, 0x66`,
2,000 B dataset, GCC 14 `-O2`, 256 KiB of 1-cycle synchronous RAM at
`0x40000000`, and a status mailbox at `0x4003ff00` checking all five CRCs
(`e9f5 e714 1fd7 8e3a e714`).

## Reproduce

```sh
# 1. Fetch pinned CVA6 / NaxRiscv / CoreMark outside the IP tree and build ELF images
#    (requires xPack riscv-none-elf-gcc 14.x in PATH)
python verification/legv7max/benchmark/rv_ref/prepare.py ../rv-work --cc riscv-none-elf-gcc
git -C ../rv-work/cva6 submodule update --init --depth 1 core/cvfpu core/cache_subsystem/hpdcache
git -C ../rv-work/cva6/core/cvfpu submodule update --init --depth 1 src/fpu_div_sqrt_mvp

# 2. Run OpenHW CVA6 (cv32a60x 1-wide & profile_perf32_obi 2-wide) on Verilator 5.54 (or --sim xsim)
python verification/legv7max/benchmark/rv_ref/sim_cva6.py ../rv-work/cva6 ../rv-sim \
  --target cv32a60x --sim verilator --objcopy riscv-none-elf-objcopy \
  --elf ../rv-work/rv32im.elf --elf ../rv-work/rv32im_zba_zbb.elf --elf ../rv-work/rv32imc_zba_zbb.elf

python verification/legv7max/benchmark/rv_ref/sim_cva6.py ../rv-work/cva6 ../rv-sim \
  --target profile_perf32_obi --sim verilator --objcopy riscv-none-elf-objcopy \
  --elf ../rv-work/rv32im.elf --elf ../rv-work/rv32im_zba_zbb.elf --elf ../rv-work/rv32imc_zba_zbb.elf
```

`tb_cva6_obi.sv` models a 1-cycle synchronous OBI 1.6 RAM with proper `gnt`/`rready`
handshake and same-cycle write-first byte forwarding (matching `Max9`'s `LEG_SYNC=1`
synchronous SRAM model). For integer CoreMark builds, `c.RVF = 0` is set in the
CVA6 config overrides.

## Measured Results (OpenHW CVA6 `bc70d82d`, xPack GCC 14.2.0-3 `-O2`, Verilator 5.54)

| Core / Config | ISA | Cycles ↓ | Inst | IPC | Est. CM/MHz ↑ | CRC |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| CVA6 `cv32a60x` (1-wide OBI) | `rv32im` | 403,903 | 313,790 | 0.777 | 2.476 | 5/5 |
| CVA6 `cv32a60x` (1-wide OBI) | `rv32im_zba_zbb` | 395,539 | 303,041 | 0.766 | 2.528 | 5/5 |
| CVA6 `cv32a60x` (1-wide OBI) | `rv32imc_zba_zbb` | 367,395 | 303,041 | 0.825 | 2.722 | 5/5 |
| CVA6 `profile_perf32_obi` (2-wide OBI) | `rv32im` | 271,513 | 313,790 | 1.156 | 3.683 | 5/5 |
| CVA6 `profile_perf32_obi` (2-wide OBI) | `rv32im_zba_zbb` | 267,293 | 303,041 | 1.134 | 3.741 | 5/5 |
| CVA6 `profile_perf32_obi` (2-wide OBI) | `rv32imc_zba_zbb` | 250,169 | 303,042 | 1.211 | 3.997 | 5/5 |

## Caveats

- All numbers are single-iteration RTL cycle counts (not official 10-second EEMBC CoreMark scores).
- OpenHW CVA6 is a silicon-proven, timing-closed 6-stage core (~50–100+ MHz on XC7Z020 with full Sv32 Linux), whereas `Max9Performance` / `Max9Ultra` currently prioritize microarchitectural IPC and have not yet been deeply pipelined or PRF-separated for high FPGA Fmax.
- `NaxRiscv` (`9f452d50`) is pinned in `prepare.py` for future Scala/SpinalHDL RTL generation; no NaxRiscv RTL cycles are claimed here.
