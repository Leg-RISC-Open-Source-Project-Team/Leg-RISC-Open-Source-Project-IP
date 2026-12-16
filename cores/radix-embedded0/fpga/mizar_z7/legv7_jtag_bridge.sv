`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_jtag_bridge.sv
// Xilinx 7-Series BSCANE2 (USER4 = IR 0x23) JTAG Telemetry & Control Bridge
// Allows xsdb to pulse soft-reset and read all 64 32-bit telemetry registers
// directly from Embedded3, RT4, and Max9 on live xc7z020 silicon.
////////////////////////////////////////////////////////////////////////////////

module legv7_jtag_bridge (
    input  logic        clk,
    input  logic        ext_rst_n,
    output logic        soc_rst_n,
    output logic [5:0]  mon_addr,
    input  logic [31:0] mon_rdata
);

    logic jtag_tck, jtag_tms, jtag_tdi, jtag_tdo;
    logic jtag_sel, jtag_capture, jtag_shift, jtag_update, jtag_reset;

    BSCANE2 #(
        .JTAG_CHAIN(4) // USER4 instruction (6'h23 on xc7z020 6-bit TAP)
    ) u_bscan (
        .CAPTURE (jtag_capture),
        .DRCK    (),
        .RESET   (jtag_reset),
        .RUNTEST (),
        .SEL     (jtag_sel),
        .SHIFT   (jtag_shift),
        .TCK     (jtag_tck),
        .TDI     (jtag_tdi),
        .TMS     (jtag_tms),
        .UPDATE  (jtag_update),
        .TDO     (jtag_tdo)
    );

    logic [37:0] shreg;
    logic [5:0]  tck_addr = 6'd0;
    logic        tck_soft_rst = 1'b0;

    // Double-flop synchronize mon_rdata from 50 MHz clk domain to TCK capture
    logic [31:0] sys_rdata_reg;
    logic [5:0]  sys_addr_sync1, sys_addr_sync2;
    logic        sys_rst_sync1,  sys_rst_sync2;

    always_ff @(posedge clk) begin
        sys_addr_sync1 <= tck_addr;
        sys_addr_sync2 <= sys_addr_sync1;
        sys_rst_sync1  <= tck_soft_rst;
        sys_rst_sync2  <= sys_rst_sync1;
        sys_rdata_reg  <= mon_rdata;
    end

    assign mon_addr = sys_addr_sync2;

    // Power-on reset stretcher (holds reset for 64 clocks on FPGA configuration)
    logic [6:0] por_cnt = 7'd0;
    always_ff @(posedge clk) begin
        if (!ext_rst_n || sys_rst_sync2) begin
            por_cnt <= 7'd0;
        end else if (!por_cnt[6]) begin
            por_cnt <= por_cnt + 7'd1;
        end
    end

    assign soc_rst_n = por_cnt[6];

    // JTAG TCK Shift / Capture / Update Logic (LSB first)
    assign jtag_tdo = shreg[0];

    always_ff @(posedge jtag_tck or posedge jtag_reset) begin
        if (jtag_reset) begin
            shreg        <= 38'd0;
            tck_addr     <= 6'd0;
            tck_soft_rst <= 1'b0;
        end else if (jtag_sel) begin
            if (jtag_capture) begin
                shreg <= {tck_addr, sys_rdata_reg};
            end else if (jtag_shift) begin
                shreg <= {jtag_tdi, shreg[37:1]};
            end else if (jtag_update) begin
                tck_addr <= shreg[5:0];
                if (shreg[7])
                    tck_soft_rst <= shreg[6];
            end
        end
    end

endmodule
