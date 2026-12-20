// SPDX-License-Identifier: Apache-2.0
initial begin
    logic [31:0] op, x, y, expected, stop_pc;
    int fd, n, mode, tests, cyc, sum_a32, cnt_a32, max_a32;
    `ENGINE.sim_wait = 0;
    fd = $fopen("divide.txt", "r");
    tests = 0; sum_a32 = 0; cnt_a32 = 0; max_a32 = 0;
    if (!fd) $fatal(1, "missing vectors");
    while (!$feof(fd)) begin
        rst_n = 0;
        repeat (3) @(negedge clk);
        n = $fscanf(fd, "%d %h %h %h %h\n", mode, op, x, y, expected);
        if (n != 5) break;
        ram[0]  = 32'he59f0038; // ldr r0, [pc, #56]
        ram[1]  = 32'he59f1038; // ldr r1, [pc, #56]
        ram[16] = x;
        ram[17] = y;
        if (mode == 0) begin
            // A32 SDIV / UDIV
            ram[2] = op;
            ram[3] = 32'he2823001; // add r3, r2, #1
            ram[4] = 32'heafffffe; // b .
            ram[5] = 32'heafffffe; // guard word for 2-wide/4-wide prefetch
            ram[6] = 32'heafffffe;
            ram[7] = 32'heafffffe;
            stop_pc = 32'h40000010;
        end else begin
            // Switch to Thumb-2 for T32 SDIV / UDIV
            ram[2] = 32'he28fc001; // add r12, pc, #1 -> 0x40000011
            ram[3] = 32'he12fff1c; // bx r12
            ram[4] = op;           // {hw1, hw0} = T32 SDIV/UDIV r2, r0, r1
            ram[5] = 32'he7fe1c53; // T16: adds r3, r2, #1 ; b .
            ram[6] = 32'he7fee7fe; // guard word for 2-wide/4-wide prefetch
            ram[7] = 32'he7fee7fe;
            stop_pc = 32'h40000016;
        end
        rst_n = 1;
        cyc = 0;
        while (dbg_pc !== stop_pc && cyc < 64) begin
            @(negedge clk);
            cyc++;
        end
        repeat (4) @(negedge clk);
        if (dbg_r2 !== expected || dbg_r3 !== expected + 32'd1 || dbg_pc !== stop_pc)
            $fatal(1, "divide mode=%0d op=%h x=%h y=%h got=%h r3=%h expected=%h pc=%h",
                   mode, op, x, y, dbg_r2, dbg_r3, expected, dbg_pc);
        if (mode == 0) begin
            sum_a32 += cyc;
            cnt_a32++;
            if (cyc > max_a32) max_a32 = cyc;
        end
        tests++;
    end
    if (tests < 100) $fatal(1, "incomplete");
    $display("DIV PASS %0d a32_avg_total_cyc=%0d.%02d a32_max_total_cyc=%0d",
             tests, sum_a32 / cnt_a32, ((sum_a32 % cnt_a32) * 100) / cnt_a32, max_a32);
    $finish;
end
