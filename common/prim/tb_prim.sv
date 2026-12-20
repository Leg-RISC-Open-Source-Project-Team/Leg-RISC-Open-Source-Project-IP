// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
module tb_prim;
    logic clk=0, rclk=0, rst_n=0;
    always #5 clk=~clk;
    always #7 rclk=~rclk;
    logic [31:0] wd,rd,qr;
    logic [3:0] mask;
    logic push,pop,full,empty,rv,we,lookup,fill,clear,valid,hit;
    logic [1:0] way;
    logic [7:0] tag;
    logic [31:0] line;
    logic gate, test_en, gclk;
    int sent,received,stalls;
    leg_icg icg(.clk_in(clk),.en(gate),.test_en,.clk_out(gclk));
    leg_sram_1rw #(.AW(4)) mem(.clk,.en(1'b1),.we,.addr(4'd3),.be(mask),.wdata(wd),.rdata(rd));
    leg_async_fifo #(.AW(3)) fifo(.wclk(clk),.wrst_n(rst_n),.push,.wdata(sent),.full,
        .rclk,.rrst_n(rst_n),.pop,.empty,.rvalid(rv),.rdata(qr));
    leg_set4 #(.SET_BITS(3),.TAG_BITS(8),.DATA_BITS(32)) cache(
        .clk,.rst_n,.invalidate(clear),.lookup,.fill,.index(3'd5),.tag,.way,.wdata(wd),.valid,.hit,.rdata(line));
    always @(posedge clk) if(push) begin
        if(full) stalls++;
        else sent <= sent+1;
    end
    always @(negedge rclk) if(rv) begin
        if(qr!==received) $fatal(1,"FIFO expected %d got %h",received,qr);
        received++;
    end
    initial begin
        push=0; pop=0; we=0; lookup=0; fill=0; clear=0; gate=0; test_en=0;
        repeat(4) @(negedge clk);
        #1; rst_n=1; gate=1;
        @(negedge clk); @(posedge clk); #1; if(gclk!==1) $fatal(1,"ICG enable");
        @(negedge clk); #1; gate=0; test_en=1;
        @(negedge clk); @(posedge clk); #1; if(gclk!==1) $fatal(1,"ICG test");
        @(negedge clk);
        push=1; we=1; mask=15; wd=32'h12345678;
        @(negedge clk); mask=5; wd=32'haabbccdd;
        @(negedge clk); we=0;
        @(negedge clk); if(rd!==32'h12bb56dd) $fatal(1,"mask");
        fill=1;
        for(int w=0;w<4;w++) begin
            way=2'(w); tag=8'(w+7); wd=42+w;
            @(negedge clk);
        end
        fill=0; lookup=1;
        for(int w=0;w<4;w++) begin
            tag=8'(w+7);
            @(negedge clk);
            if(!valid || hit!==1 || line!==42+w) $fatal(1,"way %d",w);
        end
        clear=1; @(negedge clk); clear=0;
        @(negedge clk); if(hit!==0 || valid!==1) $fatal(1,"invalidation");
        @(negedge rclk); pop=1;
        while(sent<256) @(negedge clk);
        push=0;
        repeat(32) @(negedge rclk);
        if(received!=256 || !empty || stalls==0) $fatal(1,"FIFO drain");
        $display("PRIM PASS received=%0d stalls=%0d",received,stalls);
        $finish;
    end
    initial #20000 $fatal(1,"timeout");
endmodule
