`timescale 1ns / 1ps
module tb_leg_soc_biglittle_full;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic [5:0]  mon_addr = 0;
    logic [31:0] mon_rdata;
    logic c_pass, c_fail;

    leg_soc_biglittle_4c #(
        .NUM_BIG      (2),
        .NUM_LITTLE   (2),
        .PATENT_EPOCH (2026),
        .ENABLE_VFP   (1'b1),
        .ALLOW_HW_DIV (1'b1),
        .ROM_HEX      ("sw/leg_rv_het_sched_full.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .cluster_pass(c_pass), .cluster_fail(c_fail)
    );

    initial begin
        #40 rst_n = 1;
        for (int i = 0; i < 120000; i++) begin
            @(posedge clk);
            if (c_pass || c_fail) begin
                repeat(20) @(posedge clk);
                $display("==========================================================================");
                $display("[LEG-BIGLITTLE-2B2L-FULL] PASS=%0d FAIL=%0d SIG=0x%08x FLAGS=0x%03x INT=%08x/%08x FP=%08x/%08x",
                    c_pass, c_fail, dut.sys_mbox[0], dut.sys_mbox[9], dut.sys_mbox[10], dut.sys_mbox[11], dut.sys_mbox[3], dut.sys_mbox[12]);
                $display("  Exp1 Live Int+VFPv3 Hot-Migration (Big0<->Little2, 6 hops):");
                $display("       Big0 = %0d cyc  vs  Little2 = %0d cyc  (Speedup = %0.2fx!)  VFP=0x%08x",
                    dut.sys_mbox[1], dut.sys_mbox[2],
                    (dut.sys_mbox[1] > 0) ? (real'(dut.sys_mbox[2]) / real'(dut.sys_mbox[1])) : 0.0,
                    dut.sys_mbox[3]);
                $display("  Exp2 4-Core RV Capacity Auto-Sched (1024/1024/600/600): map=0x%08x", dut.sys_mbox[4]);
                $display("  Exp3 2-Level VMSAv7 4KB COW Fault + TLBIMVA: cow_info=0x%08x (PTWs=%0d)",
                    dut.sys_mbox[5], dut.perf_ptw[0]+dut.perf_ptw[1]+dut.perf_ptw[2]+dut.perf_ptw[3]);
                $display("  Exp4 4-Core LDREX/STREX = %0d/800 | LegSCU Snoops = %0d | PPI#29 Ticks = %0d",
                    dut.sys_mbox[6], dut.sys_mbox[7], dut.sys_mbox[8]);
                $display("  Big0/1 Inst=%0d/%0d (Dual=%0d/%0d) | Little2/3 Inst=%0d/%0d (Dual=%0d/%0d)",
                    dut.perf_inst[0], dut.perf_inst[1], dut.perf_dual[0], dut.perf_dual[1],
                    dut.perf_inst[2], dut.perf_inst[3], dut.perf_dual[2], dut.perf_dual[3]);
                $display("  4-Core Full-Boot Cluster IPC = %0.3f",
                    real'(dut.perf_inst[0]+dut.perf_inst[1]+dut.perf_inst[2]+dut.perf_inst[3]) / real'(dut.perf_cyc[0]));
                $display("==========================================================================");
                if (!c_pass) $fatal(1, "2B+2L FULL-STRENGTH BIG.LITTLE FAILED");
                $finish;
            end
        end
        $display("[LEG-BIGLITTLE-2B2L-FULL] TIMEOUT sig=0x%08x p0=%0d p1=%0d p2=%0d p3=%0d",
            dut.sys_mbox[0], dut.perf_inst[0], dut.perf_inst[1], dut.perf_inst[2], dut.perf_inst[3]);
        $fatal(1, "TIMEOUT");
    end
endmodule
