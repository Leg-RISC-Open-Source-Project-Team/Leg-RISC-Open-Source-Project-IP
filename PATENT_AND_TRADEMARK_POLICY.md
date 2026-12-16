# Leg RISC Open Source Project — Leg v7 专利与商标合规政策（Patent & Trademark Policy）

> **所属顶层开源项目**：`Leg RISC Open Source Project`  
> **所属架构子项目**：`Leg v7`（`Legv7Max` / `Legv7Realtime` / `Legv7Embedded`）  
> **生效版本**：`Leg2026-1`（生效基准日：`2026-12-16`）

---

## 1. 独立性声明与非法律意见免责（Non-Affiliation & Legal Disclaimer）

1. **完全独立项目**：`Leg RISC Open Source Project` 及其下属架构子项目 `Leg v7`（包括 `legv7-isa` 规范仓库与下游硬件核仓库 `radix-max9`、`radix-rt4`、`radix-embedded3`）是完全独立的开源研究与工程社区项目，**与 Arm Limited（安谋有限公司）及其任何子公司、关联方或授权商不存在任何隶属、赞助、背书、许可或合作关系**。
2. **非正式法律意见**：本仓库中的专利过期审计数据库（`patents/core_patents_2026_2036.{json,csv}`）与门控工具链基于 USPTO 与 Google Patents 公开档案整理，旨在为开源社区提供透明的工程自检基线，不构成执业律师出具的正式自由实施（FTO, Freedom-to-Operate）法律意见书。商业流片（ASIC Tape-out）或大规模商业分发用户应在投片前结合目标销售司法管辖区完成独立法务复核。

---

## 2. 第三方受保护商标禁用准则（Strict Clean-Room Nomenclature Policy）

专利期满进入公有领域**绝不意味着相关商业品牌商标进入公有领域**（注册商标只要按期续展即持续有效）。因此，`Leg RISC Open Source Project` 强制执行以下命名隔离红线：

1. **禁止使用受保护第三方商标命名**：
   - 在任何项目名、仓库名、Python 包名、CLI 命令名、处理器核名、RTL 模块名、总线接口名或头文件宏定义中，**严禁使用** `ARM`、`ARMv7`、`Cortex`、`Thumb`、`Thumb-2`、`NEON`、`TrustZone`、`CoreSight`、`AMBA` 等受第三方商标保护的词汇。
2. **强制使用 `Leg RISC ISA` 独立命名体系**：
   - 顶层项目：**`Leg RISC Open Source Project`**
   - 32 位多模子架构：**`Leg v7`**
   - 三大架构 Profile：**`Legv7Max`**、**`Legv7Realtime`**、**`Legv7Embedded`**
   - 指令流编码称谓：**`A32`**（定长 32 位）、**`T16`**（紧凑 16 位）、**`T32`**（变长 32 位双半字）
   - 内部微架构组件：**`LegUop`**（内部定长精简微操作，完全不含 RV32）、**`LegVIC`**（嵌入式向量中断控制器）
3. **事实性指称引用边界**：仅在 `patents/` 原始专利档案元数据引用或学术文献/历史兼容背景说明中允许以客观事实描述方式提及原权利人名称，且所有第三方商标均归其各自合法所有人所有。

---

## 3. Clean-Room 法定专利期满准入准则（Statutory Expiration & USPTO PTA Rule）

任何指令编码、系统寄存器字段或微架构机制要进入 `Leg v7` 某一年度版本（`--epoch YYYY`），必须同时满足以下**四项法定准入条件**：

### 3.1 最晚法定期满日核算（含 USPTO PTA 延误补偿）
- **美国专利（`35 U.S.C. § 154`）**：
  $$\text{Statutory Expiration Date} = \text{Earliest Effective US Non-Provisional Filing Date} + 20\text{ Years} + \text{USPTO PTA Days}$$
  - **严禁仅按“申请日 + 20 年”估算**！必须逐件核查专利授权书扉页及 USPTO Patent Center 记载的 **Patent Term Adjustment (`PTA`)** 天数与是否存在 **Terminal Disclaimer（终端放弃声明）**。
  - *典型判例*：`US7856532B2` 申请于 `2006-11-03`，虽然在 `2026-11-03` 已满 20 年，但因享有 **397 天 USPTO PTA**，其真实法定期满日顺延至 **`2027-12-05`**。因此，在 `Leg2026-1`（`2026-12-16` 基线）中该专利必须被判定为 **ACTIVE（有效期内）** 并严格隔离至 `2028` 纪元！
- **专利族与延续案核查（Continuations & Divisionals）**：
  - 必须同步检索同一优先权家族下的全部分案（Divisional）与延续案（Continuation），以家族内覆盖目标权利要求的**最晚有效专利失效日**作为准入锚点。
- **全球多司法管辖区对齐（EP / CN / JP / GB / KR）**：
  - 欧洲、中国、日本、英国等管辖区对发明专利实行严格的“自申请日起 20 年”保护期（无美国式审查延误 PTA 顺延），且需每年缴纳年费维持。因此，以含 USPTO PTA 的美国最晚失效日与全球同族最晚申请日满 20 年的**较晚者**作为解锁门槛，即可确保全球同步合规。

### 3.2 未到期专利的强制硬隔离与公有领域绕行
1. **指令层硬拦截**：所有关联专利在目标纪元尚未期满的指令（如 `2026` 基线下的 `VLD2..4.8`、`VTBL.8`、`HVC`、`ERET`、`VFMA.F32`、`VCVTB.F16.F32`、`SMLAD`），必须在 `tools/legv7_asm.py` 中默认抛出 `PatentQuarantineError`，并在对应硬件 RTL 译码器中确定性触发未定义指令异常（`MODE_UND` / `HardFault`）。
2. **微架构层经典教科书绕行**：对未过期的微架构实现专利，下游 RTL 核心只能采用 **1995 年以前发表的公有领域经典计算机体系结构论文/教材方案**（如 1967 IBM Tomasulo 算法、1985 Smith & Pleszkun 精确异常 ROB、1993 WRL McFarling `gshare` 分支预测器、1994 Baer & Chen 步长预取器、直映写通缓存及多微操作序列器）。
3. **2037+ 红线禁区隔离**：凡法定期满日在 `2037-01-01` 及以后的有效专利（收录于 `docs/CORE_PATENT_EXPIRATION_TABLE.md` 表 3），在整个 `Leg v7` 2026–2036 十年路线图内列为永久红线禁区，拒绝接受任何触碰其权利要求的 PR。

### 3.3 Clean-Room 信息屏障（Clean-Room Development Hygiene）
贡献者在编写 `legv7-isa` 规范与配套硬件 RTL 时：
- **严禁查阅、反编译、复制或衍生**任何第三方商业保密 RTL 源码（如商业授权 Verilog/VHDL 网表或泄露代码）；
- 仅可依据公开发表的历史指令编码手册互操作性事实、IEEE 标准（如 IEEE 754-2008）、公开学术论文以及**已确认法定期满进入公有领域的专利说明书公开文本**进行独立正向设计。
