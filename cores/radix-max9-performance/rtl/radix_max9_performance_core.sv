`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module radix_max9_performance_core
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC = 32'h0000_0000,
    parameter int CORE_ID = 0,
    parameter bit SMP = 0,
    parameter bit SYNC_DMEM = 0,
    parameter bit OOO_RAM = 0,
    parameter logic [31:0] RAM_BASE = 32'h40000000,
    parameter int L1I_KB = 16,
    parameter int L1D_KB = 16,
    parameter int L2_KB = 128,
    parameter int L3_KB = 256,
    parameter int ITLB_ENTRIES = 16,
    parameter int DTLB_ENTRIES = 16,
    parameter int STLB_SETS = 32,
    parameter int DSB_SETS = 16,
    parameter int RAS_DEPTH = 8,
    parameter int SB_ENTRIES = 8
)(
    input  logic        clk,
    input  logic        rst_n,

    // 64-bit Dual-Instruction Physical Fetch Bus
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,

    // Physical Data & Hardware Page-Table Walker Bus (Combinational rpaddr for 0-wait Load!)
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
    input  logic [31:0] dbus_rdata,

    // External Interrupts
    input  logic        ext_irq,
    input  logic        ext_fiq,

    // Hardware Telemetry & Debug Readback
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_s0,
    output logic [31:0] dbg_s1,
    output logic [31:0] dbg_s2,
    output logic [31:0] dbg_dfsr,
    output logic [31:0] dbg_dfar,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_retires,
    output logic [31:0] perf_ooo_execs,
    output logic [31:0] perf_bp_hits,
    output logic [31:0] perf_tlb_walks,
    input logic dbus_ready = 1'b1,
    input logic snoop_valid = 1'b0,
    input logic [31:2] snoop_paddr = '0,
    input logic scu_inv_all = 1'b0,
    input logic strex_ok = 1'b1,
    output logic [1:0] excl_op,
    output logic [31:2] excl_word,
    output logic pf_req,
    output logic [31:0] pf_addr,
    input logic pf_ready = 0,
    input logic [127:0] pf_data = 0,
    output logic [31:0] pf_fills, pf_uses,
    output logic coherent_en,
    // Optional non-faulting 256 KiB RAM read port. Return each ID once.
    output logic rd_valid,
    output logic [1:0] rd_id,
    output logic [31:0] rd_addr,
    input logic rd_ready = 0,
    input logic rd_rsp_valid = 0,
    input logic [1:0] rd_rsp_id = 0,
    input logic [31:0] rd_rsp_data = 0,
    output logic rd_rsp_ready,
    output logic dbus_ren
);
    localparam int ROB_ENTRIES = 32;
    max9_core #(
        .ROB_ENTRIES(ROB_ENTRIES),
        .PATENT_EPOCH(PATENT_EPOCH),
        .RESET_PC(RESET_PC),
        .CORE_ID(CORE_ID),
        .SMP(SMP), .SYNC_DMEM(SYNC_DMEM), .OOO_RAM(OOO_RAM), .RAM_BASE(RAM_BASE),
        .L1I_KB(L1I_KB), .L1D_KB(L1D_KB), .L2_KB(L2_KB), .L3_KB(L3_KB),
        .ITLB_ENTRIES(ITLB_ENTRIES), .DTLB_ENTRIES(DTLB_ENTRIES), .STLB_SETS(STLB_SETS),
        .DSB_SETS(DSB_SETS), .RAS_DEPTH(RAS_DEPTH), .SB_ENTRIES(SB_ENTRIES),
        .PERFORMANCE(1), .ULTRA(0)
    ) engine (.ibus_rdata2(0),.ibus_rdata3(0),.*);
endmodule
