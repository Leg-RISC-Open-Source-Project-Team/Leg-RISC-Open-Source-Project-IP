`timescale 1ns / 1ps
module tb_max0_perf_1c_sim;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic [5:0] mon_addr = 0;
    logic [31:0] mon_rdata;
    logic c_pass, c_fail;

    radix_max0_perf_cluster #(
        .NUM_CORES    (1),
        .PATENT_EPOCH (2026),
        .ENABLE_VFP   (1'b1),
        .ALLOW_HW_DIV (1'b1),
        .ROM_WORDS    (1024),
        .SRAM_WORDS   (8192),
        .ROM_HEX      ("max0_perf_1c.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .cluster_pass(c_pass), .cluster_fail(c_fail)
    );

    initial begin
        #40 rst_n = 1;
        for (int i = 0; i < 60000; i++) begin
            @(posedge clk);
            if (c_pass || c_fail) begin
                repeat(20) @(posedge clk);
                $display("[MAX0P-1C-SIM] pass=%0d fail=%0d sig=0x%08x midr=0x%08x va=0x%08x irq=0x%08x excl=%0d vfp=0x%08x t2=0x%08x inst=%0d dual=%0d cyc=%0d ptw=%0d dchit=%0d",
                    c_pass, c_fail, dut.sys_mbox[0], dut.sys_mbox[1], dut.sys_mbox[3],
                    dut.sys_mbox[4], dut.sys_mbox[5], dut.sys_mbox[6], dut.sys_mbox[7],
                    dut.total_instret, dut.total_dual_issues, dut.perf_cycles[0],
                    dut.total_ptw, dut.total_dchits);
                if (!c_pass) $fatal(1, "FAIL");
                $finish;
            end
        end
        $display("[MAX0P-1C-SIM] TIMEOUT sig=0x%08x inst=%0d", dut.sys_mbox[0], dut.total_instret);
        $fatal(1, "TIMEOUT");
    end
endmodule
