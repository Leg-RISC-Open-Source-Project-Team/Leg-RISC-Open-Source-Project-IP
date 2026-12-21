// SPDX-License-Identifier: Apache-2.0
`ifdef BENCH_OOO
int due[1<<MID_W], count_reads, count_full, count_partial, count_killed;
logic [31:0] sampled[1<<MID_W];
always @(posedge clk) if(rst_n) begin
    if(rd_valid && rd_ready) begin
        if(due[rd_id]!=0) $fatal(1,"read ID reuse");
        sampled[rd_id]=rd32(rd_addr);
        due[rd_id]=int'(perf_cycles)+3+(count_reads%4);
        count_reads++;
    end
    if(rd_rsp_valid && rd_rsp_ready) begin
        due[rd_rsp_id]=0;
        if(dut.engine.misses[rd_rsp_id].killed) count_killed++;
    end
    if(dut.engine.ld_forward) count_full++;
    if(dut.engine.ld_alloc && dut.engine.forward_mask!=0) count_partial++;
end
always @(negedge clk) begin
    rd_ready=1;
    rd_rsp_valid=0;
    for(int i=0;i<(1<<MID_W);i++) if(due[i]>0 && due[i]<=int'(perf_cycles)) begin
        rd_rsp_valid=1; rd_rsp_id=MID_W'(i); rd_rsp_data=sampled[i];
    end
end
`endif
initial begin
    int start_cycle, elapsed, first_ir, retired, guard, last_pc, idle;
    string image;
    if (!$value$plusargs("IMAGE=%s",image)) image="cm.hex";
    for(int i=0;i<65536;i++) ram[i]=0;
    for(int i=0;i<1024;i++) vec_ram[i]=0;
    $readmemh(image,ram);
`ifdef BIG_CORE
    `ENGINE.sim_wait=0;
`endif
    repeat(4) @(negedge clk);
    rst_n=1;
    start_cycle=0; elapsed=0; first_ir=0; retired=0; guard=0; last_pc=0; idle=0;
    while(ram['hffc0]!=3 && guard<3000000) begin
        @(negedge clk);
        guard++;
        if(last_pc==dbg_pc) idle++; else idle=0;
`ifdef BIG_CORE
        if(idle==500) $display("HEAD %h count=%d busy=%d issue=%d ready=%d operands=%b%b%b%b",`ENGINE.rob_head,`ENGINE.rob_count,
            `ENGINE.rob[`ENGINE.rob_head].busy,`ENGINE.rob[`ENGINE.rob_head].issued,`ENGINE.rob[`ENGINE.rob_head].ready,
            `ENGINE.rob[`ENGINE.rob_head].rn_rdy,`ENGINE.rob[`ENGINE.rob_head].rm_rdy,`ENGINE.rob[`ENGINE.rob_head].ra_rdy,`ENGINE.rob[`ENGINE.rob_head].flg_rdy);
`endif
        if(idle>500 || dbg_pc[31:18]!=14'h1000)
            $fatal(1,"stuck pc=%h previous=%h cycle=%0d",dbg_pc,last_pc,guard);
        last_pc=dbg_pc;
        if(guard%100000==0) $display("Progress %0d pc=%h",guard,dbg_pc);
        if(ram['hffc0]==1 && start_cycle==0) begin
            start_cycle=perf_cycles;
            first_ir=perf_instret;
            $display("BEGIN %0d",start_cycle);
        end
        if(ram['hffc0]==2 && elapsed==0) begin
            elapsed=perf_cycles-start_cycle;
            retired=perf_instret-first_ir;
            ram['hffc7]=elapsed;
            $display("END %0d %0d",elapsed,retired);
        end
    end
    if ($test$plusargs("DHRY")) begin
        if (start_cycle==0 || elapsed<=0 || ram['hffc0]!==3 || ram['hffc1]!==1)
            $fatal(1,"Dhrystone validation failed");
        $display("DHRYSTONE PASS cycles=%0d inst=%0d runs=%0d",elapsed,retired,ram['hffc2]);
        $finish;
    end else if ($test$plusargs("NBODY")) begin
        if (start_cycle==0 || elapsed<=0 || ram['hffc0]!==3)
            $fatal(1,"N-Body validation failed");
        $display("NBODY ENERGY e0=%08h%08h e1=%08h%08h fpscr=%08h",
                 ram['hffc2],ram['hffc1],ram['hffc4],ram['hffc3],ram['hffc5]);
        $display("NBODY PASS cycles=%0d inst=%0d steps=%0d",elapsed,retired,ram['hffc6]);
        $finish;
    end else begin
    $display("CRC %h %h %h %h %h",ram['hffc1],ram['hffc2],ram['hffc3],ram['hffc4],ram['hffc5]);
    if(start_cycle==0 || elapsed<=0 || ram['hffc0]!==3 || ram['hffc1]!==32'he9f5 ||
        ram['hffc2]!==32'he714 || ram['hffc3]!==32'h1fd7 || ram['hffc4]!==32'h8e3a ||
        ram['hffc5]!==32'he714) $fatal(1,"invalid performance run");
`ifdef BENCH_OOO
    $display("LSU reads=%0d full=%0d partial=%0d killed=%0d",count_reads,count_full,count_partial,count_killed);
`endif
`ifdef BIG_CORE
    $display("PRESSURE rob=%0d mshr=%0d sb=%0d iq=%0d stop=%0d",
             `ENGINE.rob_full,`ENGINE.mshr_full,`ENGINE.sb_full,
             `ENGINE.iq_bank_full,`ENGINE.lsu_stop_cycles);
    $display("TELEMETRY br=%0d redir=%0d tag=%0d loop=%0d sc=%0d ras_push=%0d ras_pop=%0d dsb_hit=%0d dsb_miss=%0d",
             `ENGINE.branches, `ENGINE.redirects, `ENGINE.tagged_hits,
             `ENGINE.perf_loop_overrides, `ENGINE.perf_sc_overrides,
             `ENGINE.perf_ras_pushes, `ENGINE.perf_ras_pops,
             `ENGINE.perf_dsb_hits, `ENGINE.perf_dsb_misses);
`endif
    $display("COREMARK PASS cycles=%0d inst=%0d",elapsed,retired);
    $finish;
    end
end
