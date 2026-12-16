`timescale 1ns / 1ps
module tb_radix_embedded0;
    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] mon_rdata, gpio_out, gpio_oe;
    logic        uart_tx_valid, fw_pass, fw_fail;
    logic [7:0]  uart_tx_byte;

    // Test BOTH default v7-compatible mode (STRICT_V6M_ISA=0) and strict v6-M mode (STRICT_V6M_ISA=1)!
    logic [31:0] rdata_strict;
    logic        pass_strict, fail_strict;

    radix_embedded0_mcu_soc #(.STRICT_V6M_ISA(1'b0)) u_dut_v7compat (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .gpio_out(gpio_out), .gpio_oe(gpio_oe),
        .uart_tx_valid(uart_tx_valid), .uart_tx_byte(uart_tx_byte),
        .fw_pass(fw_pass), .fw_fail(fw_fail)
    );

    radix_embedded0_mcu_soc #(.STRICT_V6M_ISA(1'b1)) u_dut_strict_v6m (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(rdata_strict),
        .gpio_out(), .gpio_oe(), .uart_tx_valid(), .uart_tx_byte(),
        .fw_pass(pass_strict), .fw_fail(fail_strict)
    );

    initial begin
        logic [31:0] cyc, inst, irqs, cpuid, ipr, gpio_v, exc_stat, crc;
        $display("========================================================================");
        $display(" Leg RISC Open Source Project — Radix-Embedded0 (Leg v6 M0) Verification");
        $display("========================================================================");
        repeat (6) @(posedge clk);
        rst_n = 1'b1;

        for (int c = 0; c < 60000; c++) begin
            @(posedge clk);
            if (fw_fail || fail_strict) begin
                mon_addr = 6'h20; #1;
                $display("[FAIL] Radix-Embedded0 failed: v7compat=0x%08x strict=0x%08x", mon_rdata, rdata_strict);
                $fatal(1, "Radix-Embedded0 failed");
            end
            if (fw_pass && pass_strict) begin
                repeat (4) @(posedge clk);
                mon_addr = 6'h03; #1; cyc      = mon_rdata;
                mon_addr = 6'h04; #1; inst     = mon_rdata;
                mon_addr = 6'h05; #1; irqs     = mon_rdata;
                mon_addr = 6'h21; #1; cpuid    = mon_rdata;
                mon_addr = 6'h22; #1; ipr      = mon_rdata;
                mon_addr = 6'h23; #1; gpio_v   = mon_rdata;
                mon_addr = 6'h24; #1; exc_stat = mon_rdata;
                mon_addr = 6'h25; #1; crc      = mon_rdata;
                $display(" [PASS] Radix-Embedded0 Verified (Both v7-Compat & Strict v6-M Modes)!");
                $display("   Signature / CPUID     : 0xE600CAFE | CPUID = 0x%08x", cpuid);
                $display("   2-bit NVIC IPR Probe  : 0x%08x (expected 0xC0C0C0C0)", ipr);
                $display("   GPIO + Nested Preempt : GPIO=0x%08x | SVC/SysTick/PendSV/NestedIRQ0=0x%08x", gpio_v, exc_stat);
                $display("   IEEE CRC32 Checksum   : 0x%08x (expected 0xCBF43926)", crc);
                $display("   Throughput            : %0d inst / %0d cyc = %.3f IPC (%0d exceptions)",
                         inst, cyc, real'(inst)/real'(cyc), irqs);
                $finish;
            end
        end
        $fatal(1, "Radix-Embedded0 simulation timed out");
    end
endmodule
