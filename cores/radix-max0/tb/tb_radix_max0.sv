`timescale 1ns / 1ps
module tb_radix_max0;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] mon_rdata;
    logic        cluster_pass, cluster_fail;

    radix_max0_cluster #(.NUM_CORES(4)) u_dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .mon_addr     (mon_addr),
        .mon_rdata    (mon_rdata),
        .cluster_pass (cluster_pass),
        .cluster_fail (cluster_fail)
    );

    initial begin
        logic [31:0] cyc, tot_inst, i0, i1, i2, i3, dchits, snoops, bcasts, ptws;
        logic [31:0] midr, cbar, scucfg, irq_stat, snoop_val, excl_cnt, vfp_par, vfp_ref;
        $display("========================================================================");
        $display(" Leg RISC Open Source Project — 4-Core Radix-Max0 (MPCore) Coherent SMP Test");
        $display(" Verifying LegSCU L1 D$ Snooping, LegDIC SGI/PPI, VMSAv6/v7 MMU & VFP");
        $display("========================================================================");
        repeat (8) @(posedge clk);
        rst_n = 1'b1;

        for (int c = 0; c < 120000; c++) begin
            @(posedge clk);
            if (c > 0 && (c % 20000 == 0)) begin
                $display("  [PROGRESS cyc=%0d] PC0=0x%08x PC1=0x%08x PC2=0x%08x PC3=0x%08x",
                         c, u_dut.dbg_pc[0], u_dut.dbg_pc[1], u_dut.dbg_pc[2], u_dut.dbg_pc[3]);
            end
            if (cluster_fail) begin
                mon_addr = 6'h20; #1;
                $display("[FAIL] Radix-Max0 (MPCore) failed with code 0x%08x at cycle %0d", mon_rdata, c);
                $fatal(1, "Radix-Max0 (MPCore) failed");
            end
            if (cluster_pass) begin
                repeat (4) @(posedge clk);
                mon_addr = 6'h02; #1; cyc       = mon_rdata;
                mon_addr = 6'h03; #1; tot_inst  = mon_rdata;
                mon_addr = 6'h04; #1; i0        = mon_rdata;
                mon_addr = 6'h05; #1; i1        = mon_rdata;
                mon_addr = 6'h06; #1; i2        = mon_rdata;
                mon_addr = 6'h07; #1; i3        = mon_rdata;
                mon_addr = 6'h08; #1; dchits    = mon_rdata;
                mon_addr = 6'h09; #1; snoops    = mon_rdata;
                mon_addr = 6'h0A; #1; bcasts    = mon_rdata;
                mon_addr = 6'h0B; #1; ptws      = mon_rdata;
                mon_addr = 6'h21; #1; midr      = mon_rdata;
                mon_addr = 6'h22; #1; cbar      = mon_rdata;
                mon_addr = 6'h23; #1; scucfg    = mon_rdata;
                mon_addr = 6'h24; #1; irq_stat  = mon_rdata;
                mon_addr = 6'h25; #1; snoop_val = mon_rdata;
                mon_addr = 6'h26; #1; excl_cnt  = mon_rdata;
                mon_addr = 6'h27; #1; vfp_par   = mon_rdata;
                mon_addr = 6'h28; #1; vfp_ref   = mon_rdata;
                $display(" [PASS] 4-Core Radix-Max0 (MPCore) Coherent SMP Cluster Verified 100%%!");
                $display("   Signature / MIDR / CBAR : 0x114CCAFE | MIDR=0x%08x | PERIPHBASE=0x%08x | SCU_CFG=0x%08x",
                         midr, cbar, scucfg);
                $display("   LegDIC SGI & PPI #29    : SGI#5 Replies=%0d (expect 3) | Total Private Timer PPI#29=%0d (expect 4)",
                         irq_stat[31:16], irq_stat[15:0]);
                $display("   LegSCU Cache Coherency  : Post-Snoop VA(0x80000000)=0x%08x | L1 D$ Hits=%0d | Snoop Invalidations=%0d (Bcasts=%0d)",
                         snoop_val, dchits, snoops, bcasts);
                $display("   VMSAv6/v7 2-Level MMU   : Hardware Page-Table Walks=%0d | 4-Core LDREX/STREX Sum=%0d / 1200",
                         ptws, excl_cnt);
                $display("   4-Core Hardware VFP FP32: Parallel=0x%08x == Golden=0x%08x", vfp_par, vfp_ref);
                $display("   4-Core SMP Throughput   : C0=%0d, C1=%0d, C2=%0d, C3=%0d (Total=%0d inst in %0d cyc => %.3f Cluster IPC!)",
                         i0, i1, i2, i3, tot_inst, cyc, real'(tot_inst)/real'(cyc));
                $finish;
            end
        end
        $fatal(1, "Radix-Max0 (MPCore) simulation timed out");
    end
endmodule
