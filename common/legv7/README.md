# Shared floating-point unit

`leg_vfp_fpu` accepts one operation on `ready && start`. Values use the low
32 bits for single precision and integers. For CVT, `dp` selects the source
format. For multiply-accumulate, `c` is the accumulator. The product rounds
before addition. `flush` discards the operation and suppresses `done`.

The standalone XSIM test uses exact rational arithmetic and integer square roots.
Run `python verification/legv7max/vfp.py`. It checks 25,624 results and status
words including rounding, subnormals, NaNs, signed zeros and sticky exceptions.
This is unit coverage. The processor instruction decoder and register file
are separate from this module.
