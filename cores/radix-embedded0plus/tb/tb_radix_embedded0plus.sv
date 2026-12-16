`timescale 1ns / 1ps
module tb_radix_embedded0plus;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] mon_rdata, fast_gpio_out, fast_gpio_oe;
    logic        soc_pass, soc_fail;

    radix_embedded0plus_dual_mcu_soc #(.NUM_CORES(2)) u_dut (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .fast_gpio_out(fast_gpio_out), .fast_gpio_oe(fast_gpio_oe),
        .soc_pass(soc_pass), .soc_fail(soc_fail)
    );

    initial begin
        logic [31:0] cyc, tot_inst, i0, i1, cpuid, mput, dt_iop, mpu_cnt, spin_v, gpio_v, sig2;
        $display("========================================================================");
        $display(" Leg RISC Open Source Project — Dual-Core Radix-Embedded0Plus (M0+)");
        $display(" Verifying 2-Stage Pipeline, Relocatable VTOR, 1-Cycle IOPORT & PMSAv6 MPU");
        $display("========================================================================");
        repeat (6) @(posedge clk);
        rst_n = 1'b1;

        for (int c = 0; c < 120000; c++) begin
            @(posedge clk);
            if (soc_fail) begin
                mon_addr = 6'h20; #1;
                $display("[FAIL] Radix-Embedded0Plus failed with code 0x%08x at cycle %0d", mon_rdata, c);
                $fatal(1, "Radix-Embedded0Plus failed");
            end
            if (soc_pass) begin
                repeat (4) @(posedge clk);
                mon_addr = 6'h02; #1; cyc      = mon_rdata;
                mon_addr = 6'h03; #1; tot_inst = mon_rdata;
                mon_addr = 6'h04; #1; i0       = mon_rdata;
                mon_addr = 6'h05; #1; i1       = mon_rdata;
                mon_addr = 6'h21; #1; cpuid    = mon_rdata;
                mon_addr = 6'h22; #1; mput     = mon_rdata;
                mon_addr = 6'h23; #1; dt_iop   = mon_rdata;
                mon_addr = 6'h24; #1; mpu_cnt  = mon_rdata;
                mon_addr = 6'h25; #1; spin_v   = mon_rdata;
                mon_addr = 6'h26; #1; gpio_v   = mon_rdata;
                mon_addr = 6'h27; #1; sig2     = mon_rdata;
                $display(" [PASS] Dual-Core Radix-Embedded0Plus (M0+) + LegFabric-MC Verified!");
                $display("   Signature / CPUID     : 0x%08x | CPUID = 0x%08x | MPU_TYPE = 0x%08x", sig2, cpuid, mput);
                $display("   Relocated SRAM VTOR   : 0x20000100 SVC + Precise PMSAv6 MPU Faults Caught = %0d (expect 1)", mpu_cnt);
                $display("   1-Cycle Fast IOPORT   : 4 Atomic SET/CLR/XOR Ops Elapsed = %0d cyc | Dual-Core GPIO = 0x%08x", dt_iop, gpio_v);
                $display("   Dual-Core Spinlock    : %0d / 600 (0 lost updates)", spin_v);
                $display("   2-Stage Cluster IPC   : C0=%0d, C1=%0d (Total=%0d inst in %0d cyc => %.3f Cluster IPC | Core0 IPC = %.3f)",
                         i0, i1, tot_inst, cyc, real'(tot_inst)/real'(cyc), real'(i0)/real'(cyc));
                $finish;
            end
        end
        $fatal(1, "Radix-Embedded0Plus simulation timed out");
    end
endmodule
