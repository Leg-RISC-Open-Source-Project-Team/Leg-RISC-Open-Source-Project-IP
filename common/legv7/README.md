# Shared floating-point unit

`leg_vfp_fpu` accepts one operation on `ready && start` and uses a Radix-16
restoring iterator (4 bits/cycle: 14-cycle FP64 / 7-cycle FP32 `VDIV`/`VSQRT`).
Values use the low 32 bits for single precision and integers. For CVT, `dp`
selects the source format. For multiply-accumulate, `c` is the accumulator. The
product rounds before addition. `flush` discards the operation and suppresses
`done`.

The standalone XSIM test uses exact rational arithmetic and integer square roots.
Run `python verification/legv7max/vfp.py`. It checks 25,624 results and status
words including rounding, subnormals, NaNs, signed zeros and sticky exceptions.
`Max9`, `Max9Performance`, and `Max9Ultra` integrate `leg_vfp_fpu` directly with
a unified 16×64-bit `D0–D15` / `S0–S31` register file, 64-bit out-of-order
renaming (`vrat_hi`), a decoupled `CDB4` divider/sqrt port, CP10/CP11
`VLDR`/`VSTR`/`VLDM`/`VSTM`/`VPUSH`/`VPOP`, and full sticky `FPSCR` exception
tracking (verified with QEMU lockstep `fp64`/`fp64_flags`/`fp64_mem`/`fp64_alias`
and 0-ULP hard-float `nbody` up to 1.024 IPC on `Max9Ultra`).
