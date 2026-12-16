`timescale 1ns / 1ps
module radix_e0_fpga_top (
    input  logic clk,      // 50 MHz PL clock (H16)
    input  logic PL_KEY1,  // Active-low reset (R19)
    output logic PL_LED1,
    output logic PL_LED2,
    output logic PL_LED3,
    output logic PL_LED4
);
    logic [2:0] clk_div = 3'd0;
    logic core_clk;
    always_ff @(posedge clk) clk_div <= clk_div + 3'd1;
    BUFG u_bufg (.I(clk_div[2]), .O(core_clk)); // 6.25 MHz

    logic        soc_rst_n, fw_pass, fw_fail;
    logic [5:0]  mon_addr;
    logic [31:0] mon_rdata;

    legv7_jtag_bridge u_jtag (
        .clk(core_clk), .ext_rst_n(PL_KEY1),
        .soc_rst_n(soc_rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata)
    );

    radix_embedded0_mcu_soc #(
        .PATENT_EPOCH   (2026),
        .STRICT_V6M_ISA (1'b1),
        .ROM_WORDS      (4096),
        .RAM_WORDS      (4096),
        .ROM_EVEN_HEX   ("m0_fw_even.hex"),
        .ROM_ODD_HEX    ("m0_fw_odd.hex")
    ) u_soc (
        .clk           (core_clk),
        .rst_n         (soc_rst_n),
        .mon_addr      (mon_addr),
        .mon_rdata     (mon_rdata),
        .gpio_out      (),
        .gpio_oe       (),
        .uart_tx_valid (),
        .uart_tx_byte  (),
        .fw_pass       (fw_pass),
        .fw_fail       (fw_fail)
    );

    logic [23:0] hb = 24'd0;
    always_ff @(posedge core_clk) hb <= hb + 24'd1;
    assign PL_LED1 = ~fw_pass;
    assign PL_LED2 = ~soc_rst_n;
    assign PL_LED3 = ~fw_fail;
    assign PL_LED4 = ~(fw_pass & hb[21]);
endmodule
