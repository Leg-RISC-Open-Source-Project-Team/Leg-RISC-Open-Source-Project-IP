`timescale 1ns / 1ps
module tb_leg_soc_biglittle;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic [5:0]  mon_addr = 0;
    logic [31:0] mon_rdata;
    logic c_pass, c_fail;

    leg_soc_biglittle #(
        .PATENT_EPOCH (2026),
        .ROM_HEX      ("sw/leg_rv_het_sched.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .cluster_pass(c_pass), .cluster_fail(c_fail)
    );

    initial begin
        #40 rst_n = 1;
        for (int i = 0; i < 80000; i++) begin
            @(posedge clk);
            if (c_pass || c_fail) begin
                repeat(20) @(posedge clk);
                $display("======================================================================");
                $display("[LEG-BIGLITTLE-1P1] PASS=%0d FAIL=%0d SIG=0x%08x", c_pass, c_fail, dut.sys_mbox[0]);
                $display("  Exp1 Live Hot-Migration (taskset 0<->1): CRC_OK=%0d Hops=%0d",
                    dut.sys_mbox[3][31:16], dut.sys_mbox[3][15:0]);
                $display("       Big(Core0) = %0d cyc  vs  Little(Core1) = %0d cyc  (Speedup = %0.2fx!)",
                    dut.sys_mbox[1], dut.sys_mbox[2],
                    (dut.sys_mbox[1] > 0) ? (real'(dut.sys_mbox[2]) / real'(dut.sys_mbox[1])) : 0.0);
                $display("  Exp2 RV-Style Capacity Auto-Sched (1024 vs 600): Heavy->CPU%0d  Light->CPU%0d",
                    dut.sys_mbox[4][31:16], dut.sys_mbox[4][15:0]);
                $display("  Exp3 Cross-Core LDREX/STREX = %0d/400  LegSCU Snoops = %0d  SGIs = %0d/%0d",
                    dut.sys_mbox[5], dut.sys_mbox[6], dut.sys_mbox[7][31:16], dut.sys_mbox[7][15:0]);
                $display("  Core0(Big)   Inst=%0d Dual=%0d  |  Core1(Little) Inst=%0d Dual=%0d",
                    dut.perf_inst[0], dut.perf_dual[0], dut.perf_inst[1], dut.perf_dual[1]);
                $display("======================================================================");
                if (!c_pass) $fatal(1, "BIG.LITTLE 1+1 FAILED");
                $finish;
            end
        end
        $display("[LEG-BIGLITTLE-1P1] TIMEOUT sig=0x%08x m1=%0d m2=%0d m3=0x%08x m5=%0d",
            dut.sys_mbox[0], dut.sys_mbox[1], dut.sys_mbox[2], dut.sys_mbox[3], dut.sys_mbox[5]);
        $fatal(1, "TIMEOUT");
    end
endmodule
