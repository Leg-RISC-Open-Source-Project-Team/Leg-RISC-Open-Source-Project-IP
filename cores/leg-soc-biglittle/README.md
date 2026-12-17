# Leg SoC — 1+1 Transparent Heterogeneous big.LITTLE SMP

Clean-room **1+1 Transparent Heterogeneous SMP** platform with zero proprietary ARM IKS/CCI hardware switcher. Both Big (`capacity-dmips-mhz = <1024>`) and Little (`capacity-dmips-mhz = <600>`) cores are exposed equally under unified `LegSCU` + `LegDIC`, delegating all scheduling to open-source RISC-V / mainline Linux capacity-aware software.

## Contents

- `rtl/leg_soc_biglittle.sv`: 1+1 coherent cluster (`Core 0` Big dual-issue + `Core 1` Little single-issue, unified `LegSCU` + `LegDIC`).
- `sw/leg_rv_het_sched.c`: Open-source RISC-V-style capacity-aware heterogeneous scheduler (`fits_capacity`, live `taskset 0 ↔ 1` hot-migration via `SGI #0`, `LDREX/STREX` + `LegSCU` snoop stress).
- `linux/leg-biglittle-1p1.dts`: Mainline Linux Device Tree with `capacity-dmips-mhz = <1024>` / `<600>`.
- `linux/leg_smp_ops.c` & `linux/leg_biglittle_defconfig`: Mainline Linux `CONFIG_SMP` + `asym_cpu_capacity` + `CONFIG_ENERGY_MODEL` bring-up glue (`SCU_BOOT_RELEASE`).
