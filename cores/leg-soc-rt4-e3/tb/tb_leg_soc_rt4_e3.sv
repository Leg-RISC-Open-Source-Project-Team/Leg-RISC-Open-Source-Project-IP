`timescale 1ns / 1ps
module tb_leg_soc_rt4_e3;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic [4:0] mon_addr = 0;
    logic [31:0] mon_rdata;
    logic soc_pass, soc_fail;

    leg_soc_rt4_e3 #(
        .PATENT_EPOCH (2026),
        .RT4_HEX      ("sw/rt4_realtime_fw.hex"),
        .E3_HEX       ("sw/e3_housekeeping_fw.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .soc_pass(soc_pass), .soc_fail(soc_fail)
    );

    initial begin
        #40 rst_n = 1;
        for (int i = 0; i < 80000; i++) begin
            @(posedge clk);
            if (soc_pass || soc_fail) begin
                repeat(20) @(posedge clk);
                $display("================================================================");
                $display("[LEG-SOC-RT4-E3] PASS=%0d FAIL=%0d SIG=0x%08x", soc_pass, soc_fail, dut.sys_mbox[0]);
                $display("  RT4 Frames(FIQ)=%0d  FIQ Lat Min=%0d cyc  Max=%0d cyc", dut.sys_mbox[1], dut.sys_mbox[2], dut.sys_mbox[3]);
                $display("  E3  RX OK=%0d  RX ERR=%0d  Shared HW Spinlocks=%0d/128", dut.sys_mbox[4], dut.sys_mbox[5], dut.sys_mbox[6]);
                $display("  Cycles=%0d  RT4 Inst=%0d (Dual=%0d)  E3 Inst=%0d", dut.global_cyc, dut.rt4_inst, dut.rt4_dual, dut.e3_inst);
                $display("================================================================");
                if (!soc_pass) $fatal(1, "RT4+E3 AMP SOC FAILED");
                $finish;
            end
        end
        $display("[LEG-SOC-RT4-E3] TIMEOUT sig=0x%08x rt4_inst=%0d e3_inst=%0d fiq=%0d irq=%0d lock=%0d",
            dut.sys_mbox[0], dut.rt4_inst, dut.e3_inst, dut.fiq_cnt, dut.irq_cnt, dut.shm_ram[6]);
        $fatal(1, "TIMEOUT");
    end
endmodule
