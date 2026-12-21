`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module tb_mem_subsys;
    import legv7_pkg::*;
    import leg_tlb_pkg::*;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    // 1. DSB Cache instance
    logic        dsb_en, dsb_inv, dsb_fill, dsb_hit, dsb_t, dsb_s1_in, dsb_s1_out;
    logic [7:0]  dsb_it;
    logic [31:0] dsb_pc, dsb_pcs1_in, dsb_pca_in, dsb_pcs1_out, dsb_pca_out;
    leg_uop_t    dsb_u0_in, dsb_u1_in, dsb_e0_in, dsb_e1_in;
    leg_uop_t    dsb_u0_out, dsb_u1_out, dsb_e0_out, dsb_e1_out;
    logic [31:0] perf_dsb_hits, perf_dsb_misses;

    leg_dsb_cache #(.SETS(16), .WIDE(1'b1)) u_dsb (
        .clk, .rst_n, .en(dsb_en), .inv_all(dsb_inv),
        .lookup_pc(dsb_pc), .cpsr_t(dsb_t), .cpsr_it(dsb_it),
        .hit(dsb_hit), .out_uop0(dsb_u0_out), .out_uop1(dsb_u1_out),
        .out_extra0(dsb_e0_out), .out_extra1(dsb_e1_out),
        .out_pc_slot1(dsb_pcs1_out), .out_pc_after_s1(dsb_pca_out), .out_slot1_valid(dsb_s1_out),
        .fill_en(dsb_fill), .in_uop0(dsb_u0_in), .in_uop1(dsb_u1_in),
        .in_extra0(dsb_e0_in), .in_extra1(dsb_e1_in),
        .in_pc_slot1(dsb_pcs1_in), .in_pc_after_s1(dsb_pca_in), .in_slot1_valid(dsb_s1_in),
        .perf_dsb_hits, .perf_dsb_misses
    );

    // 2. Multi-level TLB instance (L1 ITLB=8, L1 DTLB=8, L2 STLB=16x4=64)
    logic           mmu_en, is_priv, d_is_store;
    logic [31:0]    dacr, if_va, d_va, if_pa, d_pa, inv_va;
    logic [7:0]     cur_asid, inv_asid_val;
    logic           if_hit, if_fault, d_hit, d_fault;
    logic [4:0]     if_fs, d_fs;
    logic [3:0]     if_dom, d_dom;
    logic           refill_valid, refill_for_ifetch, tlb_inv_all, tlb_inv_mva, tlb_inv_asid;
    leg_tlb_entry_t refill_entry;
    logic [31:0]    perf_itlb_hits, perf_dtlb_hits, perf_stlb_hits;

    leg_mmu_tlb #(.ITLB_ENTRIES(8), .DTLB_ENTRIES(8), .STLB_SETS(16)) u_tlb (
        .clk, .rst_n, .mmu_en, .dacr, .cur_asid, .is_priv,
        .if_va, .if_hit, .if_fault, .if_fs, .if_dom, .if_pa,
        .d_va, .d_is_store, .d_hit, .d_fault, .d_fs, .d_dom, .d_pa,
        .refill_valid, .refill_for_ifetch, .refill_entry,
        .inv_all(tlb_inv_all), .inv_mva(tlb_inv_mva), .inv_va, .inv_asid(tlb_inv_asid), .inv_asid_val,
        .perf_itlb_hits, .perf_dtlb_hits, .perf_stlb_hits
    );

    // 3. L1/L2/L3 Cache Hierarchy instance (small 1KB L1D -> 4KB L2 -> 16KB L3 to test L2 & L3 hits easily)
    logic        ic_en, dc_en, ic_hit, dc_hit, ic_fill_en, ic_inv_all, dc_fill_en, dc_wr_en, dc_inv_all, dc_inv_line;
    logic [3:0]  dc_wr_be;
    logic [31:0] ic_paddr, ic_rdata0, ic_rdata1, ic_fill_w0, ic_fill_w1;
    logic [31:0] dc_paddr, dc_rdata, dc_fill_paddr, dc_fill_data, dc_wr_paddr, dc_wr_data;
    logic [31:2] dc_inv_word;
    logic [31:0] perf_l1i_hits, perf_l1d_hits, perf_l2_hits, perf_l3_hits;

    leg_cache_hier #(.L1I_KB(1), .L1D_KB(1), .L2_KB(4), .L3_KB(16)) u_cache (
        .clk, .rst_n, .ic_en, .dc_en,
        .ic_paddr, .ic_hit, .ic_rdata0, .ic_rdata1, .ic_fill_en, .ic_fill_w0, .ic_fill_w1, .ic_inv_all,
        .dc_paddr, .dc_hit, .dc_rdata, .dc_fill_en, .dc_fill_paddr, .dc_fill_data,
        .dc_wr_en, .dc_wr_be, .dc_wr_paddr, .dc_wr_data, .dc_inv_all, .dc_inv_line, .dc_inv_word,
        .perf_l1i_hits, .perf_l1d_hits, .perf_l2_hits, .perf_l3_hits
    );

    initial begin
        dsb_en = 1; dsb_inv = 0; dsb_fill = 0; dsb_pc = 0; dsb_t = 0; dsb_it = 0;
        dsb_u0_in = '0; dsb_u1_in = '0; dsb_e0_in = '0; dsb_e1_in = '0;
        dsb_pcs1_in = 0; dsb_pca_in = 0; dsb_s1_in = 1;

        mmu_en = 1; dacr = 32'h5555_5555; cur_asid = 8'h11; is_priv = 1; d_is_store = 0;
        if_va = 0; d_va = 0; refill_valid = 0; refill_for_ifetch = 0; refill_entry = '0;
        tlb_inv_all = 0; tlb_inv_mva = 0; inv_va = 0; tlb_inv_asid = 0; inv_asid_val = 0;

        ic_en = 1; dc_en = 1; ic_paddr = 0; ic_fill_en = 0; ic_fill_w0 = 0; ic_fill_w1 = 0; ic_inv_all = 0;
        dc_paddr = 0; dc_fill_en = 0; dc_fill_paddr = 0; dc_fill_data = 0;
        dc_wr_en = 0; dc_wr_be = 4'hF; dc_wr_paddr = 0; dc_wr_data = 0;
        dc_inv_all = 0; dc_inv_line = 0; dc_inv_word = 0;

        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        // ---- Test 1: DSB Cache ----
        @(negedge clk);
        dsb_pc = 32'h4000_0100;
        dsb_u0_in.valid = 1; dsb_u0_in.pc = 32'h4000_0100; dsb_u0_in.imm32 = 32'h1234;
        dsb_u1_in.valid = 1; dsb_u1_in.pc = 32'h4000_0104; dsb_u1_in.imm32 = 32'h5678;
        dsb_pcs1_in = 32'h4000_0104; dsb_pca_in = 32'h4000_0108;
        #1; if (dsb_hit) $fatal(1, "DSB cold hit");
        dsb_fill = 1; @(posedge clk); @(negedge clk); dsb_fill = 0;
        #1;
        if (!dsb_hit || dsb_u0_out.imm32 !== 32'h1234 || dsb_u1_out.imm32 !== 32'h5678)
            $fatal(1, "DSB hit mismatch");
        dsb_it = 8'h18; #1;
        if (dsb_hit) $fatal(1, "DSB IT alias");
        dsb_it = 0; dsb_t = 1; #1;
        if (dsb_hit) $fatal(1, "DSB ISA alias");
        dsb_t = 0; #1;
        if (!dsb_hit) $fatal(1, "DSB tag restore");
        // Invalidate must clear immediately
        dsb_inv = 1; @(posedge clk); @(negedge clk); dsb_inv = 0; #1;
        if (dsb_hit) $fatal(1, "DSB inv_all failed");

        // ---- Test 2: Multi-Level TLB + L2 STLB Promotion + ASID ----
        // Fill 10 pages into DTLB (DTLB has 8 entries -> page 0 gets evicted from L1 DTLB but stays in L2 STLB!)
        for (int p = 0; p < 10; p++) begin
            @(negedge clk);
            refill_valid = 1; refill_for_ifetch = 0;
            refill_entry = '{
                valid: 1'b1, is_section: 1'b0, global_bit: 1'b0, asid: 8'h11,
                vpn: 20'(20'h10000 + p), ppn: 20'(20'h40000 + p),
                domain: 4'd0, ap: 3'b011, xn: 1'b0
            };
            @(posedge clk);
        end
        @(negedge clk); refill_valid = 0;
        // Lookup page 0 on D-side -> must hit via L2 STLB and promote back to L1!
        d_va = 32'h1000_0024; #1;
        if (!d_hit || d_fault || d_pa !== 32'h4000_0024)
            $fatal(1, "STLB hit failed: hit=%b fault=%b pa=%h", d_hit, d_fault, d_pa);
        @(posedge clk); @(negedge clk);
        if (perf_stlb_hits == 0) $fatal(1, "Expected STLB hit counter increment");
        // Switch ASID -> non-global page 0 must miss!
        cur_asid = 8'h22; #1;
        if (d_hit) $fatal(1, "ASID isolation failed");
        cur_asid = 8'h11; #1;
        if (!d_hit) $fatal(1, "ASID restore failed");
        // TLBIMVA page 0 -> must miss
        tlb_inv_mva = 1; inv_va = 32'h1000_0000; @(posedge clk); @(negedge clk); tlb_inv_mva = 0; #1;
        if (d_hit) $fatal(1, "TLBIMVA failed");

        // ---- Test 3: L1D -> L2 -> L3 Hierarchy & Snoop Coherency ----
        // L1D=1KB (64 sets x 4 ways x 4B -> stride 256B = 0x100)
        // L2=4KB (256 sets x 4 ways -> stride 1024B = 0x400)
        // Fill 5 conflicting addresses at stride 0x100 -> addr 0 evicted from L1D, still in L2!
        for (int k = 0; k < 5; k++) begin
            @(negedge clk);
            dc_fill_en = 1; dc_fill_paddr = 32'h4000_0000 + (k * 32'h100); dc_fill_data = 32'hBEEF_0000 | k;
            @(posedge clk);
        end
        @(negedge clk); dc_fill_en = 0;
        dc_paddr = 32'h4000_0000; #1;
        if (!dc_hit || dc_rdata !== 32'hBEEF_0000) $fatal(1, "L2 backing hit failed: hit=%b data=%h", dc_hit, dc_rdata);
        @(posedge clk); @(negedge clk);
        if (perf_l2_hits == 0) $fatal(1, "Expected L2 hit");
        // Now fill 4 more addresses at L2 stride (0x400) to evict 0x4000_0000 from L2 -> must hit L3!
        for (int k = 1; k <= 4; k++) begin
            @(negedge clk);
            dc_fill_en = 1; dc_fill_paddr = 32'h4000_0000 + (k * 32'h400); dc_fill_data = 32'hFACE_0000 | k;
            @(posedge clk);
        end
        @(negedge clk); dc_fill_en = 0;
        dc_paddr = 32'h4000_0000; #1;
        if (!dc_hit || dc_rdata !== 32'hBEEF_0000) $fatal(1, "L3 backing hit failed: hit=%b data=%h", dc_hit, dc_rdata);
        @(posedge clk); @(negedge clk);
        if (perf_l3_hits == 0) $fatal(1, "Expected L3 hit");
        // Partial byte write update on 0x4000_0000
        dc_wr_en = 1; dc_wr_be = 4'b0011; dc_wr_paddr = 32'h4000_0000; dc_wr_data = 32'h0000_CAFE;
        @(posedge clk); @(negedge clk); dc_wr_en = 0; #1;
        if (!dc_hit || dc_rdata !== 32'hBEEF_CAFE) $fatal(1, "Partial write coherence failed: %h", dc_rdata);
        // Snoop invalidate 0x4000_0000 -> must miss at ALL levels (L1D, L2, L3)
        dc_inv_line = 1; dc_inv_word = 30'h1000_0000;
        @(posedge clk); @(negedge clk); dc_inv_line = 0; #1;
        if (dc_hit) $fatal(1, "Snoop invalidate failed across L1/L2/L3");

        $display("MEM_SUBSYS PASS dsb_m=%0d stlb_h=%0d l2_h=%0d l3_h=%0d",
                 perf_dsb_misses, perf_stlb_hits, perf_l2_hits, perf_l3_hits);
        $finish;
    end
endmodule
