# LegSLC — 可配置多主共享系统级缓存互联 IP（System-Level Cache / L3 SLC）

> **所属项目**：`Leg RISC Open Source Project` · **许可证**：`Apache-2.0`

`LegSLC`（`rtl/leg_slc.sv`）是面向多核 `Radix-Max9Performance` / `Radix-Max9Ultra` 与异构集群设计的**原生净室参数化系统级共享末级缓存（L3 SLC）互联 IP**：

- **容量与几何全参数化**：支持 `SLC_KB`（如 `16` / `64` / `256` / `1024` KiB）、`WAYS`（默认 4 路组相联）、`LINE_BYTES`（默认 32B）、`NUM_MASTERS`（1–8 主端口轮转公平仲裁）。
- **写回 + 写分配 + 非缓存旁路**：支持按字节使能写入、脏行替换写回、非缓存地址段（如 MMIO）直通旁路，以及同拍对端主设备侦听失效广播（`snoop_valid` / `snoop_paddr`）。
- **FPGA & ASIC SRAM 友好**：有效位与脏位采用按路打包位向量，复位仅需 1 周期且不复位数据/标签 SRAM 阵列。
- **MMIO 控制与遥测窗（`+0x00 .. +0x1C`）**：支持开关/强制写穿、全失效与全清刷（Clean + Invalidate），以及 `hits / misses / evictions / snoops` 硬件计数器。

## 仿真回归

```sh
make lint
make sim
```

或使用 Vivado XSIM：

```powershell
xvlog -sv cores/leg-slc/rtl/leg_slc.sv cores/leg-slc/tb/tb_leg_slc.sv
xelab tb_leg_slc -s sim_leg_slc
xsim sim_leg_slc -runall
```
