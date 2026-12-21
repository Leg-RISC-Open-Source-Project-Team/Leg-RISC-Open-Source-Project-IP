// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
module tb_leg_vfp_fpu;
    import leg_fp::*;
    logic clk=0, rst_n=0, flush=0, start=0, dp;
    logic [63:0] a,b,c,result,expected;
    logic [31:0] fpscr,fpscr_out,want;
    logic ready,done;
    logic [4:0] opcode;
    int fd,count,errors,waited;
    always #5 clk <= !clk;
    leg_vfp_fpu dut(.op(op_t'(opcode)), .*);
    initial begin
        repeat(2) @(negedge clk);
        rst_n=1;
        a=64'h40000000; b=64'h40400000; c=0; fpscr=0; dp=0;
        opcode=DIV; start=1;
        @(negedge clk); start=0;
        repeat(5) @(negedge clk);
        if (ready || done) $fatal(1,"division did not launch");
        flush=1;
        @(negedge clk); flush=0;
        repeat(32) begin
            @(negedge clk);
            if (done || !ready) $fatal(1,"late response after flush");
        end
        fd=$fopen("vectors.hex","r");
        if (!fd) $fatal(1,"no vectors");
        while ($fscanf(fd,"%h %h %h %h %h %h %h %h\n",opcode,dp,fpscr,a,b,c,expected,want)==8) begin
            start=1;
            @(negedge clk); start=0;
            waited=1;
            while (!done && waited<35) begin @(negedge clk); waited++; end
            if (!done || !ready || result!==expected || fpscr_out!==want) begin
                errors++;
                if (errors<10) $display("Mismatch %d op=%d dp=%b fpscr=%h %h %h %h got %h %h expected %h %h",
                    count,opcode,dp,fpscr,a,b,c,result,fpscr_out,expected,want);
            end
            count++;
        end
        $fclose(fd);
        if (errors || count<20000) $fatal(1,"%d errors / %d",errors,count);
        $display("VFP PASS %0d",count);
        $finish;
    end
endmodule
