`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-7
// File:    tb_max9.sv
// Standalone Self-Checking Testbench for Legv7Max ("Radix-Max9")
// Verifies 2-Wide OoO Tomasulo/ROB, McFarling gshare+BTB, VFPv3-D16 FP32,
// Gen-1 SMC Monitor Mode, 2-Level VMSAv7 MMU/PTW, and Patent-Quarantine Trap.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module tb_max9;

    localparam int    PATENT_EPOCH = 2026;
    localparam int    MAX_CYCLES   = 30000;
    localparam string DEFAULT_HEX  = "sw/baremetal/max9_rom.hex";

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        ext_irq = 1'b0;
    logic        ext_fiq = 1'b0;
    logic [3:0]  mon_addr = 4'h0;
    logic [31:0] mon_rdata;

    logic [31:0] mbox0, mbox1;
    logic [31:0] bench_cycles, bench_instret;
    logic [31:0] total_cycles, total_instret;
    logic [31:0] total_dual_retires, total_ooo_execs, total_bp_hits, tlb_walks;
    logic        core_pass;

    // 100 MHz System Clock (10 ns period)
    always #5 clk = ~clk;

    max9_soc #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .MEM_WORDS    (1536),
        .L1PT_WORDS   (64),
        .HEX_FILE     (DEFAULT_HEX)
    ) u_dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .ext_irq            (ext_irq),
        .ext_fiq            (ext_fiq),
        .mon_addr           (mon_addr),
        .mon_rdata          (mon_rdata),
        .mbox0              (mbox0),
        .mbox1              (mbox1),
        .bench_cycles       (bench_cycles),
        .bench_instret      (bench_instret),
        .total_cycles       (total_cycles),
        .total_instret      (total_instret),
        .total_dual_retires (total_dual_retires),
        .total_ooo_execs    (total_ooo_execs),
        .total_bp_hits      (total_bp_hits),
        .tlb_walks          (tlb_walks),
        .core_pass          (core_pass)
    );

    initial begin
        int  cyc;
        real kernel_ipc;
        real e2e_ipc;
        logic [31:0] s1_val, s2_val, dfar_val;

        $display("========================================================================");
        $display(" Leg RISC ISA Open Source Project — Leg v7");
        $display(" Standalone Verification: Radix-Max9 2-Wide OoO Application Core (Leg2026-7)");
        $display(" Patent Baseline Epoch  : %0d", PATENT_EPOCH);
        $display(" Firmware Image         : %s", DEFAULT_HEX);
        $display("========================================================================");

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        for (cyc = 0; cyc < MAX_CYCLES; cyc++) begin
            @(posedge clk);

            if (mbox0 == 32'hA909_DEAD) begin
                $display("[FAIL] Radix-Max9 wrote failure signature 0x%08x at cycle %0d!", mbox0, cyc);
                $fatal(1, "Radix-Max9 self-test firmware failed.");
            end

            if (core_pass) begin
                repeat (2) @(posedge clk);
                mon_addr = 4'h8; #1; s1_val   = mon_rdata;
                mon_addr = 4'h9; #1; s2_val   = mon_rdata;
                mon_addr = 4'hE; #1; dfar_val = mon_rdata;
                kernel_ipc = (bench_cycles != 0) ? (real'(bench_instret) / real'(bench_cycles)) : 0.0;
                e2e_ipc    = (total_cycles != 0) ? (real'(total_instret) / real'(total_cycles)) : 0.0;

                $display("------------------------------------------------------------------------");
                $display(" [PASS] Radix-Max9 All 2-Wide OoO, VFPv3, VMSAv7 MMU & Patent-Gate Checks Passed!");
                $display("   Mailbox 0 (VA->PA Sig) : 0x%08x (expected 0xA909CAFE)", mbox0);
                $display("   Mailbox 1 (4KB Page)   : 0x%08x (expected 0xABCD1234)", mbox1);
                $display("   VFPv3-D16 FP32 S1 / S2 : S1=0x%08x (5.625f), S2=0x%08x (3.75f)", s1_val, s2_val);
                $display("   2-Wide ROB Dual Retires: %0d pairs | Out-of-Order Execs: %0d", total_dual_retires, total_ooo_execs);
                $display("   gshare+BTB Hits / PTWs : %0d branch hits | %0d 2-level VMSAv7 PTWs (RO DFAR=0x%08x)",
                         total_bp_hits, tlb_walks, dfar_val);
                $display("   Kernel Window IPC      : %0.3f IPC (%0d inst / %0d cyc, Peak 2.000)",
                         kernel_ipc, bench_instret, bench_cycles);
                $display("   End-to-End System IPC  : %0.3f IPC (%0d inst / %0d cyc)",
                         e2e_ipc, total_instret, total_cycles);
                $display("------------------------------------------------------------------------");
                $finish;
            end
        end

        mon_addr = 4'hF; #1;
        $display("[TIMEOUT] Radix-Max9 did not complete within %0d cycles! Last PC=0x%08x, mbox0=0x%08x, mbox1=0x%08x",
                 MAX_CYCLES, mon_rdata, mbox0, mbox1);
        $fatal(1, "Radix-Max9 simulation timed out.");
    end

endmodule
