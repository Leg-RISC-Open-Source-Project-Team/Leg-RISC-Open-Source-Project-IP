`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// embedded3_freertos_fpga_top.sv
// Standalone Mizar Z7 (xc7z020-2) Top-Level for Embedded3 running Unmodified
// FreeRTOS V11.1.0 (GCC/ARM_CM3/port.c) Three-Task Preemptive Acceptance Suite
////////////////////////////////////////////////////////////////////////////////

module embedded3_freertos_fpga_top (
    input  logic clk,      // 50 MHz PL clock (Pin H16)
    input  logic PL_KEY1,  // Active-low push button reset (Pin R19)
    output logic PL_LED1,  // Active-low FreeRTOS PASS ("PASS" = 0x50415353)
    output logic PL_LED2,  // Active-low FreeRTOS RUNNING ("RUN!")
    output logic PL_LED3,  // Active-low FreeRTOS FAIL
    output logic PL_LED4   // Active-low Heartbeat when PASS
);

    logic [2:0] clk_div = 3'd0;
    logic core_clk;
    always_ff @(posedge clk) begin
        clk_div <= clk_div + 3'd1;
    end

    BUFG u_core_clk_bufg (
        .I (clk_div[2]), // 6.25 MHz timing-closed core clock (160 ns)
        .O (core_clk)
    );

    logic        soc_rst_n;
    logic [5:0]  mon_addr;
    logic [31:0] mon_rdata;
    logic        fw_pass, fw_fail, fw_running;

    legv7_jtag_bridge u_jtag (
        .clk       (core_clk),
        .ext_rst_n (PL_KEY1),
        .soc_rst_n (soc_rst_n),
        .mon_addr  (mon_addr),
        .mon_rdata (mon_rdata)
    );

    embedded3_mcu_soc #(
        .PATENT_EPOCH (2026),
        .ROM_WORDS    (4096),
        .RAM_WORDS    (4096),
        .ROM_EVEN_HEX ("fw_even.hex"),
        .ROM_ODD_HEX  ("fw_odd.hex")
    ) u_soc (
        .clk        (core_clk),
        .rst_n      (soc_rst_n),
        .mon_addr   (mon_addr),
        .mon_rdata  (mon_rdata),
        .fw_pass    (fw_pass),
        .fw_fail    (fw_fail),
        .fw_running (fw_running)
    );

    logic [23:0] hb_cnt = 24'd0;
    always_ff @(posedge core_clk) begin
        hb_cnt <= hb_cnt + 24'd1;
    end

    assign PL_LED1 = ~fw_pass;
    assign PL_LED2 = ~fw_running;
    assign PL_LED3 = ~fw_fail;
    assign PL_LED4 = ~(fw_pass & hb_cnt[21]);

endmodule
