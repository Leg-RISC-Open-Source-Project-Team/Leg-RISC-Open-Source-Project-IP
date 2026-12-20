# LegSLC — 可配置多主共享系统级缓存互联 IP（System-Level Cache / L3 SLC）

> **所属项目**：`Leg RISC Open Source Project` · **版本标签**：`Leg2026-24` · **许可证**：`Apache-2.0`  
> **FuseSoC 清单**：[`leg_slc.core`](./leg_slc.core)（`leg:interconnect:leg_slc:1.0.0`） · **发布清单**：[`RELEASE_MANIFEST.json`](./RELEASE_MANIFEST.json)  
> **三语技术参考手册**：[**简体中文**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語**](./docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md)

`LegSLC`（[`rtl/leg_slc.sv`](./rtl/leg_slc.sv)）是面向多核 `Radix-Max9Performance` / `Radix-Max9Ultra` 及异构集群独立发布的**原生净室参数化共享末级缓存（L3 SLC）互联 IP**：

- **容量与几何全参数化**：支持 `NUM_MASTERS`（1–8 主端口轮转公平仲裁）、`SLC_KB`（如 `16` / `64` / `256` / `1024` KiB）、`WAYS`（默认 4 路组相联）、`LINE_BYTES`（默认 32B）与 `CACHEABLE_HI4`（默认 `4'h4`）。
- **写回 + 写分配 + 非缓存旁路 + 1 周期侦听广播**：支持按字节使能写入、脏行替换写回、非缓存地址段直通旁路，以及同拍对端主设备侦听失效广播（`snoop_valid` / `snoop_paddr`）。
- **FPGA & ASIC SRAM 友好**：有效位与脏位采用按路打包位向量，复位仅需 1 周期且不复位数据/标签 SRAM 阵列。
- **MMIO 控制与遥测窗（`+0x00 .. +0x1C`）**：支持开关/强制写穿、全失效与全清刷（Clean + Invalidate），以及 `hits / misses / evictions / snoops` 硬件计数器。

## 独立构建与仿真

### 1. Verilator（开源，严格 `-Werror-WIDTH -Werror-LATCH`）

```sh
verilator --binary --timing --sv -Wno-TIMESCALEMOD -Werror-WIDTH -Werror-LATCH \
  --top-module tb_leg_slc rtl/leg_slc.sv tb/tb_leg_slc.sv
./obj_dir/Vtb_leg_slc
```

或在 IP 仓库根目录直接执行：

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

预期输出：`LEG_SLC PASS hits=106 misses=103 evictions=79 snoops=117`。
