`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
// Drive the actual RTL TAGE-SC-L direction lookup and training tasks inside
// max9_core without fetch, BTB or retirement stalls.
module tb_tage;
    logic clk=0,rst_n=0;
    max9_core #(.PERFORMANCE(1)) dut(
        .clk, .rst_n, .ibus_rdata0('0), .ibus_rdata1('0),
        .dbus_rdata('0), .ext_irq('0), .ext_fiq('0)
    );
    localparam int WARM=4096, SAMPLES=65536;
    task trace(input int period);
        int hits[0:5];
        int errors, base_errors, taken_count;
        logic taken;
        logic [31:0] rng;
        rst_n=0; #1; clk=1; #1; clk=0; rst_n=1; #1;
        dut.fetch_pc=32'h40000100;
        errors=0; base_errors=0; taken_count=0; rng=1;
        for(int b=0;b<6;b++) hits[b]=0;
        for(int i=0;i<WARM+SAMPLES;i++) begin
            rng=rng^(rng<<13);
            rng=rng^(rng>>17);
            rng=rng^(rng<<5);
            if(period==0) taken=rng[0];
            else taken=((i % period) < (period / 2));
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
            dut.gen_bp.u_bp.train(dut.pred0,dut.fetch_pc,taken);
            #1;
            dut.gen_bp.u_bp.path_hist={dut.gen_bp.u_bp.path_hist[190:0],taken};
        end
        if(hits[0]+hits[1]+hits[2]+hits[3]+hits[4]+hits[5]!=SAMPLES || !taken_count || taken_count==SAMPLES)
            $fatal(1,"bad trace");
        $display("TAGE %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",period,SAMPLES,taken_count,
                 base_errors,errors,hits[0],hits[1],hits[2],hits[3],hits[4],hits[5]);
    endtask
    initial begin
        trace(4);
        trace(12);
        trace(32);
        trace(64);
        trace(96);
        trace(192);
        trace(0);
        $finish;
    end
endmodule
