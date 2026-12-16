`timescale 1ns / 1ps
module radix_e0plus_dual_fpga_top (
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
    BUFG u_bufg (.I(clk_div[2]), .O(core_clk)); // 6.25 MHz

    logic        soc_rst_n, soc_pass, soc_fail;
    logic [5:0]  mon_addr;
    logic [31:0] mon_rdata, fast_gpio_out;

    legv7_jtag_bridge u_jtag (
        .clk(core_clk), .ext_rst_n(PL_KEY1),
        .soc_rst_n(soc_rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata)
    );

    radix_embedded0plus_dual_mcu_soc #(
        .NUM_CORES      (2),
        .PATENT_EPOCH   (2026),
        .ENABLE_MPU     (1'b1),
        .STRICT_V6M_ISA (1'b0),
        .ROM_WORDS      (4096),
        .SRAM_WORDS     (8192),
        .ROM_EVEN_HEX   ("m0p_fw_even.hex"),
        .ROM_ODD_HEX    ("m0p_fw_odd.hex")
    ) u_dual_m0p (
        .clk           (core_clk),
        .rst_n         (soc_rst_n),
        .mon_addr      (mon_addr),
        .mon_rdata     (mon_rdata),
        .fast_gpio_out (fast_gpio_out),
        .fast_gpio_oe  (),
        .soc_pass      (soc_pass),
        .soc_fail      (soc_fail)
    );

    logic [23:0] hb = 24'd0;
    always_ff @(posedge core_clk) hb <= hb + 24'd1;
    assign PL_LED1 = ~(fast_gpio_out == 32'h3D00_5AA5);
    assign PL_LED2 = ~soc_rst_n;
    assign PL_LED3 = ~soc_fail;
    assign PL_LED4 = ~((fast_gpio_out == 32'h3D00_5AA5) & hb[21]);
endmodule
