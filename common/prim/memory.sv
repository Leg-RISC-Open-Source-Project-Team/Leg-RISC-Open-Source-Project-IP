// SPDX-License-Identifier: Apache-2.0
// Read on en && !we. No reset, no write-through, byte lanes numbered from LSB.
module leg_sram_1rw #(parameter int AW=10, DW=32) (
    input logic clk, en, we,
    input logic [AW-1:0] addr,
    input logic [DW/8-1:0] be,
    input logic [DW-1:0] wdata,
    output logic [DW-1:0] rdata
);
    logic [DW-1:0] mem [0:(1<<AW)-1];
    always_ff @(posedge clk) if (en) begin
        if (!we) rdata <= mem[addr];
        else for (int i=0;i<DW/8;i++)
            if (be[i]) mem[addr][8*i+:8] <= wdata[8*i+:8];
    end
endmodule

// Independent clocks. Caller must exclude same-address read/write collisions.
module leg_sram_1r1w #(parameter int AW=10, DW=32) (
    input logic wclk, we, rclk, re,
    input logic [AW-1:0] waddr, raddr,
    input logic [DW/8-1:0] be,
    input logic [DW-1:0] wdata,
    output logic [DW-1:0] rdata
);
    logic [DW-1:0] mem [0:(1<<AW)-1];
    always_ff @(posedge wclk) if (we)
        for (int i=0;i<DW/8;i++)
            if (be[i]) mem[waddr][8*i+:8] <= wdata[8*i+:8];
    always_ff @(posedge rclk) if (re) rdata <= mem[raddr];
endmodule

// For one control bit or an already Gray-encoded pointer only.
module leg_cdc_sync #(parameter int W=1) (
    input logic clk, rst_n,
    input logic [W-1:0] async_in,
    output logic [W-1:0] sync_out
);
    (* ASYNC_REG="TRUE", preserve *) logic [W-1:0] meta, settled;
    always_ff @(posedge clk or negedge rst_n)
        if(!rst_n) begin meta <= '0; settled <= '0; end
        else begin meta <= async_in; settled <= meta; end
    assign sync_out = settled;
endmodule
