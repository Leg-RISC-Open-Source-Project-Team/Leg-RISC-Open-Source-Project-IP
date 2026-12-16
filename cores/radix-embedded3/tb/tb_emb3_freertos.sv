`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg v7
// Release: Leg2026-4
// File:    tb_emb3_freertos.sv
// Self-Checking Testbench running unmodified FreeRTOS V11.1.0 (GCC/ARM_CM3)
// on Radix-Embedded3 MCU SoC (3 tasks + 3-level nested IRQ0/IRQ1/PendSV/SysTick)
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////
module tb_emb3_freertos;
    localparam string FW_EVEN      = "sw/freertos_demo/fw_even.hex";
    localparam string FW_ODD       = "sw/freertos_demo/fw_odd.hex";
    localparam int    MAX_CYCLES   = 3_000_000;
    localparam int    AFTER_PASS   = 200_000;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [5:0]  mon_addr = 6'd0;
    logic [31:0] mon_rdata;
    logic        fw_pass, fw_fail, fw_running;

    embedded3_mcu_soc #(
        .ROM_EVEN_HEX(FW_EVEN),
        .ROM_ODD_HEX (FW_ODD)
    ) dut (
        .clk(clk), .rst_n(rst_n), .mon_addr(mon_addr), .mon_rdata(mon_rdata),
        .fw_pass(fw_pass), .fw_fail(fw_fail), .fw_running(fw_running)
    );

    int unsigned cyc = 0, pass_cyc = 0, max_nest = 0;
    int unsigned exc_entries [0:31];
    logic [31:0] prev_act = 32'd0;

    function automatic int unsigned popc(input logic [31:0] v);
        int unsigned n = 0;
        for (int i = 0; i < 32; i++) n += v[i];
        return n;
    endfunction

    always @(posedge clk) if (rst_n) begin
        logic [31:0] act;
        cyc++;
        act = dut.u_core.exc_active;
        if (popc(act) > max_nest) max_nest = popc(act);
        for (int i = 0; i < 32; i++) if (act[i] && !prev_act[i]) exc_entries[i]++;
        prev_act = act;
    end

    logic [31:0] m [0:31];
    logic [31:0] core_pc;
    always @(posedge clk) begin
        for (int i = 0; i < 32; i++) m[i] <= dut.mbox[i];
        core_pc <= dut.u_core.pc;
    end

    task automatic dump(input int tag);
        $display("[%0d] cyc=%0d sig=%08h A=%0d B=%0d C=%0d tick=%0d tx=%0d rx=%0d txcrc=%08h rxcrc=%08h err=%0d",
                 tag, cyc, m[0], m[1], m[2], m[3], m[4],
                 m[5], m[17], m[6], m[7], m[8]);
        $display("        irq1=%0d irq1_nested=%0d irq1_in_basepri=%0d isr0_nested=%0d tickviol=%0d txfail=%0d switchAB=%0d idle=%0d",
                 m[10], m[11], m[12], m[25], m[9], m[14], m[22], m[24]);
        $display("        hwm(min/A/B/C/idle)=%0d/%0d/%0d/%0d/%0d prio_readback=%02h checks=%04h failinfo=%08h pc=%08h",
                 m[13], m[18], m[19], m[20], m[21], m[23][7:0],
                 m[26], m[15], core_pc);
    endtask

    initial begin
        for (int i = 0; i < 32; i++) exc_entries[i] = 0;
        repeat (8) @(posedge clk);
        rst_n = 1'b1;
        $display("=== Radix-Embedded3 + unmodified FreeRTOS V11.1.0 (GCC/ARM_CM3) ===");
        while (cyc < MAX_CYCLES && !fw_pass && !fw_fail) begin
            @(posedge clk);
            if (cyc % 400_000 == 0) dump(0);
        end
        repeat (2) @(posedge clk);
        if (fw_pass) begin
            pass_cyc = cyc;
            dump(1);
            repeat (AFTER_PASS) @(posedge clk);
            dump(2);
        end else begin
            dump(fw_fail ? 9 : 8);
        end
        $display("exception entries: SVC=%0d PendSV=%0d SysTick=%0d IRQ0=%0d IRQ1=%0d HardFault=%0d | max nesting depth=%0d",
                 exc_entries[11], exc_entries[14], exc_entries[15], exc_entries[16], exc_entries[17], exc_entries[3], max_nest);
        $display("instret=%0d cycles=%0d IPC=%.3f", dut.u_core.perf_instret, dut.u_core.perf_cycles,
                 real'(dut.u_core.perf_instret) / real'(dut.u_core.perf_cycles));
        if (fw_pass && m[0] == 32'h5041_5353 && m[26] == 32'h0000_3FFF) begin
            $display("RESULT: FREERTOS PASS (pass at cycle %0d, still PASS at %0d)", pass_cyc, cyc);
            $finish;
        end else begin
            $display("RESULT: FREERTOS FAIL");
            $fatal(1, "Radix-Embedded3 FreeRTOS verification failed.");
        end
    end
endmodule
