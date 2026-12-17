/*
 * leg_smp_ops.c — Minimal Mainline Linux SMP Enable-Method for LegSCU
 *
 * Releases secondary cores via LegSCU SCU_BOOT_RELEASE (PERIPHBASE + 0x0008).
 * All heterogeneous scheduling (capacity-dmips-mhz / asym_cpu_capacity / EAS)
 * is handled natively by mainline Linux kernel — identical to RISC-V big.LITTLE.
 *
 * SPDX-License-Identifier: GPL-2.0-only
 */
#include <linux/init.h>
#include <linux/io.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <asm/smp.h>

#define LEG_SCU_CTRL         0x00
#define LEG_SCU_BOOT_RELEASE 0x08

static void __iomem *leg_scu_base;

static void __init leg_smp_prepare_cpus(unsigned int max_cpus)
{
    struct device_node *np = of_find_compatible_node(NULL, NULL, "leg-risc,leg-scu");
    if (!np)
        return;
    leg_scu_base = of_iomap(np, 0);
    of_node_put(np);
    if (leg_scu_base)
        writel_relaxed(1u, leg_scu_base + LEG_SCU_CTRL);
}

static int leg_boot_secondary(unsigned int cpu, struct task_struct *idle)
{
    u32 mask;
    if (!leg_scu_base || cpu >= 8)
        return -ENODEV;
    mask = readl_relaxed(leg_scu_base + LEG_SCU_BOOT_RELEASE);
    writel_relaxed(mask | (1u << cpu), leg_scu_base + LEG_SCU_BOOT_RELEASE);
    dsb_sev();
    return 0;
}

static const struct smp_operations leg_biglittle_smp_ops __initconst = {
    .smp_prepare_cpus = leg_smp_prepare_cpus,
    .smp_boot_secondary = leg_boot_secondary,
};

CPU_METHOD_OF_DECLARE(leg_scu_boot, "leg-risc,scu-boot-release", &leg_biglittle_smp_ops);
