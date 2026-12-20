`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module tb_bp_tagescl;
    import leg_bp_pkg::*;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [31:0] pc0, pc1, upd0_pc, upd1_pc;
    bp_lookup_t  pred0, pred1, upd0_key, upd1_key;
    logic        upd0_valid, upd1_valid, upd0_taken, upd1_taken;
    logic        ras_push0, ras_push0_t, ras_push1, ras_push1_t, ras_pop0, ras_pop1, ras_flush;
    logic [31:0] ras_push0_pc, ras_push1_pc;
    logic        arch_ras_push0, arch_ras_push0_t, arch_ras_pop0, arch_ras_push1, arch_ras_push1_t;
    logic [31:0] arch_ras_push0_pc, arch_ras_push1_pc;
    logic        ras_valid, ras_top_t;
    logic [31:0] ras_top_pc;
    logic [31:0] perf_loop_overrides, perf_sc_overrides, perf_ras_pushes, perf_ras_pops;

    leg_bp_tagescl #(.ULTRA(1'b1)) dut (.*);

    task automatic reset_dut;
        rst_n = 1'b0;
        pc0 = 32'h4000_0100; pc1 = 32'h4000_0104;
        upd0_valid = 0; upd1_valid = 0; upd0_key = '0; upd1_key = '0;
        upd0_pc = 0; upd1_pc = 0; upd0_taken = 0; upd1_taken = 0;
        ras_push0 = 0; ras_push0_pc = 0; ras_push0_t = 0;
        ras_push1 = 0; ras_push1_pc = 0; ras_push1_t = 0;
        ras_pop0 = 0; ras_pop1 = 0; ras_flush = 0;
        arch_ras_push0 = 0; arch_ras_push0_pc = 0; arch_ras_push0_t = 0; arch_ras_pop0 = 0;
        arch_ras_push1 = 0; arch_ras_push1_pc = 0; arch_ras_push1_t = 0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    task automatic run_trace(input string name, input int period, input int mode);
        // mode 0: 50/50 square wave of length `period` (tests 192-bit TAGE)
        // mode 1: constant-trip loop of `period-1` taken + 1 not-taken (tests Loop Predictor)
        // mode 2: biased 90% taken noisy branch (tests SC stability)
        // mode 3: xorshift random (50/50 baseline sanity)
        int warm, samples, errors, tage_errors, hits[0:5];
        logic [31:0] rng;
        logic taken;
        reset_dut();
        warm = 4096;
        samples = 16384;
        errors = 0; tage_errors = 0; rng = 32'h1;
        for (int b = 0; b <= 5; b++) hits[b] = 0;
        pc0 = 32'h4000_0100;
        for (int i = 0; i < warm + samples; i++) begin
            rng = rng ^ (rng << 13);
            rng = rng ^ (rng >> 17);
            rng = rng ^ (rng << 5);
            case (mode)
                0: taken = ((i % period) < (period / 2));
                1: taken = ((i % period) != (period - 1));
                2: taken = ((rng % 10) != 0);
                default: taken = rng[0];
            endcase
            #1;
            if (i >= warm) begin
                if ($isunknown(pred0.prediction)) $fatal(1, "X prediction in %s", name);
                hits[pred0.provider_id]++;
                if (pred0.prediction != taken) begin
                    errors++;
                    if (errors <= 5)
                        $display("  MISS %s i=%0d mod=%0d taken=%b pred=%b tage=%b prov=%0d sc_ov=%b sc_sum=%0d",
                                 name, i, i % (period > 0 ? period : 1), taken, pred0.prediction, pred0.tage_pred,
                                 pred0.provider_id, pred0.sc_override, pred0.sc_sum);
                end
                if (pred0.tage_pred  != taken) tage_errors++;
            end
            upd0_valid = 1'b1;
            upd0_key   = pred0;
            upd0_pc    = pc0;
            upd0_taken = taken;
            @(posedge clk);
            @(negedge clk);
            upd0_valid = 1'b0;
        end
        $display("BP %-12s period=%0d errs=%0d tage_errs=%0d loop_ov=%0d sc_ov=%0d banks=[%0d,%0d,%0d,%0d,%0d,%0d]",
                 name, period, errors, tage_errors, perf_loop_overrides, perf_sc_overrides,
                 hits[0], hits[1], hits[2], hits[3], hits[4], hits[5]);
        if (mode == 0 && period == 192 && (errors != 0 || hits[5] == 0))
            $fatal(1, "192-bit TAGE bank failed: errs=%0d h192=%0d", errors, hits[5]);
        if (mode == 1 && (errors != 0 || perf_loop_overrides == 0))
            $fatal(1, "Loop predictor failed on trip=%0d: errs=%0d ov=%0d", period-1, errors, perf_loop_overrides);
        if (mode == 2 && errors > (samples / 8))
            $fatal(1, "Biased SC trace regressed: errs=%0d", errors);
    endtask

    initial begin
        // 1. 192-bit periodic pattern (96 taken + 96 not-taken)
        run_trace("period192", 192, 0);
        // 2. 96-bit periodic pattern
        run_trace("period96", 96, 0);
        // 3. Constant-trip loop longer than 192-bit history (250 taken + 1 exit = period 251)
        run_trace("loop250", 251, 1);
        // 4. Biased 90% taken noisy branch
        run_trace("biased90", 0, 2);
        // 5. Pure random sanity
        run_trace("random", 0, 3);

        // 6. RAS push / nested call / speculative wrong-path push / flush recovery / pop
        reset_dut();
        // Architectural + speculative call 1 (A32 -> 0x4000_1004)
        ras_push0 = 1; ras_push0_pc = 32'h4000_1004; ras_push0_t = 0;
        arch_ras_push0 = 1; arch_ras_push0_pc = 32'h4000_1004; arch_ras_push0_t = 0;
        @(posedge clk); @(negedge clk);
        // Architectural + speculative call 2 (Thumb -> 0x4000_2002)
        ras_push0 = 1; ras_push0_pc = 32'h4000_2002; ras_push0_t = 1;
        arch_ras_push0 = 1; arch_ras_push0_pc = 32'h4000_2002; arch_ras_push0_t = 1;
        @(posedge clk); @(negedge clk);
        arch_ras_push0 = 0;
        // Speculative wrong-path call 3 (not committed)
        ras_push0 = 1; ras_push0_pc = 32'hDEAD_BEEF; ras_push0_t = 0;
        @(posedge clk); @(negedge clk);
        ras_push0 = 0;
        if (!ras_valid || ras_top_pc !== 32'hDEAD_BEEF) $fatal(1, "Speculative RAS push failed");
        // Flush -> must recover to call 2 (0x4000_2002, T=1)
        ras_flush = 1;
        @(posedge clk); @(negedge clk);
        ras_flush = 0;
        if (!ras_valid || ras_top_pc !== 32'h4000_2002 || ras_top_t !== 1'b1)
            $fatal(1, "RAS flush recovery failed: valid=%b pc=%h t=%b", ras_valid, ras_top_pc, ras_top_t);
        // Pop call 2 -> top becomes call 1 (0x4000_1004, T=0)
        ras_pop0 = 1; arch_ras_pop0 = 1;
        @(posedge clk); @(negedge clk);
        ras_pop0 = 0; arch_ras_pop0 = 0;
        if (!ras_valid || ras_top_pc !== 32'h4000_1004 || ras_top_t !== 1'b0)
            $fatal(1, "RAS pop failed: valid=%b pc=%h t=%b", ras_valid, ras_top_pc, ras_top_t);

        $display("BP_TAGESCL PASS pushes=%0d pops=%0d", perf_ras_pushes, perf_ras_pops);
        $finish;
    end
endmodule
