`timescale 1ns / 1ps
module tb_leg_scu;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [3:0]       core_rst_n;
    logic [3:0]       core_smp_en = 4'b0000;
    logic [3:0]       wr_valid    = 4'b0000;
    logic [3:0][31:0] wr_paddr    = '0;
    logic [3:0]       snoop_valid;
    logic [31:2]      snoop_paddr;
    logic             scu_inv_all;
    logic [3:0][1:0]  core_excl_op    = '0;
    logic [3:0][31:2] core_excl_paddr = '0;
    logic [3:0]       core_excl_strex_ok;
    logic             reg_we    = 1'b0;
    logic [7:0]       reg_addr  = 8'h00;
    logic [31:0]      reg_wdata = 32'd0;
    logic [31:0]      reg_rdata;
    logic [31:0]      perf_snoop_bcasts, perf_excl_commits, perf_excl_collisions;

    logic [3:0] wr_pending = 0;
    leg_scu #(.NUM_CORES(4)) dut (.*);

    initial begin
        $display("========================================================================");
        $display(" Leg RISC Open Source Project — Standalone LegSCU (4-Core) Verification");
        $display("========================================================================");
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        #1;
        if (core_rst_n !== 4'b0001) $fatal(1, "Reset boot_mask failed");

        // 1. Enable SCU and release Cores 1..3
        @(negedge clk);
        reg_we = 1'b1; reg_addr = 8'h00; reg_wdata = 32'd1; @(posedge clk);
        @(negedge clk);
        reg_addr = 8'h08; reg_wdata = 32'hF; @(posedge clk);
        @(negedge clk);
        reg_we = 1'b0; core_smp_en = 4'b1111; #1;
        reg_addr = 8'h04; #1;
        if (core_rst_n !== 4'b1111 || reg_rdata !== 32'h0000_00F3)
            $fatal(1, "SCU_CONFIG mismatch: 0x%08x", reg_rdata);

        // 2. Test 1-cycle write-snoop invalidation broadcast from Core 2 -> Peers 0,1,3
        wr_valid = 4'b0100; wr_paddr[2] = 32'h2000_4010; #1;
        if (snoop_valid !== 4'b1011 || snoop_paddr !== 30'h0800_1004)
            $fatal(1, "Snoop broadcast failed: valid=%b paddr=0x%08x", snoop_valid, {snoop_paddr, 2'b00});
        @(posedge clk); @(negedge clk); wr_valid = 4'b0000; #1;

        // 3. Test same-cycle 4-core LDREX -> simultaneous STREX tie-break (exact 1 winner, 3 collisions)
        for (int c = 0; c < 4; c++) begin
            core_excl_op[c]    = 2'b01;
            core_excl_paddr[c] = 30'h0800_2000;
        end
        @(posedge clk); @(negedge clk);
        for (int c = 0; c < 4; c++) core_excl_op[c] = 2'b10;
        #1;
        if ($countones(core_excl_strex_ok) !== 1)
            $fatal(1, "Same-cycle STREX must grant exactly 1 core, got %b", core_excl_strex_ok);
        @(posedge clk); @(negedge clk);
        core_excl_op = '0; #1;
        if (perf_excl_commits !== 32'd1 || perf_excl_collisions !== 32'd3)
            $fatal(1, "STREX counters mismatch: commits=%0d col=%0d", perf_excl_commits, perf_excl_collisions);

        // 4. Test normal coherent write invalidating peer LDREX reservation
        core_excl_op[0] = 2'b01; core_excl_paddr[0] = 30'h0800_3000; @(posedge clk); @(negedge clk);
        core_excl_op[0] = 2'b00;
        wr_valid = 4'b0010; wr_paddr[1] = 32'h2000_C000; @(posedge clk); @(negedge clk);
        wr_valid = 4'b0000;
        core_excl_op[0] = 2'b10; core_excl_paddr[0] = 30'h0800_3000; #1;
        if (core_excl_strex_ok[0] !== 1'b0) $fatal(1, "Write snoop failed to invalidate peer LDREX");
        @(posedge clk); @(negedge clk); core_excl_op[0] = 2'b00;

        // STREX must also fail on the exact cycle a conflicting write commits.
        core_excl_op[0] = 2'b01;
        @(posedge clk); @(negedge clk);
        wr_valid = 4'b0010;
        core_excl_op[0] = 2'b10;
        #1;
        if (core_excl_strex_ok[0] !== 0) $fatal(1, "Racing write lost");
        @(posedge clk); @(negedge clk);
        wr_valid = '0;
        core_excl_op = '0;

        // A store blocked by another writer is already in flight. A peer
        // must retry STREX without forwarding or snooping the waiting store.
        core_excl_op[0] = 2'b01;
        @(posedge clk); @(negedge clk);
        wr_pending = 4'b0010;
        core_excl_op[0] = 2'b10;
        #1;
        if (core_excl_strex_ok[0] !== 0 || snoop_valid !== 0)
            $fatal(1, "Waiting store mishandled");
        @(posedge clk); @(negedge clk);
        wr_pending = '0;
        core_excl_op = '0;

        // 5. Test SCU_INV_ALL pulse
        reg_we = 1'b1; reg_addr = 8'h0C; reg_wdata = 32'd1; @(posedge clk);
        #1;
        if (scu_inv_all !== 1'b1) $fatal(1, "SCU_INV_ALL pulse missing");
        @(negedge clk); reg_we = 1'b0; @(posedge clk); #1;
        if (scu_inv_all !== 1'b0) $fatal(1, "SCU_INV_ALL did not self-clear");

        $display(" [PASS] Standalone 4-Core LegSCU Coherency IP Verified 100%%!");
        $display("   SCU_CONFIG=0x000000F3 | SnoopBcasts=%0d | ExclCommits=%0d | ExclCollisions=%0d",
                 perf_snoop_bcasts, perf_excl_commits, perf_excl_collisions);
        $finish;
    end
endmodule
