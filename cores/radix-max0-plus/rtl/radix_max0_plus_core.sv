`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module radix_max0_plus_core
    import legv7_pkg::*;
#(
    parameter int          CORE_ID      = 0,
    parameter int          NUM_CORES    = 2,
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000,
    parameter logic [31:0] PERIPHBASE   = 32'h1F00_0000,
    parameter bit          ENABLE_VFP        = 1'b1,
    parameter bit          ALLOW_HW_DIV      = 1'b1
)(
    input  logic        clk,
    input  logic        rst_n,

    // 96-Bit (3-Word) Physical Instruction Fetch Bus
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,
    input  logic [31:0] ibus_rdata2,

    // Coherent Cluster Data & Hardware Page-Table-Walker Bus
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_ren,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
    input  logic [31:0] dbus_rdata,
    input  logic        dbus_ready    = 1'b1,

    // Global Coherent Exclusive Monitor Hooks (LegSCU)
    output logic [1:0]  excl_op,
    output logic [31:2] excl_paddr,
    input  logic        excl_strex_ok = 1'b1,

    // LegSCU Hardware L1 D-Cache Coherency Snoop Port
    output logic        smp_coherent_en, // ACTLR.SMP && SCTLR.C
    input  logic        snoop_valid   = 1'b0,
    input  logic [31:2] snoop_paddr   = 30'd0,
    input  logic        scu_inv_all   = 1'b0,

    // Interrupts (LegDIC Banked CPU Interface) & SMP Event Bus
    input  logic        ext_irq       = 1'b0,
    input  logic        ext_fiq       = 1'b0,
    input  logic        event_in      = 1'b0,
    output logic        sev_out,

    // Hardware Telemetry & Lockstep Verification Commit Hooks
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic        dbg_dual_retired,
    output logic [1:0]  dbg_retire_cnt,
    output logic        dbg_trap_event,
    output logic [31:0] dbg_exec_pc0,
    output logic [31:0] dbg_exec_pc1,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_issues,
    output logic [31:0] perf_dcache_hits,
    output logic [31:0] perf_snoop_inv,
    output logic [31:0] perf_tlb_walks
);
    radix_max0_perf_core #(
        .CORE_ID(CORE_ID),
        .NUM_CORES(NUM_CORES),
        .PATENT_EPOCH(PATENT_EPOCH),
        .RESET_PC(RESET_PC),
        .PERIPHBASE(PERIPHBASE),
        .ENABLE_VFP(ENABLE_VFP),
        .ALLOW_HW_DIV(ALLOW_HW_DIV),
        .COMPACT(1),
        .ENABLE_DUAL_ISSUE(0)
    ) engine (.*);
endmodule
