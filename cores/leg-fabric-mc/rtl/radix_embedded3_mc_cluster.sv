`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — LegFabric-MC & Leg Radix Family
// Module:  radix_embedded3_mc_cluster
// Parameterizable 2-to-4-Core Radix-Embedded3 Symmetric Multi-Core Cluster SoC
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded3_mc_cluster #(
    parameter int    NUM_CORES    = 4,
    parameter int    PATENT_EPOCH = 2026,
    parameter bit    ALLOW_HW_DIV = 1'b1,
    parameter int    ROM_WORDS    = 4096,
    parameter int    SRAM_WORDS   = 8192,
    parameter string ROM_EVEN_HEX = "sw/mc_fw_even.hex",
    parameter string ROM_ODD_HEX  = "sw/mc_fw_odd.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    output logic        cluster_pass,
    output logic        cluster_fail
);

    logic [NUM_CORES-1:0]       core_rst_n;
    logic [NUM_CORES-1:0][31:0] core_imem_addr, core_imem_rdata_lo, core_imem_rdata_hi;
    logic [NUM_CORES-1:0][31:0] core_dmem_raddr, core_dmem_addr, core_dmem_wdata, core_dmem_rdata;
    logic [NUM_CORES-1:0]       core_dmem_ren, core_dmem_req, core_dmem_we, core_dmem_ready;
    logic [NUM_CORES-1:0][3:0]  core_dmem_be;
    logic [NUM_CORES-1:0][1:0]  core_excl_op;
    logic [NUM_CORES-1:0][31:2] core_excl_paddr;
    logic [NUM_CORES-1:0]       core_excl_strex_ok;
    logic [NUM_CORES-1:0]       core_ipi_irq;

    logic [31:0] dbg_pc      [0:3];
    logic [31:0] perf_cycles [0:3];
    logic [31:0] perf_inst   [0:3];
    logic [31:0] perf_irqs   [0:3];

    for (genvar g = NUM_CORES; g < 4; g++) begin : gen_unused_tieoff
        assign dbg_pc[g]      = 32'd0;
        assign perf_cycles[g] = 32'd0;
        assign perf_inst[g]   = 32'd0;
        assign perf_irqs[g]   = 32'd0;
    end

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_e3_cores
        radix_embedded3_core #(
            .PATENT_EPOCH (PATENT_EPOCH),
            .INIT_VTOR    (32'h0000_0000),
            .ALLOW_HW_DIV (ALLOW_HW_DIV)
        ) u_core (
            .clk           (clk),
            .rst_n         (core_rst_n[c]),
            .imem_addr     (core_imem_addr[c]),
            .imem_rdata_lo (core_imem_rdata_lo[c]),
            .imem_rdata_hi (core_imem_rdata_hi[c]),
            .dmem_raddr    (core_dmem_raddr[c]),
            .dmem_ren      (core_dmem_ren[c]),
            .dmem_req      (core_dmem_req[c]),
            .dmem_we       (core_dmem_we[c]),
            .dmem_be       (core_dmem_be[c]),
            .dmem_addr     (core_dmem_addr[c]),
            .dmem_wdata    (core_dmem_wdata[c]),
            .dmem_rdata    (core_dmem_rdata[c]),
            .dmem_ready    (core_dmem_ready[c]),
            .excl_op       (core_excl_op[c]),
            .excl_paddr    (core_excl_paddr[c]),
            .excl_strex_ok (core_excl_strex_ok[c]),
            .ext_irq       ({7'd0, core_ipi_irq[c]}), // IRQ0 (#16) = LegFabric-MC IPI Doorbell
            .dbg_pc        (dbg_pc[c]),
            .dbg_xpsr      (),
            .dbg_r0        (),
            .dbg_r1        (),
            .dbg_r2        (),
            .dbg_r3        (),
            .dbg_msp       (),
            .dbg_psp       (),
            .perf_cycles   (perf_cycles[c]),
            .perf_instret  (perf_inst[c]),
            .perf_irqs     (perf_irqs[c])
        );
    end

    logic [31:0] sys_mbox_rdata;
    logic [31:0] perf_arb_stalls, perf_excl_commits, perf_excl_collisions, perf_ipi_triggers;

    leg_fabric_mc #(
        .NUM_CORES    (NUM_CORES),
        .ROM_WORDS    (ROM_WORDS),
        .SRAM_WORDS   (SRAM_WORDS),
        .ROM_EVEN_HEX (ROM_EVEN_HEX),
        .ROM_ODD_HEX  (ROM_ODD_HEX)
    ) u_fabric (
        .clk                  (clk),
        .rst_n                (rst_n),
        .core_rst_n           (core_rst_n),
        .core_imem_addr       (core_imem_addr),
        .core_imem_rdata_lo   (core_imem_rdata_lo),
        .core_imem_rdata_hi   (core_imem_rdata_hi),
        .core_dmem_raddr      (core_dmem_raddr),
        .core_dmem_ren        (core_dmem_ren),
        .core_dmem_req        (core_dmem_req),
        .core_dmem_we         (core_dmem_we),
        .core_dmem_be         (core_dmem_be),
        .core_dmem_addr       (core_dmem_addr),
        .core_dmem_wdata      (core_dmem_wdata),
        .core_dmem_rdata      (core_dmem_rdata),
        .core_dmem_ready      (core_dmem_ready),
        .core_excl_op         (core_excl_op),
        .core_excl_paddr      (core_excl_paddr),
        .core_excl_strex_ok   (core_excl_strex_ok),
        .core_ipi_irq         (core_ipi_irq),
        .sys_mbox_ridx        (mon_addr[4:0]),
        .sys_mbox_rdata       (sys_mbox_rdata),
        .cluster_pass         (cluster_pass),
        .cluster_fail         (cluster_fail),
        .perf_arb_stalls      (perf_arb_stalls),
        .perf_excl_commits    (perf_excl_commits),
        .perf_excl_collisions (perf_excl_collisions),
        .perf_ipi_triggers    (perf_ipi_triggers)
    );

    logic [31:0] total_instret;
    assign total_instret = perf_inst[0] + perf_inst[1] + perf_inst[2] + perf_inst[3];

    always_comb begin
        if (mon_addr[5]) begin
            mon_rdata = sys_mbox_rdata; // 0x20..0x3F -> sys_mbox[0..31]
        end else begin
            case (mon_addr[4:0])
                5'h00: mon_rdata = 32'h4C46_4D43; // "LFMC" (LegFabric Multi-Core)
                5'h01: mon_rdata = {16'(PATENT_EPOCH), 8'(NUM_CORES), 6'd0, cluster_fail, cluster_pass};
                5'h02: mon_rdata = perf_cycles[0];
                5'h03: mon_rdata = total_instret;
                5'h04: mon_rdata = perf_inst[0];
                5'h05: mon_rdata = perf_inst[1];
                5'h06: mon_rdata = perf_inst[2];
                5'h07: mon_rdata = perf_inst[3];
                5'h08: mon_rdata = dbg_pc[0];
                5'h09: mon_rdata = dbg_pc[1];
                5'h0A: mon_rdata = dbg_pc[2];
                5'h0B: mon_rdata = dbg_pc[3];
                5'h0C: mon_rdata = perf_arb_stalls;
                5'h0D: mon_rdata = perf_excl_commits;
                5'h0E: mon_rdata = perf_excl_collisions;
                5'h0F: mon_rdata = perf_ipi_triggers;
                default: mon_rdata = 32'd0;
            endcase
        end
    end

endmodule
