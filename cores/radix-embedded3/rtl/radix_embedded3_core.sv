`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Release: Leg2026-4
// Module:  radix_embedded3_core
// Clean-Room Legv7Embedded 32-bit Microcontroller Core ("Leg Radix-Embedded3")
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded3_core #(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] INIT_VTOR    = 32'h0000_0000
)(
    input  logic        clk,
    input  logic        rst_n,
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata_lo,
    input  logic [31:0] imem_rdata_hi,
    output logic [31:0] dmem_raddr,
    output logic        dmem_req,
    output logic        dmem_we,
    output logic [3:0]  dmem_be,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    input  logic [31:0] dmem_rdata,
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
        .INIT_VTOR    (INIT_VTOR)
    ) u_radix_embedded3 (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (imem_addr),
        .imem_rdata_lo (imem_rdata_lo),
        .imem_rdata_hi (imem_rdata_hi),
        .dmem_raddr    (dmem_raddr),
        .dmem_req      (dmem_req),
        .dmem_we       (dmem_we),
        .dmem_be       (dmem_be),
        .dmem_addr     (dmem_addr),
        .dmem_wdata    (dmem_wdata),
        .dmem_rdata    (dmem_rdata),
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
