`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
// Drive the actual RTL direction lookup and training tasks without fetch,
// BTB or retirement stalls. One resolved branch enters history at a time.
module tb_tage;
    logic clk=0,rst_n=0;
    max9_core #(.PERFORMANCE(1)) dut(
        .clk, .rst_n, .ibus_rdata0('0), .ibus_rdata1('0),
        .dbus_rdata('0), .ext_irq('0), .ext_fiq('0)
    );
    localparam int WARM=4096, SAMPLES=65536;
    task trace(input int period, input logic [95:0] pattern);
        int hits[0:4];
        int errors, base_errors, taken_count;
        logic taken;
        logic [31:0] rng;
        rst_n=0; #1; clk=1; #1; clk=0; rst_n=1; #1;
        dut.fetch_pc=32'h40000100;
        errors=0; base_errors=0; taken_count=0; rng=1;
        for(int b=0;b<5;b++) hits[b]=0;
        for(int i=0;i<WARM+SAMPLES;i++) begin
            rng=rng^(rng<<13);
            rng=rng^(rng>>17);
            rng=rng^(rng<<5);
            if(period==0) taken=rng[0];
            else taken=pattern[i%period];
            // Toggle an unused address between samples to force a fresh
            // lookup on simulators that track only explicit function inputs.
            dut.fetch_pc=32'h40000104;
            #1;
            dut.fetch_pc=32'h40000100;
            #1;
            if(i>=WARM) begin
                if($isunknown(dut.pred0.prediction) || $isunknown(dut.pred0.provider_id))
                    $fatal(1,"unknown prediction");
                hits[dut.pred0.provider_id]++;
                if(dut.pred0.prediction!=taken) errors++;
                if(dut.pred0.alternate!=taken) base_errors++;
                if(taken) taken_count++;
            end
            dut.train(dut.pred0,taken);
            #1;
            dut.path_hist={dut.path_hist[94:0],taken};
        end
        if(hits[0]+hits[1]+hits[2]+hits[3]+hits[4]!=SAMPLES || !taken_count || taken_count==SAMPLES)
            $fatal(1,"bad trace");
        $display("TAGE %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",period,SAMPLES,taken_count,
                 base_errors,errors,hits[0],hits[1],hits[2],hits[3],hits[4]);
    endtask
    initial begin
        trace(4,96'h3);
        trace(12,96'h03f);
        trace(32,96'h0000ffff);
        trace(64,96'h00000000ffffffff);
        trace(96,96'h000000000000ffffffffffff);
        trace(0,0);
        $finish;
    end
endmodule
