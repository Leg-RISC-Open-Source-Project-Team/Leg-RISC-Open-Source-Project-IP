`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — LegFabric-MC & Leg Radix Family
// File:    radix_e3_quad_fpga_top.sv
// Mizar Z7 (xc7z020clg400-2) Physical Silicon Top-Level for 4-Core
// Radix-Embedded3 Symmetric Multi-Core Cluster connected via LegFabric-MC.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_e3_quad_fpga_top (
    input  logic clk,      // 50 MHz PL clock (Pin H16)
    input  logic PL_KEY1,  // Active-low push button reset (Pin R19)
    output logic PL_LED1,  // Active-low 4-Core Cluster PASS ("MCPA" = 0x4D435041)
    output logic PL_LED2,  // Active-low Reset Released / Running
    output logic PL_LED3,  // Active-low Cluster FAIL
    output logic PL_LED4   // Active-low Heartbeat when 4-Core PASS
);

    logic [2:0] clk_div = 3'd0;
    logic core_clk;
    always_ff @(posedge clk) begin
        clk_div <= clk_div + 3'd1;
    end

    BUFG u_core_clk_bufg (
        .I (clk_div[2]), // 6.25 MHz timing-closed core clock (160 ns) for 4x HW SDIV/UDIV
        .O (core_clk)
    );

    logic        soc_rst_n;
    logic [5:0]  mon_addr;
    logic [31:0] mon_rdata;
    logic        cluster_pass, cluster_fail;

    legv7_jtag_bridge u_jtag (
        .clk       (core_clk),
        .ext_rst_n (PL_KEY1),
        .soc_rst_n (soc_rst_n),
        .mon_addr  (mon_addr),
        .mon_rdata (mon_rdata)
    );

    radix_embedded3_mc_cluster #(
        .NUM_CORES    (4),
        .PATENT_EPOCH (2026),
        .ALLOW_HW_DIV (1'b0), // Fits all 4 cores + 4-port LUTRAM comfortably inside xc7z020 (53,200 LUTs)
        .ROM_WORDS    (512),  // 2 KB multi-port LUT ROM (firmware is 1,256 bytes)
        .SRAM_WORDS   (512),  // 2 KB 4-bank coherent quad-port LUTRAM (1,024 LUTs -> ~87% total xc7z020 utilization!)
        .ROM_EVEN_HEX ("mc_fw_512_even.hex"),
        .ROM_ODD_HEX  ("mc_fw_512_odd.hex")
    ) u_quad_cluster (
        .clk          (core_clk),
        .rst_n        (soc_rst_n),
        .mon_addr     (mon_addr),
        .mon_rdata    (mon_rdata),
        .cluster_pass (cluster_pass),
        .cluster_fail (cluster_fail)
    );

    logic [23:0] hb_cnt = 24'd0;
    always_ff @(posedge core_clk) begin
        hb_cnt <= hb_cnt + 24'd1;
    end

    assign PL_LED1 = ~cluster_pass;
    assign PL_LED2 = ~soc_rst_n;
    assign PL_LED3 = ~cluster_fail;
    assign PL_LED4 = ~(cluster_pass & hb_cnt[21]);

endmodule
