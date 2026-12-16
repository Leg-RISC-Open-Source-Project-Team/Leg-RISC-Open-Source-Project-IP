`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Release: Leg2026-7
// Module:  radix_max9_core
// Clean-Room Legv7Max 2-Wide Out-of-Order Application Core ("Leg Radix-Max9")
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max9_core #(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000
)(
    input  logic        clk,
    input  logic        rst_n,
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
    input  logic [31:0] dbus_rdata,
    input  logic        ext_irq,
    input  logic        ext_fiq,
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
    output logic [31:0] perf_tlb_walks
);

    max9_core #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .RESET_PC     (RESET_PC)
    ) u_radix_max9 (
        .clk               (clk),
        .rst_n             (rst_n),
        .ibus_paddr        (ibus_paddr),
        .ibus_rdata0       (ibus_rdata0),
        .ibus_rdata1       (ibus_rdata1),
        .dbus_rpaddr       (dbus_rpaddr),
        .dbus_req          (dbus_req),
        .dbus_we           (dbus_we),
        .dbus_be           (dbus_be),
        .dbus_paddr        (dbus_paddr),
        .dbus_wdata        (dbus_wdata),
        .dbus_rdata        (dbus_rdata),
        .ext_irq           (ext_irq),
        .ext_fiq           (ext_fiq),
        .dbg_pc            (dbg_pc),
        .dbg_cpsr          (dbg_cpsr),
        .dbg_r0            (dbg_r0),
        .dbg_r1            (dbg_r1),
        .dbg_r2            (dbg_r2),
        .dbg_r3            (dbg_r3),
        .dbg_s0            (dbg_s0),
        .dbg_s1            (dbg_s1),
        .dbg_s2            (dbg_s2),
        .dbg_dfsr          (dbg_dfsr),
        .dbg_dfar          (dbg_dfar),
        .perf_cycles       (perf_cycles),
        .perf_instret      (perf_instret),
        .perf_dual_retires (perf_dual_retires),
        .perf_ooo_execs    (perf_ooo_execs),
        .perf_bp_hits      (perf_bp_hits),
        .perf_tlb_walks     (perf_tlb_walks)
    );

endmodule
