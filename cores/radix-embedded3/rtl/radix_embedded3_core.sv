`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Module:  radix_embedded3_core
// Clean-Room Legv7Embedded 32-bit Microcontroller Core ("Leg Radix-Embedded3")
// Supports single-core zero-wait buses & LegFabric-MC multi-core clusters.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded3_core #(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] INIT_VTOR    = 32'h0000_0000,
    parameter bit          ALLOW_HW_DIV = 1'b1
)(
    input  logic        clk,
    input  logic        rst_n,
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata_lo,
    input  logic [31:0] imem_rdata_hi,
    output logic [31:0] dmem_raddr,
    output logic        dmem_ren,
    output logic        dmem_req,
    output logic        dmem_we,
    output logic [3:0]  dmem_be,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    input  logic [31:0] dmem_rdata,
    input  logic        dmem_ready     = 1'b1,
    output logic [1:0]  excl_op,
    output logic [31:2] excl_paddr,
    input  logic        excl_strex_ok  = 1'b1,
    input  logic [7:0]  ext_irq,
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_xpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_msp,
    output logic [31:0] dbg_psp,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_irqs
);

    embedded3_core #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .INIT_VTOR    (INIT_VTOR),
        .ALLOW_HW_DIV (ALLOW_HW_DIV)
    ) u_radix_embedded3 (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (imem_addr),
        .imem_rdata_lo (imem_rdata_lo),
        .imem_rdata_hi (imem_rdata_hi),
        .dmem_raddr    (dmem_raddr),
        .dmem_ren      (dmem_ren),
        .dmem_req      (dmem_req),
        .dmem_we       (dmem_we),
        .dmem_be       (dmem_be),
        .dmem_addr     (dmem_addr),
        .dmem_wdata    (dmem_wdata),
        .dmem_rdata    (dmem_rdata),
        .dmem_ready    (dmem_ready),
        .excl_op       (excl_op),
        .excl_paddr    (excl_paddr),
        .excl_strex_ok (excl_strex_ok),
        .ext_irq       (ext_irq),
        .dbg_pc        (dbg_pc),
        .dbg_xpsr      (dbg_xpsr),
        .dbg_r0        (dbg_r0),
        .dbg_r1        (dbg_r1),
        .dbg_r2        (dbg_r2),
        .dbg_r3        (dbg_r3),
        .dbg_msp       (dbg_msp),
        .dbg_psp       (dbg_psp),
        .perf_cycles   (perf_cycles),
        .perf_instret  (perf_instret),
        .perf_irqs     (perf_irqs)
    );

endmodule
