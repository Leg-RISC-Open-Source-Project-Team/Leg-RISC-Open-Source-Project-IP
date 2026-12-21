# RISC-V comparison inputs

Run `python verification/legv7max/benchmark/rv_ref/prepare.py ../rv-work --submodules`.
The script pins CVA6, NaxRiscv and CoreMark outside the IP tree and builds
RV32IM and RV32IM_Zba_Zbb ELF images. The linker script expects 256 KiB of
zeroed RAM at `0x40000000` and a status mailbox at `0x4003ff00`.

Use GCC 14, `-O2`, performance seeds 0, 0, 0x66 and one-cycle synchronous RAM.
Check all five CRCs against the Leg monitor before comparing cycles. The local
GCC 13.4 build only checks compilation. No RISC-V RTL timing results are claimed.
