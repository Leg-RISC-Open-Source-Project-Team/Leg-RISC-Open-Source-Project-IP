`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
// One ordered write per cycle for a single snoop channel. Sources hold
// valid and payload until grant. Reads use independent combinational ports.
module leg_write_arbiter #(parameter int N=4) (
    input logic clk, rst_n,
    input logic [N-1:0] valid,
    output logic [N-1:0] grant,
    output logic [31:0] stall_cycles
);
    localparam int W = N > 1 ? $clog2(N) : 1;
    logic [W-1:0] ptr, next_ptr;
    always_comb begin
        grant = '0;
        next_ptr = ptr;
        for (int i=0; i<N; i++) begin
            int idx;
            idx = (int'(ptr) + i) % N;
            if (!(|grant) && valid[idx]) begin
                grant[idx] = 1'b1;
                next_ptr = W'((idx+1) % N);
            end
        end
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ptr <= '0;
            stall_cycles <= 0;
        end else begin
            ptr <= next_ptr;
            if (|(valid & ~grant)) stall_cycles <= stall_cycles + 1;
        end
    end
endmodule
