`timescale 1ns / 1ps
module tb_radix_max0_perf_dual;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] mon_rdata;
    logic        cluster_pass, cluster_fail;

    radix_max0_perf_cluster #(.NUM_CORES(2)) u_dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .mon_addr     (mon_addr),
        .mon_rdata    (mon_rdata),
        .cluster_pass (cluster_pass),
        .cluster_fail (cluster_fail)
    );

    initial begin
        logic [31:0] cyc, tot_inst, tot_dual, i0, i1, d0, d1, dchits, snoops, bcasts, ptws;
        logic [31:0] midr, cbar, div_r, svc_cow, scucfg, irq_s, post_sn, excl_c, chk0, vfp_u;
        $display("==========================================================================");
        $display(" Leg RISC Open Source Project — Dual-Core Radix-Max0Performance (A7-Class)");
        $display(" Legv7Max Restricted Dual-Decode + Partial Dual-Issue + LegSCU/LegDIC SMP");
        $display("==========================================================================");
        repeat (8) @(posedge clk);
        rst_n = 1'b1;

        for (int c = 0; c < 120000; c++) begin
            @(posedge clk);
            if (cluster_fail) begin
                mon_addr = 6'h20; #1;
                $display("[FAIL] Dual-Core Radix-Max0Performance failed: 0x%08x at cyc=%0d", mon_rdata, c);
                $fatal(1, "Dual-Core Radix-Max0Performance failed");
            end
            if (cluster_pass) begin
                repeat (4) @(posedge clk);
                mon_addr = 6'h02; #1; cyc      = mon_rdata;
                mon_addr = 6'h03; #1; tot_inst = mon_rdata;
                mon_addr = 6'h04; #1; tot_dual = mon_rdata;
                mon_addr = 6'h05; #1; i0       = mon_rdata;
                mon_addr = 6'h06; #1; i1       = mon_rdata;
                mon_addr = 6'h07; #1; d0       = mon_rdata;
                mon_addr = 6'h08; #1; d1       = mon_rdata;
                mon_addr = 6'h09; #1; dchits   = mon_rdata;
                mon_addr = 6'h0A; #1; snoops   = mon_rdata;
                mon_addr = 6'h0B; #1; bcasts   = mon_rdata;
                mon_addr = 6'h0C; #1; ptws     = mon_rdata;
                mon_addr = 6'h21; #1; midr     = mon_rdata;
                mon_addr = 6'h22; #1; cbar     = mon_rdata;
                mon_addr = 6'h23; #1; div_r    = mon_rdata;
                mon_addr = 6'h24; #1; svc_cow  = mon_rdata;
                mon_addr = 6'h25; #1; scucfg   = mon_rdata;
                mon_addr = 6'h26; #1; irq_s    = mon_rdata;
                mon_addr = 6'h27; #1; post_sn  = mon_rdata;
                mon_addr = 6'h28; #1; excl_c   = mon_rdata;
                mon_addr = 6'h29; #1; chk0     = mon_rdata;
                mon_addr = 6'h2A; #1; vfp_u    = mon_rdata;
                $display(" [PASS] Dual-Core Radix-Max0Performance (A7-Class) SMP Verified 100%%!");
                $display("   Signature / MIDR / CBAR : 0xA702CAFE | MIDR=0x%08x | PERIPHBASE=0x%08x | SCU_CFG=0x%08x", midr, cbar, scucfg);
                $display("   Thumb-2 Interwork+DIV   : SDIV+UDIV(1000/7)=%0d (expect 284) | SVC=%0d | 4KB COW Faults=%0d", div_r, svc_cow[31:16], svc_cow[15:0]);
                $display("   LegDIC SGI & PPI #29    : SGI Pong=%0d | Total PPI#29=%0d | Post-Snoop VA=0x%08x (Snoops=%0d, D$Hits=%0d, PTW=%0d)",
                         irq_s[31:16], irq_s[15:0], post_sn, snoops, dchits, ptws);
                $display("   Dual-Core Sync & VFPv3  : LDREX/STREX=%0d/600 | KernelChk=0x%08x | VFPv3 FP32=0x%08x (1212.0f)",
                         excl_c, chk0, vfp_u);
                $display("   Partial Dual-Issue IPC  : C0=%0d inst (%0d dual), C1=%0d inst (%0d dual) | Total=%0d inst in %0d cyc => %.3f Dual-Core Cluster IPC!",
                         i0, d0, i1, d1, tot_inst, cyc, real'(tot_inst)/real'(cyc));
                $finish;
            end
        end
        $fatal(1, "Dual-Core Radix-Max0Performance timed out");
    end
endmodule
