`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
// Unit testbench for leg_fast_div (Radix-4 + CLZ skip + 1-cycle fast paths + flush)

module tb_fast_div;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        flush = 1'b0;
    logic        start = 1'b0;
    logic        is_signed = 1'b0;
    logic [31:0] dividend = 32'd0;
    logic [31:0] divisor = 32'd0;
    logic        busy, done;
    logic [31:0] quot_out, rem_out;

    always #5 clk <= ~clk;

    leg_fast_div dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .flush     (flush),
        .start     (start),
        .is_signed (is_signed),
        .dividend  (dividend),
        .divisor   (divisor),
        .busy      (busy),
        .done      (done),
        .quot_out  (quot_out),
        .rem_out   (rem_out)
    );

    int total_tests = 0;
    int total_cycles = 0;
    int max_cycles = 0;
    int fast_tests = 0;
    int fast_cycles = 0;

    task automatic check_div(
        input logic        sgn,
        input logic [31:0] a,
        input logic [31:0] b,
        input int          max_allowed_cyc
    );
        logic [31:0] exp_q, exp_r;
        longint signed sa, sb, sq, sr;
        longint unsigned ua, ub, uq, ur;
        int cyc;

        if (b == 32'd0) begin
            exp_q = 32'd0;
            exp_r = a;
        end else if (sgn) begin
            if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF) begin
                exp_q = 32'h8000_0000;
                exp_r = 32'd0;
            end else begin
                sa = {{32{a[31]}}, a};
                sb = {{32{b[31]}}, b};
                sq = sa / sb;
                sr = sa % sb;
                exp_q = sq[31:0];
                exp_r = sr[31:0];
            end
        end else begin
            ua = {32'd0, a};
            ub = {32'd0, b};
            uq = ua / ub;
            ur = ua % ub;
            exp_q = uq[31:0];
            exp_r = ur[31:0];
        end

        @(negedge clk);
        is_signed = sgn;
        dividend  = a;
        divisor   = b;
        start     = 1'b1;
        @(negedge clk);
        start     = 1'b0;

        cyc = 1;
        while (!done && cyc < 40) begin
            @(negedge clk);
            cyc++;
        end

        if (!done)
            $fatal(1, "TIMEOUT sgn=%0d a=%h b=%h", sgn, a, b);
        if (quot_out !== exp_q || rem_out !== exp_r)
            $fatal(1, "MISMATCH sgn=%0d a=%h b=%h got q=%h r=%h exp q=%h r=%h cyc=%0d",
                   sgn, a, b, quot_out, rem_out, exp_q, exp_r, cyc);
        if (cyc > max_allowed_cyc)
            $fatal(1, "LATENCY VIOLATION sgn=%0d a=%h b=%h cyc=%0d > max=%0d",
                   sgn, a, b, cyc, max_allowed_cyc);

        total_tests++;
        total_cycles += cyc;
        if (cyc > max_cycles) max_cycles = cyc;
        if (max_allowed_cyc == 1) begin
            fast_tests++;
            fast_cycles += cyc;
        end
    endtask

    logic [31:0] prng = 32'hCAFE_BABE;
    function automatic logic [31:0] next_rand();
        prng = prng ^ (prng << 13);
        prng = prng ^ (prng >> 17);
        prng = prng ^ (prng << 5);
        return prng;
    endfunction

    initial begin
        logic [31:0] edges [0:11];
        edges[0]  = 32'h0000_0000;
        edges[1]  = 32'h0000_0001;
        edges[2]  = 32'h0000_0002;
        edges[3]  = 32'h0000_0003;
        edges[4]  = 32'h0000_0005;
        edges[5]  = 32'h0000_0007;
        edges[6]  = 32'h0000_0010;
        edges[7]  = 32'h7FFF_FFFF;
        edges[8]  = 32'h8000_0000;
        edges[9]  = 32'h8000_0001;
        edges[10] = 32'hFFFF_FFFE;
        edges[11] = 32'hFFFF_FFFF;

        rst_n = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        // 1. Verify 1-cycle fast paths explicitly
        check_div(1'b0, 32'h1234_5678, 32'd0, 1);
        check_div(1'b1, 32'h8000_0000, 32'd0, 1);
        check_div(1'b0, 32'd100,       32'd101, 1);
        check_div(1'b1, -32'sd100,     32'sd101, 1);
        check_div(1'b1, 32'h8000_0000, 32'hFFFF_FFFF, 1); // INT_MIN / -1
        check_div(1'b1, 32'h8000_0000, 32'h8000_0000, 1); // INT_MIN / INT_MIN
        check_div(1'b0, 32'hFFFF_FFFF, 32'h0000_0001, 1);
        check_div(1'b0, 32'hFFFF_FFFF, 32'h8000_0000, 1);
        for (int k = 0; k < 31; k++) begin
            check_div(1'b0, 32'hDEAD_BEEF, (32'd1 << k), 1);
            check_div(1'b1, -32'sd1234567, (32'd1 << k), 1);
            check_div(1'b1, -32'sd1234567, -(32'sd1 << k), 1);
        end

        // 2. Trailing-zero early-out check (0xC000_0000 / 3 == 0x4000_0000 in 2 cycles)
        check_div(1'b0, 32'hC000_0000, 32'd3, 2);
        check_div(1'b0, 32'h3000_0000, 32'd3, 2);
        check_div(1'b1, -32'sd3 << 28, 32'd3, 2);

        // 3. Exhaustive edge matrix (both signed & unsigned)
        for (int i = 0; i < 12; i++) begin
            for (int j = 0; j < 12; j++) begin
                check_div(1'b0, edges[i], edges[j], 17);
                check_div(1'b1, edges[i], edges[j], 17);
            end
        end

        // 4. Every effective bit width (1..31) with odd divisors
        for (int sh = 0; sh <= 30; sh++) begin
            logic [31:0] a_v;
            a_v = (32'd3 << sh) | 32'd1;
            check_div(1'b0, a_v, 32'd3, (sh / 2) + 3);
            check_div(1'b1, a_v, -32'sd3, (sh / 2) + 3);
        end

        // 5. Flush mid-operation then immediate clean restart
        @(negedge clk);
        is_signed = 1'b0;
        dividend  = 32'hFFFF_FFFF;
        divisor   = 32'd3;
        start     = 1'b1;
        @(negedge clk);
        start     = 1'b0;
        repeat (3) @(negedge clk);
        if (!busy) $fatal(1, "expected busy during long divide");
        flush = 1'b1;
        @(negedge clk);
        flush = 1'b0;
        if (busy || done) $fatal(1, "flush failed to abort divider");
        check_div(1'b0, 32'hFFFF_FFFF, 32'd3, 17);

        // 6. 2000 randomized signed & unsigned tests (mixed wide & small operands)
        for (int t = 0; t < 1000; t++) begin
            logic [31:0] ra, rb;
            ra = next_rand();
            rb = next_rand();
            if (t < 300) rb = rb & 32'h0000_00FF;
            else if (t < 600) rb = rb & 32'h0000_FFFF;
            check_div(1'b0, ra, rb, 17);
            check_div(1'b1, ra, rb, 17);
        end

        $display("FAST_DIV PASS tests=%0d avg_cyc=%0d.%02d max_cyc=%0d fast1_tests=%0d",
                 total_tests,
                 total_cycles / total_tests,
                 ((total_cycles % total_tests) * 100) / total_tests,
                 max_cycles,
                 fast_tests);
        $finish;
    end
endmodule
