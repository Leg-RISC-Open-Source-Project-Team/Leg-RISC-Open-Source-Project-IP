`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Module:  leg_cache_hier
// Clean-Room Parameterizable L1I + L1D + Unified L2 + Unified L3 Cache Hierarchy:
//   - User-configurable capacities via parameters:
//       L1I_KB (e.g. 16 / 32), L1D_KB (e.g. 16 / 32),
//       L2_KB  (e.g. 0 / 128 / 256), L3_KB (e.g. 0 / 256 / 1024).
//     Set L3_KB = 0 when attaching cores to external shared LegSLC interconnect.
//   - 4-way set-associative across every enabled level (8-byte dual-word I-fetch
//     granularity in L1I; 4-byte word granularity in L1D / L2 / L3).
//   - Packed per-way valid bitvectors -> 1-cycle reset and 1-cycle invalidation
//     without resetting data/tag SRAM arrays (FPGA & ASIC SRAM-friendly, fast
//     in simulation even at L3_KB = 1024).
//   - Coherent write-through update / sub-word invalidation + SMP snoop invalidation.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_cache_hier #(
    parameter int L1I_KB = 16,
    parameter int L1D_KB = 16,
    parameter int L2_KB  = 128,
    parameter int L3_KB  = 256
)(
    input  logic        clk,
    input  logic        rst_n,

    // Enable controls (from CP15 SCTLR[12] and SCTLR[2])
    input  logic        ic_en,
    input  logic        dc_en,

    // I-side 64-bit lookup & refill (physical word-aligned address)
    input  logic [31:0] ic_paddr,
    output logic        ic_hit,
    output logic [31:0] ic_rdata0,
    output logic [31:0] ic_rdata1,
    input  logic        ic_fill_en,
    input  logic [31:0] ic_fill_w0,
    input  logic [31:0] ic_fill_w1,
    input  logic        ic_inv_all,

    // D-side 32-bit lookup, refill, write-update & invalidation
    input  logic [31:0] dc_paddr,
    output logic        dc_hit,
    output logic [31:0] dc_rdata,
    input  logic        dc_fill_en,
    input  logic [31:0] dc_fill_paddr,
    input  logic [31:0] dc_fill_data,
    input  logic        dc_wr_en,
    input  logic [3:0]  dc_wr_be,
    input  logic [31:0] dc_wr_paddr,
    input  logic [31:0] dc_wr_data,
    input  logic        dc_inv_all,
    input  logic        dc_inv_line,
    input  logic [31:2] dc_inv_word,

    // Hardware telemetry
    output logic [31:0] perf_l1i_hits,
    output logic [31:0] perf_l1d_hits,
    output logic [31:0] perf_l2_hits,
    output logic [31:0] perf_l3_hits
);
    // Geometry: 4-way set-associative; L1I stores 8B (2 words/entry), L1D/L2/L3 store 4B/entry
    localparam int L1I_RAW  = (L1I_KB > 0) ? ((L1I_KB * 1024) / (4 * 8)) : 1;
    localparam int L1I_SETS = (L1I_RAW < 4) ? 4 : L1I_RAW;
    localparam int L1I_SW   = $clog2(L1I_SETS);
    localparam int L1I_TW   = 32 - 2 - L1I_SW; // word-aligned address [31:2] -> tag + set

    localparam int L1D_RAW  = (L1D_KB > 0) ? ((L1D_KB * 1024) / (4 * 4)) : 1;
    localparam int L1D_SETS = (L1D_RAW < 4) ? 4 : L1D_RAW;
    localparam int L1D_SW   = $clog2(L1D_SETS);
    localparam int L1D_TW   = 32 - 2 - L1D_SW;

    localparam bit HAS_L2   = (L2_KB > 0);
    localparam int L2_RAW   = HAS_L2 ? ((L2_KB * 1024) / (4 * 4)) : 4;
    localparam int L2_SETS  = (L2_RAW < 4) ? 4 : L2_RAW;
    localparam int L2_SW    = $clog2(L2_SETS);
    localparam int L2_TW    = 32 - 2 - L2_SW;

    localparam bit HAS_L3   = (L3_KB > 0);
    localparam int L3_RAW   = HAS_L3 ? ((L3_KB * 1024) / (4 * 4)) : 4;
    localparam int L3_SETS  = (L3_RAW < 4) ? 4 : L3_RAW;
    localparam int L3_SW    = $clog2(L3_SETS);
    localparam int L3_TW    = 32 - 2 - L3_SW;

    // -------------------------------------------------------------------------
    // L1I: 4-way set-associative dual-word cache
    // -------------------------------------------------------------------------
    logic [L1I_SETS-1:0] l1i_valid [0:3];
    logic [L1I_TW-1:0]   l1i_tag   [0:3][0:L1I_SETS-1];
    logic [31:0]         l1i_d0    [0:3][0:L1I_SETS-1];
    logic [31:0]         l1i_d1    [0:3][0:L1I_SETS-1];
    logic [1:0]          l1i_repl;

    wire [L1I_SW-1:0] ic_set = ic_paddr[2 +: L1I_SW];
    wire [L1I_TW-1:0] ic_tag = ic_paddr[31 -: L1I_TW];

    logic        l1i_hit;
    logic [1:0]  l1i_way;
    logic [31:0] l1i_w0, l1i_w1;

    always_comb begin
        l1i_hit = 1'b0;
        l1i_way = 2'd0;
        l1i_w0  = 32'd0;
        l1i_w1  = 32'd0;
        if (ic_en && L1I_KB > 0) begin
            for (int w = 0; w < 4; w++) begin
                if (!l1i_hit && l1i_valid[w][ic_set] && l1i_tag[w][ic_set] == ic_tag) begin
                    l1i_hit = 1'b1;
                    l1i_way = 2'(w);
                    l1i_w0  = l1i_d0[w][ic_set];
                    l1i_w1  = l1i_d1[w][ic_set];
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // L1D: 4-way set-associative word cache
    // -------------------------------------------------------------------------
    logic [L1D_SETS-1:0] l1d_valid [0:3];
    logic [L1D_TW-1:0]   l1d_tag   [0:3][0:L1D_SETS-1];
    logic [31:0]         l1d_data  [0:3][0:L1D_SETS-1];
    logic [1:0]          l1d_repl;

    wire [L1D_SW-1:0] dc_set = dc_paddr[2 +: L1D_SW];
    wire [L1D_TW-1:0] dc_tag = dc_paddr[31 -: L1D_TW];

    logic        l1d_hit;
    logic [31:0] l1d_word;

    always_comb begin
        l1d_hit  = 1'b0;
        l1d_word = 32'd0;
        if (dc_en && L1D_KB > 0) begin
            for (int w = 0; w < 4; w++) begin
                if (!l1d_hit && l1d_valid[w][dc_set] && l1d_tag[w][dc_set] == dc_tag) begin
                    l1d_hit  = 1'b1;
                    l1d_word = l1d_data[w][dc_set];
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Unified L2: 4-way set-associative backing both L1I and L1D
    // -------------------------------------------------------------------------
    logic [L2_SETS-1:0] l2_valid [0:3];
    logic [L2_TW-1:0]   l2_tag   [0:3][0:L2_SETS-1];
    logic [31:0]        l2_data  [0:3][0:L2_SETS-1];
    logic [1:0]         l2_repl;

    wire [L2_SW-1:0] l2_d_set  = dc_paddr[2 +: L2_SW];
    wire [L2_TW-1:0] l2_d_tag  = dc_paddr[31 -: L2_TW];
    wire [31:0]      ic_paddr1 = ic_paddr + 32'd4;
    wire [L2_SW-1:0] l2_i0_set = ic_paddr[2 +: L2_SW];
    wire [L2_TW-1:0] l2_i0_tag = ic_paddr[31 -: L2_TW];
    wire [L2_SW-1:0] l2_i1_set = ic_paddr1[2 +: L2_SW];
    wire [L2_TW-1:0] l2_i1_tag = ic_paddr1[31 -: L2_TW];

    logic        l2_d_hit, l2_i0_hit, l2_i1_hit;
    logic [31:0] l2_d_word, l2_i0_word, l2_i1_word;

    always_comb begin
        l2_d_hit   = 1'b0; l2_d_word  = 32'd0;
        l2_i0_hit  = 1'b0; l2_i0_word = 32'd0;
        l2_i1_hit  = 1'b0; l2_i1_word = 32'd0;
        if (HAS_L2) begin
            for (int w = 0; w < 4; w++) begin
                if (dc_en && !l2_d_hit && l2_valid[w][l2_d_set] && l2_tag[w][l2_d_set] == l2_d_tag) begin
                    l2_d_hit  = 1'b1;
                    l2_d_word = l2_data[w][l2_d_set];
                end
                if (ic_en && !l2_i0_hit && l2_valid[w][l2_i0_set] && l2_tag[w][l2_i0_set] == l2_i0_tag) begin
                    l2_i0_hit  = 1'b1;
                    l2_i0_word = l2_data[w][l2_i0_set];
                end
                if (ic_en && !l2_i1_hit && l2_valid[w][l2_i1_set] && l2_tag[w][l2_i1_set] == l2_i1_tag) begin
                    l2_i1_hit  = 1'b1;
                    l2_i1_word = l2_data[w][l2_i1_set];
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Unified L3: 4-way set-associative (set L3_KB=0 when using external LegSLC)
    // -------------------------------------------------------------------------
    logic [L3_SETS-1:0] l3_valid [0:3];
    logic [L3_TW-1:0]   l3_tag   [0:3][0:L3_SETS-1];
    logic [31:0]        l3_data  [0:3][0:L3_SETS-1];
    logic [1:0]         l3_repl;

    wire [L3_SW-1:0] l3_d_set  = dc_paddr[2 +: L3_SW];
    wire [L3_TW-1:0] l3_d_tag  = dc_paddr[31 -: L3_TW];
    wire [L3_SW-1:0] l3_i0_set = ic_paddr[2 +: L3_SW];
    wire [L3_TW-1:0] l3_i0_tag = ic_paddr[31 -: L3_TW];
    wire [L3_SW-1:0] l3_i1_set = ic_paddr1[2 +: L3_SW];
    wire [L3_TW-1:0] l3_i1_tag = ic_paddr1[31 -: L3_TW];

    logic        l3_d_hit, l3_i0_hit, l3_i1_hit;
    logic [31:0] l3_d_word, l3_i0_word, l3_i1_word;

    always_comb begin
        l3_d_hit   = 1'b0; l3_d_word  = 32'd0;
        l3_i0_hit  = 1'b0; l3_i0_word = 32'd0;
        l3_i1_hit  = 1'b0; l3_i1_word = 32'd0;
        if (HAS_L3) begin
            for (int w = 0; w < 4; w++) begin
                if (dc_en && !l3_d_hit && l3_valid[w][l3_d_set] && l3_tag[w][l3_d_set] == l3_d_tag) begin
                    l3_d_hit  = 1'b1;
                    l3_d_word = l3_data[w][l3_d_set];
                end
                if (ic_en && !l3_i0_hit && l3_valid[w][l3_i0_set] && l3_tag[w][l3_i0_set] == l3_i0_tag) begin
                    l3_i0_hit  = 1'b1;
                    l3_i0_word = l3_data[w][l3_i0_set];
                end
                if (ic_en && !l3_i1_hit && l3_valid[w][l3_i1_set] && l3_tag[w][l3_i1_set] == l3_i1_tag) begin
                    l3_i1_hit  = 1'b1;
                    l3_i1_word = l3_data[w][l3_i1_set];
                end
            end
        end
    end

    // Hierarchical hit resolution: L1 -> L2 -> L3
    wire l2_i_both = l2_i0_hit && l2_i1_hit;
    wire l3_i_both = l3_i0_hit && l3_i1_hit;

    assign ic_hit    = l1i_hit || l2_i_both || l3_i_both;
    assign ic_rdata0 = l1i_hit ? l1i_w0 : (l2_i_both ? l2_i0_word : l3_i0_word);
    assign ic_rdata1 = l1i_hit ? l1i_w1 : (l2_i_both ? l2_i1_word : l3_i1_word);

    assign dc_hit    = l1d_hit || l2_d_hit || l3_d_hit;
    assign dc_rdata  = l1d_hit ? l1d_word : (l2_d_hit ? l2_d_word : l3_d_word);

    function automatic logic [31:0] merge_be(input logic [31:0] old_w, input logic [31:0] new_w, input logic [3:0] be);
        logic [31:0] res;
        res = old_w;
        for (int b = 0; b < 4; b++) if (be[b]) res[8*b +: 8] = new_w[8*b +: 8];
        return res;
    endfunction

    // Sequential fills, coherent write updates & invalidations
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            l1i_repl      <= 2'd0;
            l1d_repl      <= 2'd0;
            l2_repl       <= 2'd0;
            l3_repl       <= 2'd0;
            perf_l1i_hits <= 32'd0;
            perf_l1d_hits <= 32'd0;
            perf_l2_hits  <= 32'd0;
            perf_l3_hits  <= 32'd0;
            for (int w = 0; w < 4; w++) begin
                l1i_valid[w] <= '0;
                l1d_valid[w] <= '0;
                /* verilator lint_off WIDTHCONCAT */
                l2_valid[w]  <= '0;
                l3_valid[w]  <= '0;
                /* verilator lint_on WIDTHCONCAT */
            end
        end else begin
            // Telemetry
            if (ic_en && l1i_hit)                   perf_l1i_hits <= perf_l1i_hits + 32'd1;
            else if (ic_en && l2_i_both)            perf_l2_hits  <= perf_l2_hits  + 32'd1;
            else if (ic_en && l3_i_both)            perf_l3_hits  <= perf_l3_hits  + 32'd1;

            if (dc_en && l1d_hit)                   perf_l1d_hits <= perf_l1d_hits + 32'd1;
            else if (dc_en && l2_d_hit)             perf_l2_hits  <= perf_l2_hits  + 32'd1;
            else if (dc_en && l3_d_hit)             perf_l3_hits  <= perf_l3_hits  + 32'd1;

            // I-Cache invalidation or fill
            if (ic_inv_all) begin
                for (int w = 0; w < 4; w++) l1i_valid[w] <= '0;
            end else if (ic_en && ic_fill_en && L1I_KB > 0 && !l1i_hit) begin
                logic [1:0] iw;
                iw = !l1i_valid[0][ic_set] ? 2'd0 :
                     !l1i_valid[1][ic_set] ? 2'd1 :
                     !l1i_valid[2][ic_set] ? 2'd2 :
                     !l1i_valid[3][ic_set] ? 2'd3 : l1i_repl;
                l1i_valid[iw][ic_set] <= 1'b1;
                l1i_tag[iw][ic_set]   <= ic_tag;
                l1i_d0[iw][ic_set]    <= ic_fill_w0;
                l1i_d1[iw][ic_set]    <= ic_fill_w1;
                l1i_repl              <= iw + 2'd1;
                if (HAS_L2 && !l2_i0_hit) begin
                    logic [1:0] w2i;
                    w2i = !l2_valid[0][l2_i0_set] ? 2'd0 :
                          !l2_valid[1][l2_i0_set] ? 2'd1 :
                          !l2_valid[2][l2_i0_set] ? 2'd2 :
                          !l2_valid[3][l2_i0_set] ? 2'd3 : l2_repl;
                    l2_valid[w2i][l2_i0_set] <= 1'b1;
                    l2_tag[w2i][l2_i0_set]   <= l2_i0_tag;
                    l2_data[w2i][l2_i0_set]  <= ic_fill_w0;
                    l2_repl                  <= w2i + 2'd1;
                end
                if (HAS_L3 && !l3_i0_hit) begin
                    logic [1:0] w3i;
                    w3i = !l3_valid[0][l3_i0_set] ? 2'd0 :
                          !l3_valid[1][l3_i0_set] ? 2'd1 :
                          !l3_valid[2][l3_i0_set] ? 2'd2 :
                          !l3_valid[3][l3_i0_set] ? 2'd3 : l3_repl;
                    l3_valid[w3i][l3_i0_set] <= 1'b1;
                    l3_tag[w3i][l3_i0_set]   <= l3_i0_tag;
                    l3_data[w3i][l3_i0_set]  <= ic_fill_w0;
                    l3_repl                  <= w3i + 2'd1;
                end
            end

            // D-Cache + Unified L2/L3 invalidation, write-through update, or fill
            if (dc_inv_all) begin
                for (int w = 0; w < 4; w++) begin
                    l1d_valid[w] <= '0;
                    /* verilator lint_off WIDTHCONCAT */
                    l2_valid[w]  <= '0;
                    l3_valid[w]  <= '0;
                    /* verilator lint_on WIDTHCONCAT */
                end
            end else begin
                // D-side load fill
                if (dc_en && dc_fill_en && L1D_KB > 0) begin
                    logic [L1D_SW-1:0] fs1; logic [L1D_TW-1:0] ft1;
                    logic [1:0] dw;
                    logic found;
                    fs1 = dc_fill_paddr[2 +: L1D_SW];
                    ft1 = dc_fill_paddr[31 -: L1D_TW];
                    found = 1'b0; dw = l1d_repl;
                    for (int w = 0; w < 4; w++) begin
                        if (!found && l1d_valid[w][fs1] && l1d_tag[w][fs1] == ft1) begin
                            found = 1'b1; dw = 2'(w);
                        end
                    end
                    if (!found) begin
                        dw = !l1d_valid[0][fs1] ? 2'd0 :
                             !l1d_valid[1][fs1] ? 2'd1 :
                             !l1d_valid[2][fs1] ? 2'd2 :
                             !l1d_valid[3][fs1] ? 2'd3 : l1d_repl;
                        l1d_repl <= dw + 2'd1;
                    end
                    l1d_valid[dw][fs1] <= 1'b1;
                    l1d_tag[dw][fs1]   <= ft1;
                    l1d_data[dw][fs1]  <= dc_fill_data;

                    if (HAS_L2) begin
                        logic [L2_SW-1:0] fs2; logic [L2_TW-1:0] ft2;
                        logic [1:0] w2; logic f2;
                        fs2 = dc_fill_paddr[2 +: L2_SW];
                        ft2 = dc_fill_paddr[31 -: L2_TW];
                        f2 = 1'b0; w2 = l2_repl;
                        for (int w = 0; w < 4; w++)
                            if (!f2 && l2_valid[w][fs2] && l2_tag[w][fs2] == ft2) begin f2 = 1'b1; w2 = 2'(w); end
                        if (!f2) begin
                            w2 = !l2_valid[0][fs2] ? 2'd0 :
                                 !l2_valid[1][fs2] ? 2'd1 :
                                 !l2_valid[2][fs2] ? 2'd2 :
                                 !l2_valid[3][fs2] ? 2'd3 : l2_repl;
                            l2_repl <= w2 + 2'd1;
                        end
                        l2_valid[w2][fs2] <= 1'b1;
                        l2_tag[w2][fs2]   <= ft2;
                        l2_data[w2][fs2]  <= dc_fill_data;
                    end
                    if (HAS_L3) begin
                        logic [L3_SW-1:0] fs3; logic [L3_TW-1:0] ft3;
                        logic [1:0] w3; logic f3;
                        fs3 = dc_fill_paddr[2 +: L3_SW];
                        ft3 = dc_fill_paddr[31 -: L3_TW];
                        f3 = 1'b0; w3 = l3_repl;
                        for (int w = 0; w < 4; w++)
                            if (!f3 && l3_valid[w][fs3] && l3_tag[w][fs3] == ft3) begin f3 = 1'b1; w3 = 2'(w); end
                        if (!f3) begin
                            w3 = !l3_valid[0][fs3] ? 2'd0 :
                                 !l3_valid[1][fs3] ? 2'd1 :
                                 !l3_valid[2][fs3] ? 2'd2 :
                                 !l3_valid[3][fs3] ? 2'd3 : l3_repl;
                            l3_repl <= w3 + 2'd1;
                        end
                        l3_valid[w3][fs3] <= 1'b1;
                        l3_tag[w3][fs3]   <= ft3;
                        l3_data[w3][fs3]  <= dc_fill_data;
                    end
                end

                // Store write-through / partial-byte coherent update across L1D, L2, L3 (+ invalidate stale L1I)
                if (dc_wr_en) begin
                    // Invalidate any L1I entry covering written word (self-modifying code coherence)
                    if (L1I_KB > 0) begin
                        logic [L1I_SW-1:0] is0, is1;
                        logic [L1I_TW-1:0] it0, it1;
                        logic [31:0] prev_w;
                        prev_w = dc_wr_paddr - 32'd4;
                        is0 = dc_wr_paddr[2 +: L1I_SW]; it0 = dc_wr_paddr[31 -: L1I_TW];
                        is1 = prev_w[2 +: L1I_SW];      it1 = prev_w[31 -: L1I_TW];
                        for (int w = 0; w < 4; w++) begin
                            if (l1i_valid[w][is0] && l1i_tag[w][is0] == it0) l1i_valid[w][is0] <= 1'b0;
                            if (l1i_valid[w][is1] && l1i_tag[w][is1] == it1) l1i_valid[w][is1] <= 1'b0;
                        end
                    end

                    // Update or allocate L1D
                    if (L1D_KB > 0) begin
                        logic [L1D_SW-1:0] ws1; logic [L1D_TW-1:0] wt1;
                        logic f1; logic [1:0] w1;
                        ws1 = dc_wr_paddr[2 +: L1D_SW];
                        wt1 = dc_wr_paddr[31 -: L1D_TW];
                        f1 = 1'b0; w1 = l1d_repl;
                        for (int w = 0; w < 4; w++) begin
                            if (!f1 && l1d_valid[w][ws1] && l1d_tag[w][ws1] == wt1) begin
                                f1 = 1'b1; w1 = 2'(w);
                            end
                        end
                        if (f1) begin
                            l1d_data[w1][ws1] <= merge_be(l1d_data[w1][ws1], dc_wr_data, dc_wr_be);
                        end else if (dc_en && dc_wr_be == 4'hF) begin
                            w1 = !l1d_valid[0][ws1] ? 2'd0 :
                                 !l1d_valid[1][ws1] ? 2'd1 :
                                 !l1d_valid[2][ws1] ? 2'd2 :
                                 !l1d_valid[3][ws1] ? 2'd3 : l1d_repl;
                            l1d_valid[w1][ws1] <= 1'b1;
                            l1d_tag[w1][ws1]   <= wt1;
                            l1d_data[w1][ws1]  <= dc_wr_data;
                            l1d_repl           <= w1 + 2'd1;
                        end
                    end

                    // Update or allocate L2
                    if (HAS_L2) begin
                        logic [L2_SW-1:0] ws2; logic [L2_TW-1:0] wt2;
                        logic f2; logic [1:0] w2;
                        ws2 = dc_wr_paddr[2 +: L2_SW];
                        wt2 = dc_wr_paddr[31 -: L2_TW];
                        f2 = 1'b0; w2 = l2_repl;
                        for (int w = 0; w < 4; w++)
                            if (!f2 && l2_valid[w][ws2] && l2_tag[w][ws2] == wt2) begin f2 = 1'b1; w2 = 2'(w); end
                        if (f2) begin
                            l2_data[w2][ws2] <= merge_be(l2_data[w2][ws2], dc_wr_data, dc_wr_be);
                        end else if (dc_en && dc_wr_be == 4'hF) begin
                            w2 = !l2_valid[0][ws2] ? 2'd0 :
                                 !l2_valid[1][ws2] ? 2'd1 :
                                 !l2_valid[2][ws2] ? 2'd2 :
                                 !l2_valid[3][ws2] ? 2'd3 : l2_repl;
                            l2_valid[w2][ws2] <= 1'b1;
                            l2_tag[w2][ws2]   <= wt2;
                            l2_data[w2][ws2]  <= dc_wr_data;
                            l2_repl           <= w2 + 2'd1;
                        end
                    end

                    // Update or allocate L3
                    if (HAS_L3) begin
                        logic [L3_SW-1:0] ws3; logic [L3_TW-1:0] wt3;
                        logic f3; logic [1:0] w3;
                        ws3 = dc_wr_paddr[2 +: L3_SW];
                        wt3 = dc_wr_paddr[31 -: L3_TW];
                        f3 = 1'b0; w3 = l3_repl;
                        for (int w = 0; w < 4; w++)
                            if (!f3 && l3_valid[w][ws3] && l3_tag[w][ws3] == wt3) begin f3 = 1'b1; w3 = 2'(w); end
                        if (f3) begin
                            l3_data[w3][ws3] <= merge_be(l3_data[w3][ws3], dc_wr_data, dc_wr_be);
                        end else if (dc_en && dc_wr_be == 4'hF) begin
                            w3 = !l3_valid[0][ws3] ? 2'd0 :
                                 !l3_valid[1][ws3] ? 2'd1 :
                                 !l3_valid[2][ws3] ? 2'd2 :
                                 !l3_valid[3][ws3] ? 2'd3 : l3_repl;
                            l3_valid[w3][ws3] <= 1'b1;
                            l3_tag[w3][ws3]   <= wt3;
                            l3_data[w3][ws3]  <= dc_wr_data;
                            l3_repl           <= w3 + 2'd1;
                        end
                    end
                end

                // Single-line invalidation (SMP snoop or DCCMVAC) wins over fills
                if (dc_inv_line) begin
                    logic [31:0] ia;
                    ia = {dc_inv_word, 2'b00};
                    if (L1D_KB > 0) begin
                        logic [L1D_SW-1:0] is1; logic [L1D_TW-1:0] it1;
                        is1 = ia[2 +: L1D_SW]; it1 = ia[31 -: L1D_TW];
                        for (int w = 0; w < 4; w++)
                            if (l1d_valid[w][is1] && l1d_tag[w][is1] == it1) l1d_valid[w][is1] <= 1'b0;
                    end
                    if (HAS_L2) begin
                        logic [L2_SW-1:0] is2; logic [L2_TW-1:0] it2;
                        is2 = ia[2 +: L2_SW]; it2 = ia[31 -: L2_TW];
                        for (int w = 0; w < 4; w++)
                            if (l2_valid[w][is2] && l2_tag[w][is2] == it2) l2_valid[w][is2] <= 1'b0;
                    end
                    if (HAS_L3) begin
                        logic [L3_SW-1:0] is3; logic [L3_TW-1:0] it3;
                        is3 = ia[2 +: L3_SW]; it3 = ia[31 -: L3_TW];
                        for (int w = 0; w < 4; w++)
                            if (l3_valid[w][is3] && l3_tag[w][is3] == it3) l3_valid[w][is3] <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
