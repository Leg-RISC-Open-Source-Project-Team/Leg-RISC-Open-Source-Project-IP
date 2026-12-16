`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-7
// File:    tb_rt4.sv
// Standalone Self-Checking Testbench for Legv7Realtime ("Radix-RT4")
// Monitors Dual-Issue Superscalar IPC, Banked FIQ, and 8-Region PMSAv7 MPU.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module tb_rt4;

    localparam int    PATENT_EPOCH = 2026;
    localparam int    MAX_CYCLES   = 20000;
    localparam string DEFAULT_HEX  = "sw/baremetal/rt4_rom.hex";

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        ext_fiq_in = 1'b0;
    logic        ext_irq_in = 1'b0;
    logic [3:0]  mon_addr = 4'h0;
    logic [31:0] mon_rdata;

    logic [31:0] mbox0;
    logic [31:0] bench_cycles, bench_instret;
    logic [31:0] total_cycles, total_instret;
    logic [31:0] total_dual_issues, mpu_aborts;
    logic        core_pass;

    // 100 MHz System Clock (10 ns period)
    always #5 clk = ~clk;

    rt4_soc #(
        .PATENT_EPOCH  (PATENT_EPOCH),
        .TCM_WORDS     (512),
        .SEPARATE_DTCM (1'b0),
        .HEX_FILE      (DEFAULT_HEX)
    ) u_dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .ext_fiq_in        (ext_fiq_in),
        .ext_irq_in        (ext_irq_in),
        .mon_addr          (mon_addr),
        .mon_rdata         (mon_rdata),
        .mbox0             (mbox0),
        .bench_cycles      (bench_cycles),
        .bench_instret     (bench_instret),
        .total_cycles      (total_cycles),
        .total_instret     (total_instret),
        .total_dual_issues (total_dual_issues),
        .mpu_aborts        (mpu_aborts),
        .core_pass         (core_pass)
    );

    initial begin
        int  cyc;
        real kernel_ipc;
        real e2e_ipc;
        logic [31:0] dfar_val, dfsr_val;

        $display("========================================================================");
        $display(" Leg RISC ISA Open Source Project — Leg v7");
        $display(" Standalone Verification: Radix-RT4 Dual-Issue Real-Time Core (Leg2026-7)");
        $display(" Patent Baseline Epoch  : %0d", PATENT_EPOCH);
        $display(" Firmware Image         : %s", DEFAULT_HEX);
        $display("========================================================================");

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        for (cyc = 0; cyc < MAX_CYCLES; cyc++) begin
            @(posedge clk);

            if (mbox0 == 32'hA704_DEAD) begin
                $display("[FAIL] Radix-RT4 wrote failure signature 0x%08x at cycle %0d!", mbox0, cyc);
                $fatal(1, "Radix-RT4 self-test firmware failed.");
            end

            if (core_pass) begin
                repeat (2) @(posedge clk);
                mon_addr = 4'h9; #1; dfar_val = mon_rdata;
                mon_addr = 4'hA; #1; dfsr_val = mon_rdata;
                kernel_ipc = (bench_cycles != 0) ? (real'(bench_instret) / real'(bench_cycles)) : 0.0;
                e2e_ipc    = (total_cycles != 0) ? (real'(total_instret) / real'(total_cycles)) : 0.0;

                $display("------------------------------------------------------------------------");
                $display(" [PASS] Radix-RT4 All Superscalar, FIQ & PMSAv7 MPU Checks Passed!");
                $display("   Mailbox 0 (Signature)  : 0x%08x (expected 0xA704CAFE)", mbox0);
                $display("   Dual-Issued Pairs      : %0d pairs committed concurrently", total_dual_issues);
                $display("   PMSAv7 MPU Data Aborts : %0d (DFAR=0x%08x, DFSR=0x%08x)", mpu_aborts, dfar_val, dfsr_val);
                $display("   Kernel Window IPC      : %0.3f IPC (%0d inst / %0d cyc, Peak 2.000)",
                         kernel_ipc, bench_instret, bench_cycles);
                $display("   End-to-End System IPC  : %0.3f IPC (%0d inst / %0d cyc)",
                         e2e_ipc, total_instret, total_cycles);
                $display("------------------------------------------------------------------------");
                $finish;
            end
        end

        mon_addr = 4'hB; #1;
        $display("[TIMEOUT] Radix-RT4 did not complete within %0d cycles! Last PC=0x%08x, mbox0=0x%08x, dual=%0d",
                 MAX_CYCLES, mon_rdata, mbox0, total_dual_issues);
        $fatal(1, "Radix-RT4 simulation timed out.");
    end

endmodule
