`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Module:  leg_dsb_cache
// Clean-Room Decoded Stream Buffer (DSB / uop Cache):
//   - 2-way set-associative cache of pre-decoded leg_uop_t packets
//     (2-wide for Max9Performance, 4-wide for Max9Ultra).
//   - Tag includes {pc, cpsr_t, cpsr_it, carry_in} to prevent any Thumb IT or
//     carry-dependent A32 immediate aliasing.
//   - Packed per-way valid bitvector enables 1-cycle reset and 1-cycle coherent
//     invalidation on memory writes, ISB, ICIALLU, TLB invalidation, or SMP snoops.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_dsb_cache
    import legv7_pkg::*;
#(
    parameter int SETS = 16,
    parameter bit WIDE = 1'b0
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        en,
    input  logic        inv_all,

    // Lookup key
    input  logic [31:0] lookup_pc,
    input  logic        cpsr_t,
    input  logic [7:0]  cpsr_it,
    input  logic        carry_in,

    // Lookup hit result
    output logic        hit,
    output leg_uop_t    out_uop0,
    output leg_uop_t    out_uop1,
    output leg_uop_t    out_extra0,
    output leg_uop_t    out_extra1,
    output logic [31:0] out_pc_slot1,
    output logic [31:0] out_pc_after_s1,
    output logic        out_slot1_valid,

    // Miss fill (registered on posedge clk)
    input  logic        fill_en,
    input  leg_uop_t    in_uop0,
    input  leg_uop_t    in_uop1,
    input  leg_uop_t    in_extra0,
    input  leg_uop_t    in_extra1,
    input  logic [31:0] in_pc_slot1,
    input  logic [31:0] in_pc_after_s1,
    input  logic        in_slot1_valid,

    // Hardware telemetry
    output logic [31:0] perf_dsb_hits,
    output logic [31:0] perf_dsb_misses
);
    localparam int SET_W = $clog2(SETS);
    localparam int TAG_W = (32 - 1 - SET_W) + 1 + 8 + 1; // pc[31:SET_W+1] + T + IT + Cin

    typedef struct packed {
        leg_uop_t    uop0;
        leg_uop_t    uop1;
        leg_uop_t    extra0;
        leg_uop_t    extra1;
        logic [31:0] pc_slot1;
        logic [31:0] pc_after_s1;
        logic        slot1_valid;
    } dsb_line_t;

    logic [SETS-1:0]  way_valid [0:1];
    logic [SETS-1:0]  repl_lru;
    logic [TAG_W-1:0] tag_mem   [0:1][0:SETS-1];
    dsb_line_t        line_mem  [0:1][0:SETS-1];

    wire [SET_W-1:0] idx = lookup_pc[SET_W:1];
    wire [TAG_W-1:0] tag = {lookup_pc[31:SET_W+1], cpsr_t, cpsr_it, carry_in};

    logic hit0, hit1;
    assign hit0 = en && !inv_all && way_valid[0][idx] && (tag_mem[0][idx] == tag);
    assign hit1 = en && !inv_all && way_valid[1][idx] && (tag_mem[1][idx] == tag);
    assign hit  = hit0 || hit1;

    dsb_line_t sel_line;
    assign sel_line        = hit0 ? line_mem[0][idx] : line_mem[1][idx];
    assign out_uop0        = sel_line.uop0;
    assign out_uop1        = sel_line.uop1;
    assign out_extra0      = WIDE ? sel_line.extra0 : '0;
    assign out_extra1      = WIDE ? sel_line.extra1 : '0;
    assign out_pc_slot1    = sel_line.pc_slot1;
    assign out_pc_after_s1 = sel_line.pc_after_s1;
    assign out_slot1_valid = sel_line.slot1_valid;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            way_valid[0]    <= '0;
            way_valid[1]    <= '0;
            repl_lru        <= '0;
            perf_dsb_hits   <= 32'd0;
            perf_dsb_misses <= 32'd0;
        end else if (inv_all) begin
            way_valid[0] <= '0;
            way_valid[1] <= '0;
        end else if (en) begin
            if (hit) begin
                repl_lru[idx] <= hit0 ? 1'b1 : 1'b0;
                if (fill_en) perf_dsb_hits <= perf_dsb_hits + 32'd1;
            end else if (fill_en) begin
                logic w;
                w = !way_valid[0][idx] ? 1'b0 :
                    !way_valid[1][idx] ? 1'b1 : repl_lru[idx];
                way_valid[w][idx] <= 1'b1;
                tag_mem[w][idx]   <= tag;
                line_mem[w][idx]  <= '{
                    uop0:        in_uop0,
                    uop1:        in_uop1,
                    extra0:      WIDE ? in_extra0 : '0,
                    extra1:      WIDE ? in_extra1 : '0,
                    pc_slot1:    in_pc_slot1,
                    pc_after_s1: in_pc_after_s1,
                    slot1_valid: in_slot1_valid
                };
                repl_lru[idx]   <= ~w;
                perf_dsb_misses <= perf_dsb_misses + 32'd1;
            end
        end
    end
endmodule
