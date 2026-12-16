`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Release: Leg2026-7
// Module:  radix_rt4_core
// Clean-Room Legv7Realtime 2-Wide In-Order Hard Real-Time Core ("Leg Radix-RT4")
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_rt4_core #(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000
)(
    input  logic        clk,
    input  logic        rst_n,
    output logic [31:0] itcm_addr,
    input  logic [31:0] itcm_rdata0,
    input  logic [31:0] itcm_rdata1,
    output logic [31:0] dtcm_raddr,
    output logic        dtcm_req,
    output logic        dtcm_we,
    output logic [3:0]  dtcm_be,
    output logic [31:0] dtcm_addr,
    output logic [31:0] dtcm_wdata,
    input  logic [31:0] dtcm_rdata,
    input  logic        ext_fiq,
    input  logic        ext_irq,
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_dfsr,
    output logic [31:0] dbg_dfar,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_issues,
    output logic [31:0] perf_mpu_aborts
);

    rt4_core #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .RESET_PC     (RESET_PC)
    ) u_radix_rt4 (
        .clk              (clk),
        .rst_n            (rst_n),
        .itcm_addr        (itcm_addr),
        .itcm_rdata0      (itcm_rdata0),
        .itcm_rdata1      (itcm_rdata1),
        .dtcm_raddr       (dtcm_raddr),
        .dtcm_req         (dtcm_req),
        .dtcm_we          (dtcm_we),
        .dtcm_be          (dtcm_be),
        .dtcm_addr        (dtcm_addr),
        .dtcm_wdata       (dtcm_wdata),
        .dtcm_rdata       (dtcm_rdata),
        .ext_fiq          (ext_fiq),
        .ext_irq          (ext_irq),
        .dbg_pc           (dbg_pc),
        .dbg_cpsr         (dbg_cpsr),
        .dbg_r0           (dbg_r0),
        .dbg_r1           (dbg_r1),
        .dbg_r2           (dbg_r2),
        .dbg_r3           (dbg_r3),
        .dbg_dfsr         (dbg_dfsr),
        .dbg_dfar         (dbg_dfar),
        .perf_cycles      (perf_cycles),
        .perf_instret     (perf_instret),
        .perf_dual_issues (perf_dual_issues),
        .perf_mpu_aborts  (perf_mpu_aborts)
    );

endmodule
