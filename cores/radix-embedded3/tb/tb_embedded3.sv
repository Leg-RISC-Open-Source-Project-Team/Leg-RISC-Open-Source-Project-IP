`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-1
// File:    tb_embedded3.sv
// Standalone Self-Checking Testbench for Legv7Embedded ("Radix-Embedded3")
// Automatically monitors Result Mailbox signatures & hardware IPC counters.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module tb_embedded3;

    localparam int    PATENT_EPOCH = 2026;
    localparam int    MAX_CYCLES   = 20000;
    localparam string DEFAULT_HEX  = "sw/baremetal/embedded3_rom.hex";

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic [7:0]  ext_irq = 8'h00;
    logic [3:0]  mon_addr = 4'h0;
    logic [31:0] mon_rdata;

    logic [31:0] mbox0, mbox1;
    logic [31:0] bench_cycles, bench_instret;
    logic [31:0] total_cycles, total_instret;
    logic [31:0] irq_count;
    logic        core_pass;

    // 100 MHz System Clock (10 ns period)
    always #5 clk = ~clk;

    embedded3_soc #(
        .PATENT_EPOCH  (PATENT_EPOCH),
        .MEM_WORDS     (512),
        .SEPARATE_DMEM (1'b0),
        .HEX_FILE      (DEFAULT_HEX)
    ) u_dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .ext_irq       (ext_irq),
        .mon_addr      (mon_addr),
        .mon_rdata     (mon_rdata),
        .mbox0         (mbox0),
        .mbox1         (mbox1),
        .bench_cycles  (bench_cycles),
        .bench_instret (bench_instret),
        .total_cycles  (total_cycles),
        .total_instret (total_instret),
        .irq_count     (irq_count),
        .core_pass     (core_pass)
    );

    initial begin
        int  cyc;
        real kernel_ipc;
        real e2e_ipc;

        $display("========================================================================");
        $display(" Leg RISC ISA Open Source Project — Leg v7");
        $display(" Standalone Verification: Radix-Embedded3 Core (Release Leg2026-4)");
        $display(" Patent Baseline Epoch  : %0d", PATENT_EPOCH);
        $display(" Firmware Image         : %s", DEFAULT_HEX);
        $display("========================================================================");

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        for (cyc = 0; cyc < MAX_CYCLES; cyc++) begin
            @(posedge clk);

            if (mbox0 == 32'hE303_DEAD) begin
                $display("[FAIL] Radix-Embedded3 wrote failure signature 0x%08x at cycle %0d!", mbox0, cyc);
                $fatal(1, "Radix-Embedded3 self-test firmware failed.");
            end

            if (core_pass) begin
                repeat (2) @(posedge clk);
                kernel_ipc = (bench_cycles  != 0) ? (real'(bench_instret) / real'(bench_cycles))  : 0.0;
                e2e_ipc    = (total_cycles  != 0) ? (real'(total_instret) / real'(total_cycles))  : 0.0;

                $display("------------------------------------------------------------------------");
                $display(" [PASS] Radix-Embedded3 All Architectural & Patent-Gate Checks Passed!");
                $display("   Mailbox 0 (Signature)  : 0x%08x (expected 0xE303CAFE)", mbox0);
                $display("   Mailbox 1 (Compute)    : 0x%08x (expected 0x00190380)", mbox1);
                $display("   Exceptions Handled     : %0d (HardFault Patent-Gate + Live SysTick)", irq_count);
                $display("   Kernel Window IPC      : %0.3f IPC (%0d inst / %0d cyc, Peak 1.000)",
                         kernel_ipc, bench_instret, bench_cycles);
                $display("   End-to-End System IPC  : %0.3f IPC (%0d inst / %0d cyc)",
                         e2e_ipc, total_instret, total_cycles);
                $display("------------------------------------------------------------------------");
                $finish;
            end
        end

        mon_addr = 4'h8; #1;
        $display("[TIMEOUT] Radix-Embedded3 did not complete within %0d cycles! Last PC=0x%08x, mbox0=0x%08x, mbox1=0x%08x",
                 MAX_CYCLES, mon_rdata, mbox0, mbox1);
        $fatal(1, "Radix-Embedded3 simulation timed out.");
    end

endmodule
