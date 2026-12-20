`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Module:  leg_mmu_tlb (with package leg_tlb_pkg)
// Clean-Room Multi-Level VMSAv7 TLB:
//   - Dedicated L1 ITLB (parameterizable ITLB_ENTRIES: 8 / 16 / 32)
//   - Dedicated L1 DTLB (parameterizable DTLB_ENTRIES: 8 / 16 / 32)
//   - Unified 4-way L2 STLB (parameterizable STLB_SETS: 0 / 32x4=128 / 64x4=256)
//   - Supports 1MB Sections & 4KB Small Pages, ASID (CONTEXTIDR[7:0]) + global bit,
//     full VMSAv7 DACR domain & AP/XN permission checks, and TLBIALL / TLBIMVA / TLBIASID.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

package leg_tlb_pkg;
    typedef struct packed {
        logic        valid;
        logic        is_section;
        logic        global_bit;
        logic [7:0]  asid;
        logic [19:0] vpn;
        logic [19:0] ppn;
        logic [3:0]  domain;
        logic [2:0]  ap;
        logic        xn;
    } leg_tlb_entry_t;
endpackage

module leg_mmu_tlb
    import leg_tlb_pkg::*;
#(
    parameter int ITLB_ENTRIES = 16,
    parameter int DTLB_ENTRIES = 16,
    parameter int STLB_SETS    = 32  // 0 = disable L2 STLB; >0 = 4-way x STLB_SETS
)(
    input  logic           clk,
    input  logic           rst_n,

    // CP15 VMSAv7 control inputs
    input  logic           mmu_en,
    input  logic [31:0]    dacr,
    input  logic [7:0]     cur_asid,
    input  logic           is_priv,

    // Instruction Fetch lookup
    input  logic [31:0]    if_va,
    output logic           if_hit,
    output logic           if_fault,
    output logic [4:0]     if_fs,
    output logic [3:0]     if_dom,
    output logic [31:0]    if_pa,

    // Data Access lookup
    input  logic [31:0]    d_va,
    input  logic           d_is_store,
    output logic           d_hit,
    output logic           d_fault,
    output logic [4:0]     d_fs,
    output logic [3:0]     d_dom,
    output logic [31:0]    d_pa,

    // Hardware PTW Refill
    input  logic           refill_valid,
    input  logic           refill_for_ifetch,
    input  leg_tlb_entry_t refill_entry,

    // CP15 TLB Maintenance
    input  logic           inv_all,
    input  logic           inv_mva,
    input  logic [31:0]    inv_va,
    input  logic           inv_asid,
    input  logic [7:0]     inv_asid_val,

    // Hardware telemetry
    output logic [31:0]    perf_itlb_hits,
    output logic [31:0]    perf_dtlb_hits,
    output logic [31:0]    perf_stlb_hits
);
    localparam int IW    = $clog2(ITLB_ENTRIES);
    localparam int DW    = $clog2(DTLB_ENTRIES);
    localparam int SSETS = (STLB_SETS > 0) ? STLB_SETS : 1;
    localparam int SW    = (SSETS > 1) ? $clog2(SSETS) : 1;

    // L1 ITLB & L1 DTLB
    leg_tlb_entry_t itlb [0:ITLB_ENTRIES-1];
    leg_tlb_entry_t dtlb [0:DTLB_ENTRIES-1];
    logic [IW-1:0]  itlb_repl;
    logic [DW-1:0]  dtlb_repl;

    // Unified 4-way L2 STLB (packed valid vectors for O(1) reset & TLBIALL)
    logic [SSETS-1:0] stlb_valid [0:3];
    leg_tlb_entry_t   stlb_ent   [0:3][0:SSETS-1];
    logic [1:0]       stlb_repl  [0:SSETS-1];

    function automatic logic entry_matches(input leg_tlb_entry_t e, input logic [31:0] va, input logic [7:0] asid);
        logic va_match, asid_match;
        va_match   = e.is_section ? (e.vpn[19:8] == va[31:20]) : (e.vpn == va[31:12]);
        asid_match = e.global_bit || (e.asid == asid);
        return e.valid && va_match && asid_match;
    endfunction

    function automatic logic [31:0] entry_pa(input leg_tlb_entry_t e, input logic [31:0] va);
        return e.is_section ? {e.ppn[19:8], va[19:0]} : {e.ppn, va[11:0]};
    endfunction

    task automatic check_perms(
        input  leg_tlb_entry_t e,
        input  logic           is_ifetch,
        input  logic           is_store,
        output logic           fault,
        output logic [4:0]     fs
    );
        logic [1:0] dom_ctrl;
        logic       perm_ok;
        fault    = 1'b0;
        fs       = 5'd0;
        dom_ctrl = (dacr >> (e.domain * 2)) & 2'b11;
        if (dom_ctrl == 2'b00 || dom_ctrl == 2'b10) begin
            fault = 1'b1;
            fs    = e.is_section ? 5'b01001 : 5'b01011;
        end else if (dom_ctrl == 2'b01) begin
            if (is_ifetch && e.xn) begin
                fault = 1'b1;
                fs    = e.is_section ? 5'b01101 : 5'b01111;
            end else begin
                case (e.ap)
                    3'b000: perm_ok = 1'b0;
                    3'b001: perm_ok = is_priv;
                    3'b010: perm_ok = is_ifetch ? 1'b1 : (is_priv || !is_store);
                    3'b011: perm_ok = 1'b1;
                    3'b101: perm_ok = is_ifetch ? is_priv : (is_priv && !is_store);
                    3'b110, 3'b111: perm_ok = is_ifetch ? 1'b1 : !is_store;
                    default: perm_ok = 1'b0;
                endcase
                if (!perm_ok) begin
                    fault = 1'b1;
                    fs    = e.is_section ? 5'b01101 : 5'b01111;
                end
            end
        end
    endtask

    // L1 + L2 STLB combinational lookups
    logic           if_l1_hit, if_l2_hit;
    leg_tlb_entry_t if_sel_ent;
    logic           d_l1_hit, d_l2_hit;
    leg_tlb_entry_t d_sel_ent;

    wire [SW-1:0] if_stlb_set_pg  = if_va[12 +: SW];
    wire [SW-1:0] if_stlb_set_sec = if_va[20 +: SW];
    wire [SW-1:0] d_stlb_set_pg   = d_va[12 +: SW];
    wire [SW-1:0] d_stlb_set_sec  = d_va[20 +: SW];

    always_comb begin
        if_l1_hit  = 1'b0;
        if_l2_hit  = 1'b0;
        if_sel_ent = '0;
        if_hit     = 1'b0;
        if_fault   = 1'b0;
        if_fs      = 5'd0;
        if_dom     = 4'd0;
        if_pa      = if_va;

        if (!mmu_en) begin
            if_hit = 1'b1;
            if_pa  = if_va;
        end else begin
            for (int i = 0; i < ITLB_ENTRIES; i++) begin
                if (!if_l1_hit && entry_matches(itlb[i], if_va, cur_asid)) begin
                    if_l1_hit  = 1'b1;
                    if_sel_ent = itlb[i];
                end
            end
            if (!if_l1_hit && STLB_SETS > 0) begin
                for (int w = 0; w < 4; w++) begin
                    if (!if_l2_hit && stlb_valid[w][if_stlb_set_pg] &&
                        !stlb_ent[w][if_stlb_set_pg].is_section &&
                        entry_matches(stlb_ent[w][if_stlb_set_pg], if_va, cur_asid)) begin
                        if_l2_hit  = 1'b1;
                        if_sel_ent = stlb_ent[w][if_stlb_set_pg];
                    end
                    if (!if_l2_hit && stlb_valid[w][if_stlb_set_sec] &&
                        stlb_ent[w][if_stlb_set_sec].is_section &&
                        entry_matches(stlb_ent[w][if_stlb_set_sec], if_va, cur_asid)) begin
                        if_l2_hit  = 1'b1;
                        if_sel_ent = stlb_ent[w][if_stlb_set_sec];
                    end
                end
            end
            if (if_l1_hit || if_l2_hit) begin
                if_hit = 1'b1;
                if_dom = if_sel_ent.domain;
                if_pa  = entry_pa(if_sel_ent, if_va);
                check_perms(if_sel_ent, 1'b1, 1'b0, if_fault, if_fs);
            end
        end
    end

    always_comb begin
        d_l1_hit  = 1'b0;
        d_l2_hit  = 1'b0;
        d_sel_ent = '0;
        d_hit     = 1'b0;
        d_fault   = 1'b0;
        d_fs      = 5'd0;
        d_dom     = 4'd0;
        d_pa      = d_va;

        if (!mmu_en) begin
            d_hit = 1'b1;
            d_pa  = d_va;
        end else begin
            for (int i = 0; i < DTLB_ENTRIES; i++) begin
                if (!d_l1_hit && entry_matches(dtlb[i], d_va, cur_asid)) begin
                    d_l1_hit  = 1'b1;
                    d_sel_ent = dtlb[i];
                end
            end
            if (!d_l1_hit && STLB_SETS > 0) begin
                for (int w = 0; w < 4; w++) begin
                    if (!d_l2_hit && stlb_valid[w][d_stlb_set_pg] &&
                        !stlb_ent[w][d_stlb_set_pg].is_section &&
                        entry_matches(stlb_ent[w][d_stlb_set_pg], d_va, cur_asid)) begin
                        d_l2_hit  = 1'b1;
                        d_sel_ent = stlb_ent[w][d_stlb_set_pg];
                    end
                    if (!d_l2_hit && stlb_valid[w][d_stlb_set_sec] &&
                        stlb_ent[w][d_stlb_set_sec].is_section &&
                        entry_matches(stlb_ent[w][d_stlb_set_sec], d_va, cur_asid)) begin
                        d_l2_hit  = 1'b1;
                        d_sel_ent = stlb_ent[w][d_stlb_set_sec];
                    end
                end
            end
            if (d_l1_hit || d_l2_hit) begin
                d_hit = 1'b1;
                d_dom = d_sel_ent.domain;
                d_pa  = entry_pa(d_sel_ent, d_va);
                check_perms(d_sel_ent, 1'b0, d_is_store, d_fault, d_fs);
            end
        end
    end

    // Sequential refills, L2->L1 promotion & CP15 maintenance
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            itlb_repl      <= '0;
            dtlb_repl      <= '0;
            perf_itlb_hits <= 32'd0;
            perf_dtlb_hits <= 32'd0;
            perf_stlb_hits <= 32'd0;
            for (int i = 0; i < ITLB_ENTRIES; i++) itlb[i].valid <= 1'b0;
            for (int i = 0; i < DTLB_ENTRIES; i++) dtlb[i].valid <= 1'b0;
            for (int w = 0; w < 4; w++) stlb_valid[w] <= '0;
            for (int s = 0; s < SSETS; s++) stlb_repl[s] <= 2'd0;
        end else if (inv_all) begin
            for (int i = 0; i < ITLB_ENTRIES; i++) itlb[i].valid <= 1'b0;
            for (int i = 0; i < DTLB_ENTRIES; i++) dtlb[i].valid <= 1'b0;
            for (int w = 0; w < 4; w++) stlb_valid[w] <= '0;
        end else begin
            // Selective MVA invalidation
            if (inv_mva) begin
                for (int i = 0; i < ITLB_ENTRIES; i++) begin
                    if (itlb[i].valid &&
                        (itlb[i].is_section ? (itlb[i].vpn[19:8] == inv_va[31:20]) : (itlb[i].vpn == inv_va[31:12])))
                        itlb[i].valid <= 1'b0;
                end
                for (int i = 0; i < DTLB_ENTRIES; i++) begin
                    if (dtlb[i].valid &&
                        (dtlb[i].is_section ? (dtlb[i].vpn[19:8] == inv_va[31:20]) : (dtlb[i].vpn == inv_va[31:12])))
                        dtlb[i].valid <= 1'b0;
                end
                if (STLB_SETS > 0) begin
                    logic [SW-1:0] spg, ssec;
                    spg  = inv_va[12 +: SW];
                    ssec = inv_va[20 +: SW];
                    for (int w = 0; w < 4; w++) begin
                        if (stlb_valid[w][spg] && !stlb_ent[w][spg].is_section && stlb_ent[w][spg].vpn == inv_va[31:12])
                            stlb_valid[w][spg] <= 1'b0;
                        if (stlb_valid[w][ssec] && stlb_ent[w][ssec].is_section && stlb_ent[w][ssec].vpn[19:8] == inv_va[31:20])
                            stlb_valid[w][ssec] <= 1'b0;
                    end
                end
            end else if (inv_asid) begin
                for (int i = 0; i < ITLB_ENTRIES; i++)
                    if (itlb[i].valid && !itlb[i].global_bit && itlb[i].asid == inv_asid_val)
                        itlb[i].valid <= 1'b0;
                for (int i = 0; i < DTLB_ENTRIES; i++)
                    if (dtlb[i].valid && !dtlb[i].global_bit && dtlb[i].asid == inv_asid_val)
                        dtlb[i].valid <= 1'b0;
                if (STLB_SETS > 0) begin
                    // Conservative L2 STLB flush on ASID invalidate keeps hardware compact
                    for (int w = 0; w < 4; w++) stlb_valid[w] <= '0;
                end
            end else begin
                // L2 STLB -> L1 promotion on hit
                if (mmu_en && if_l1_hit) perf_itlb_hits <= perf_itlb_hits + 32'd1;
                if (mmu_en && d_l1_hit)  perf_dtlb_hits <= perf_dtlb_hits + 32'd1;

                if (mmu_en && if_l2_hit) begin
                    itlb[itlb_repl] <= if_sel_ent;
                    itlb_repl       <= itlb_repl + IW'(1);
                    perf_stlb_hits  <= perf_stlb_hits + 32'd1;
                end
                if (mmu_en && d_l2_hit) begin
                    dtlb[dtlb_repl] <= d_sel_ent;
                    dtlb_repl       <= dtlb_repl + DW'(1);
                    perf_stlb_hits  <= perf_stlb_hits + 32'd1;
                end

                // Hardware PTW Refill into L1 + unified L2 STLB
                if (refill_valid) begin
                    if (refill_for_ifetch) begin
                        itlb[itlb_repl] <= refill_entry;
                        itlb_repl       <= itlb_repl + IW'(1);
                    end else begin
                        dtlb[dtlb_repl] <= refill_entry;
                        dtlb_repl       <= dtlb_repl + DW'(1);
                    end
                    if (STLB_SETS > 0) begin
                        logic [SW-1:0] sidx;
                        logic [1:0]    sway;
                        sidx = refill_entry.is_section ? refill_entry.vpn[8 +: SW] : refill_entry.vpn[0 +: SW];
                        sway = !stlb_valid[0][sidx] ? 2'd0 :
                               !stlb_valid[1][sidx] ? 2'd1 :
                               !stlb_valid[2][sidx] ? 2'd2 :
                               !stlb_valid[3][sidx] ? 2'd3 : stlb_repl[sidx];
                        stlb_valid[sway][sidx] <= 1'b1;
                        stlb_ent[sway][sidx]   <= refill_entry;
                        stlb_repl[sidx]        <= sway + 2'd1;
                    end
                end
            end
        end
    end
endmodule
