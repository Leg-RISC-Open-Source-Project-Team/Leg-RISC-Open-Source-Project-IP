// SPDX-License-Identifier: Apache-2.0
// Depth 2**AW. Both resets assert together, release synchronously in each domain.
// A pop accepted at the read edge produces registered rdata with rvalid.
module leg_async_fifo #(parameter int AW=3, DW=32) (
    input logic wclk, wrst_n, push,
    input logic [DW-1:0] wdata,
    output logic full,
    input logic rclk, rrst_n, pop,
    output logic [DW-1:0] rdata,
    output logic empty, rvalid
);
    logic [AW:0] wb, rb, wg, rg, wg_r, rg_w, wn, rn;
    logic take_w, take_r;
    localparam logic [AW:0] WRAP = (AW+1)'(3) << (AW-1);
    assign full = wg == (rg_w ^ WRAP);
    assign empty = rg == wg_r;
    assign take_w = push && !full && wrst_n;
    assign take_r = pop && !empty && rrst_n;
    assign wn = wb + (AW+1)'(take_w);
    assign rn = rb + (AW+1)'(take_r);

    always_ff @(posedge wclk or negedge wrst_n)
        if(!wrst_n) begin wb <= '0; wg <= '0; end
        else begin wb <= wn; wg <= (wn>>1)^wn; end
    always_ff @(posedge rclk or negedge rrst_n)
        if(!rrst_n) begin rb <= '0; rg <= '0; rvalid <= 0; end
        else begin rb <= rn; rg <= (rn>>1)^rn; rvalid <= take_r; end

    leg_cdc_sync #(.W(AW+1)) to_read (.clk(rclk),.rst_n(rrst_n),.async_in(wg),.sync_out(wg_r));
    leg_cdc_sync #(.W(AW+1)) to_write (.clk(wclk),.rst_n(wrst_n),.async_in(rg),.sync_out(rg_w));
    leg_sram_1r1w #(.AW(AW),.DW(DW)) data (
        .wclk,.we(take_w),.waddr(wb[AW-1:0]),.be('1),.wdata,
        .rclk,.re(take_r),.raddr(rb[AW-1:0]),.rdata
    );
endmodule
