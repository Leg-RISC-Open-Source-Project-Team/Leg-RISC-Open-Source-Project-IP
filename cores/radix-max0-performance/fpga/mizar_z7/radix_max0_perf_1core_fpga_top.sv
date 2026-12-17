`timescale 1ns / 1ps
module radix_max0_perf_1core_fpga_top (
    input  logic clk,
    input  logic PL_KEY1,
    output logic PL_LED1,
    output logic PL_LED2,
    output logic PL_LED3,
    output logic PL_LED4
);
    logic [2:0] clk_div = 3'd0;
    logic core_clk;
    always_ff @(posedge clk) clk_div <= clk_div + 3'd1;
    BUFG u_bufg (.I(clk_div[2]), .O(core_clk));

    logic        soc_rst_n, c_pass, c_fail;
    logic [5:0]  mon_addr;
    logic [31:0] mon_rdata;

    legv7_jtag_bridge u_jtag (
        .clk(core_clk), .ext_rst_n(PL_KEY1),
        .soc_rst_n(soc_rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata)
    );

    radix_max0_perf_cluster #(
        .NUM_CORES    (1),
        .PATENT_EPOCH (2026),
        .ENABLE_VFP   (1'b1),
        .ALLOW_HW_DIV (1'b1),
        .ROM_WORDS    (1024),
        .SRAM_WORDS   (8192),
        .ROM_HEX      ("max0_perf_1c.hex")
    ) u_max0_perf_1core (
        .clk(core_clk), .rst_n(soc_rst_n),
        .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .cluster_pass(c_pass), .cluster_fail(c_fail)
    );

    logic [23:0] hb = 24'd0;
    always_ff @(posedge core_clk) hb <= hb + 24'd1;
    assign PL_LED1 = ~c_pass;
    assign PL_LED2 = ~soc_rst_n;
    assign PL_LED3 = ~c_fail;
    assign PL_LED4 = ~(c_pass & hb[21]);
endmodule
