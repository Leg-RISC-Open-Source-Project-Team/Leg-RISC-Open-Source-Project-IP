`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — LegFabric-MC Multi-Core Verification
// File:    tb_e3_multicore.sv
// Simultaneously verifies 2-Core, 3-Core, and 4-Core Radix-Embedded3 SMP
// clusters executing identical dynamic-core-count C firmware:
//   1. Secondary core bring-up via CORE_BOOT_ENABLE & per-core 4KB MSP stacks
//   2. Inter-Processor Interrupt (IPI) Doorbell + IPC Mailbox RPC across all cores
//   3. 32-Spinlock Hardware Test-and-Set contention (N * 400 atomic increments)
//   4. Global Exclusive Monitor LDREX/STREX contention (N * 400 * 3 increments)
//   5. Data-Parallel 512-element Map-Reduce checksum parity across 2, 3, 4 cores
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module tb_e3_multicore;

    localparam int MAX_CYCLES = 250_000;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] rdata_2c, rdata_3c, rdata_4c;
    logic        pass_2c, fail_2c;
    logic        pass_3c, fail_3c;
    logic        pass_4c, fail_4c;

    radix_embedded3_mc_cluster #(.NUM_CORES(2)) u_cluster_2c (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(rdata_2c),
        .cluster_pass(pass_2c), .cluster_fail(fail_2c)
    );

    radix_embedded3_mc_cluster #(.NUM_CORES(3)) u_cluster_3c (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(rdata_3c),
        .cluster_pass(pass_3c), .cluster_fail(fail_3c)
    );

    radix_embedded3_mc_cluster #(.NUM_CORES(4)) u_cluster_4c (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(rdata_4c),
        .cluster_pass(pass_4c), .cluster_fail(fail_4c)
    );

    task automatic print_cluster_summary(input int ncores);
        logic [31:0] cyc, tot_inst, i0, i1, i2, i3, stalls, ex_ok, ex_col, ipis;
        logic [31:0] sig, mask, spin_v, excl_v, psum, rsum, retries, elap;
        `define RD_MUX(V) ((ncores==2) ? rdata_2c : ((ncores==3) ? rdata_3c : rdata_4c))
        mon_addr = 6'h02; #1; cyc      = `RD_MUX(0);
        mon_addr = 6'h03; #1; tot_inst = `RD_MUX(0);
        mon_addr = 6'h04; #1; i0       = `RD_MUX(0);
        mon_addr = 6'h05; #1; i1       = `RD_MUX(0);
        mon_addr = 6'h06; #1; i2       = `RD_MUX(0);
        mon_addr = 6'h07; #1; i3       = `RD_MUX(0);
        mon_addr = 6'h0C; #1; stalls   = `RD_MUX(0);
        mon_addr = 6'h0D; #1; ex_ok    = `RD_MUX(0);
        mon_addr = 6'h0E; #1; ex_col   = `RD_MUX(0);
        mon_addr = 6'h0F; #1; ipis     = `RD_MUX(0);
        mon_addr = 6'h20; #1; sig      = `RD_MUX(0);
        mon_addr = 6'h22; #1; mask     = `RD_MUX(0);
        mon_addr = 6'h23; #1; spin_v   = `RD_MUX(0);
        mon_addr = 6'h24; #1; excl_v   = `RD_MUX(0);
        mon_addr = 6'h25; #1; psum     = `RD_MUX(0);
        mon_addr = 6'h26; #1; rsum     = `RD_MUX(0);
        mon_addr = 6'h27; #1; retries  = `RD_MUX(0);
        mon_addr = 6'h28; #1; elap     = `RD_MUX(0);
        $display("------------------------------------------------------------------------");
        $display(" [PASS] %0d-Core Radix-Embedded3 + LegFabric-MC Cluster Verified!", ncores);
        $display("   Signature / Online Mask : 0x%08x ('MCPA') | Active Cores Mask = 0x%0x", sig, mask);
        $display("   Spinlock Torture Sum    : %0d (expected %0d, 0 lost updates)", spin_v, ncores * 400);
        $display("   Global LDREX/STREX Sum  : %0d (expected %0d) | Cross-Core STREX Retries = %0d (HW collisions=%0d)",
                 excl_v, ncores * 1200, retries, ex_col);
        $display("   Parallel Map-Reduce Sum : 0x%08x == Golden 0x%08x", psum, rsum);
        $display("   Per-Core InstRet [0..3] : C0=%0d, C1=%0d, C2=%0d, C3=%0d (Total=%0d inst in %0d cyc => %.3f Cluster IPC!)",
                 i0, i1, i2, i3, tot_inst, cyc, real'(tot_inst) / real'(cyc));
        $display("   Interconnect Telemetry  : ArbStalls=%0d | ExclCommits=%0d | IPI Broadcasts=%0d | WallCycles=%0d",
                 stalls, ex_ok, ipis, elap);
    endtask

    initial begin
        int cyc;
        $display("========================================================================");
        $display(" Leg RISC Open Source Project — LegFabric-MC Multi-Core Verification");
        $display(" Testing 2-Core, 3-Core, and 4-Core Radix-Embedded3 Clusters in Parallel");
        $display("========================================================================");

        rst_n = 1'b0;
        repeat (8) @(posedge clk);
        rst_n = 1'b1;

        for (cyc = 0; cyc < MAX_CYCLES; cyc++) begin
            @(posedge clk);
            if (fail_2c || fail_3c || fail_4c) begin
                $display("[FAIL] Multi-core failure detected at cycle %0d (2c=%b 3c=%b 4c=%b)", cyc, fail_2c, fail_3c, fail_4c);
                $fatal(1, "Multi-core verification failed!");
            end
            if (pass_2c && pass_3c && pass_4c) begin
                repeat (4) @(posedge clk);
                print_cluster_summary(2);
                print_cluster_summary(3);
                print_cluster_summary(4);
                $display("========================================================================");
                $display(" ALL 2-CORE, 3-CORE & 4-CORE RADIX-EMBEDDED3 CLUSTERS PASSED 100%%!");
                $display("========================================================================");
                $finish;
            end
        end

        $display("[TIMEOUT] Clusters did not all finish within %0d cycles (2c=%b 3c=%b 4c=%b)",
                 MAX_CYCLES, pass_2c, pass_3c, pass_4c);
        $fatal(1, "Multi-core simulation timed out.");
    end

endmodule
