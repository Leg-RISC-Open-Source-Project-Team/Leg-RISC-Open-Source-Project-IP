`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max9 (Legv7Max)
// Module:  leg_fast_div
// Clean-Room High-Performance 32-bit Hardware Divider (SDIV / UDIV)
//
// RISC-V-inspired (CVA6 serdiv + Rocket/BOOM/XiangShan Radix-4) microarchitecture:
// - 1-cycle fast paths: div-by-0 (ARMv7 -> 0), |a| < |b| (-> 0), and all
//   power-of-2 divisors (including +/-1, INT_MIN/-1 -> INT_MIN, 2^k).
// - CLZ leading-zero skip aligns dividend to effective quotient width
//   (eff_bits = clz(b) - clz(a) + 1), rounded up to an even step count.
// - Radix-4 restoring engine (2 bits/cycle) with precomputed {1d, 2d, 3d}
//   and 3 parallel 34-bit comparators, plus trailing-zero early-out when
//   remaining dividend bits and partial remainder are both zero.
// - Latency: 1 cycle (fast paths), 2..17 cycles (iterative; worst-case 17
//   cycles vs 32 cycles in radix-2), fully flushable on pipeline redirect.
////////////////////////////////////////////////////////////////////////////////

module leg_fast_div (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        start,
    input  logic        is_signed,
    input  logic [31:0] dividend,
    input  logic [31:0] divisor,
    output logic        busy,
    output logic        done,
    output logic [31:0] quot_out,
    output logic [31:0] rem_out
);

    // 5-level binary-tree CLZ (valid for x != 0)
    function automatic logic [4:0] clz32(input logic [31:0] x);
        logic [4:0]  n;
        logic [15:0] v16;
        logic [7:0]  v8;
        logic [3:0]  v4;
        logic [1:0]  v2;
        n[4] = (x[31:16] == 16'd0);
        v16  = n[4] ? x[15:0] : x[31:16];
        n[3] = (v16[15:8] == 8'd0);
        v8   = n[3] ? v16[7:0] : v16[15:8];
        n[2] = (v8[7:4] == 4'd0);
        v4   = n[2] ? v8[3:0] : v8[7:4];
        n[1] = (v4[3:2] == 2'd0);
        v2   = n[1] ? v4[1:0] : v4[3:2];
        n[0] = ~v2[1];
        return n;
    endfunction

    // Launch-stage operand normalization & fast-path decode
    logic        a_neg, b_neg, neg_q_w, neg_r_w;
    logic [31:0] a_mag, b_mag;
    logic [4:0]  clz_a, clz_b, pow2_sh;
    logic        b_is_zero, b_is_pow2, a_lt_b;
    logic [31:0] pow2_q, pow2_r;
    logic [5:0]  eff_bits, even_bits;
    logic [4:0]  init_steps_w;
    logic [31:0] init_rem, init_shift;
    logic [33:0] init_d1, init_d2, init_d3;

    always_comb begin
        a_neg        = is_signed && dividend[31];
        b_neg        = is_signed && divisor[31];
        neg_q_w      = is_signed && (dividend[31] ^ divisor[31]);
        neg_r_w      = a_neg;
        a_mag        = a_neg ? (~dividend + 32'd1) : dividend;
        b_mag        = b_neg ? (~divisor  + 32'd1) : divisor;

        b_is_zero    = (divisor == 32'd0);
        b_is_pow2    = !b_is_zero && ((b_mag & (b_mag - 32'd1)) == 32'd0);
        a_lt_b       = !b_is_zero && (a_mag < b_mag);

        clz_a        = clz32(a_mag);
        clz_b        = clz32(b_mag);
        pow2_sh      = 5'd31 - clz_b;
        pow2_q       = a_mag >> pow2_sh;
        pow2_r       = a_mag & (b_mag - 32'd1);

        eff_bits     = {1'b0, clz_b} - {1'b0, clz_a} + 6'd1;
        even_bits    = eff_bits[0] ? (eff_bits + 6'd1) : eff_bits;
        init_steps_w = even_bits[5:1] - 5'd1;

        init_rem     = (even_bits == 6'd32) ? 32'd0 : (a_mag >> even_bits[4:0]);
        init_shift   = (even_bits == 6'd32) ? a_mag : (a_mag << (5'd0 - even_bits[4:0]));

        init_d1      = {2'b00, b_mag};
        init_d2      = {1'b0, b_mag, 1'b0};
        init_d3      = init_d1 + init_d2;
    end

    // Iterative Radix-4 state
    logic [31:0] rem_r, quot_r, shift_r;
    logic [33:0] d1_r, d2_r, d3_r;
    logic [3:0]  steps_r;
    logic        neg_q_r, neg_r_r;

    // Radix-4 parallel 3-way compare & early-out
    logic [33:0] r2;
    logic [34:0] sub1, sub2, sub3;
    logic [1:0]  q_dig;
    logic [31:0] next_rem, next_quot, next_shift, final_q_u;
    logic        early_done;

    always_comb begin
        r2   = {rem_r, shift_r[31:30]};
        sub1 = {1'b0, r2} - {1'b0, d1_r};
        sub2 = {1'b0, r2} - {1'b0, d2_r};
        sub3 = {1'b0, r2} - {1'b0, d3_r};

        if (!sub3[34]) begin
            q_dig    = 2'd3;
            next_rem = sub3[31:0];
        end else if (!sub2[34]) begin
            q_dig    = 2'd2;
            next_rem = sub2[31:0];
        end else if (!sub1[34]) begin
            q_dig    = 2'd1;
            next_rem = sub1[31:0];
        end else begin
            q_dig    = 2'd0;
            next_rem = r2[31:0];
        end

        next_quot  = {quot_r[29:0], q_dig};
        next_shift = {shift_r[29:0], 2'b00};
        early_done = (steps_r == 4'd0) || ((next_rem == 32'd0) && (next_shift == 32'd0));
        final_q_u  = next_quot << {steps_r, 1'b0};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy     <= 1'b0;
            done     <= 1'b0;
            quot_out <= 32'd0;
            rem_out  <= 32'd0;
            rem_r    <= 32'd0;
            quot_r   <= 32'd0;
            shift_r  <= 32'd0;
            d1_r     <= 34'd0;
            d2_r     <= 34'd0;
            d3_r     <= 34'd0;
            steps_r  <= 4'd0;
            neg_q_r  <= 1'b0;
            neg_r_r  <= 1'b0;
        end else begin
            done <= 1'b0;

            if (flush) begin
                busy <= 1'b0;
            end else if (start && !busy) begin
                if (b_is_zero) begin
                    quot_out <= 32'd0;
                    rem_out  <= dividend;
                    done     <= 1'b1;
                end else if (a_lt_b) begin
                    quot_out <= 32'd0;
                    rem_out  <= dividend;
                    done     <= 1'b1;
                end else if (b_is_pow2) begin
                    quot_out <= neg_q_w ? (~pow2_q + 32'd1) : pow2_q;
                    rem_out  <= neg_r_w ? (~pow2_r + 32'd1) : pow2_r;
                    done     <= 1'b1;
                end else begin
                    busy    <= 1'b1;
                    rem_r   <= init_rem;
                    quot_r  <= 32'd0;
                    shift_r <= init_shift;
                    d1_r    <= init_d1;
                    d2_r    <= init_d2;
                    d3_r    <= init_d3;
                    steps_r <= init_steps_w[3:0];
                    neg_q_r <= neg_q_w;
                    neg_r_r <= neg_r_w;
                end
            end else if (busy) begin
                if (early_done) begin
                    busy     <= 1'b0;
                    done     <= 1'b1;
                    quot_out <= neg_q_r ? (~final_q_u + 32'd1) : final_q_u;
                    rem_out  <= neg_r_r ? (~next_rem  + 32'd1) : next_rem;
                end else begin
                    rem_r   <= next_rem;
                    quot_r  <= next_quot;
                    shift_r <= next_shift;
                    steps_r <= steps_r - 4'd1;
                end
            end
        end
    end

endmodule
