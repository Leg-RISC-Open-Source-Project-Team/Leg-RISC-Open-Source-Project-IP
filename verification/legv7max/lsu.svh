// SPDX-License-Identifier: Apache-2.0
int due[1<<MID_W], pending, peak, reads, forwards, writes, backpressure, reordered;
int scenario, partial, dropped, fenced;
logic [31:0] result[1<<MID_W];
logic was_stalled;
logic [MID_W-1:0] held_id;
logic [31:0] held_addr;
always @(posedge clk) begin
    if (rst_n && was_stalled && (!rd_valid || rd_id!==held_id || rd_addr!==held_addr))
        $fatal(1,"read changed under backpressure");
    was_stalled <= rst_n && rd_valid && !rd_ready;
    held_id <= rd_id;
    held_addr <= rd_addr;
end
always @(posedge clk) if(rst_n) begin
    if(rd_valid && !rd_ready) backpressure++;
    if(dbg_pc==32'h40000018) fenced=1;
    if(rd_valid && rd_ready) begin
        if(due[rd_id]!=0 || rd_addr[31:18]!=14'h1000) $fatal(1,"bad request");
        if(scenario>=3 && reads>0 && (writes==0 || pending>0 || !fenced))
            $fatal(1,"crossed ordering boundary %0d pc=%h writes=%d pending=%d",scenario,dbg_pc,writes,pending);
        result[rd_id]=rd32(rd_addr);
        due[rd_id]=int'(perf_cycles)+((reads==0)?60:((scenario==2)?105:((scenario==0)?32:16)));
        pending++; reads++;
        if(pending>peak) peak=pending;
    end
    if(rd_rsp_valid && rd_rsp_ready) begin
        if(perf_cycles<60) reordered++;
        due[rd_rsp_id]=0; pending--;
    end
    if(dut.engine.ld_alloc && dut.engine.forward_mask!=0) partial++;
    if(rd_rsp_valid && dut.engine.misses[rd_rsp_id].killed) dropped++;
    if(dbg_pc==32'h40000018) fenced=1;
    if(dut.engine.ld_forward) forwards++;
    if(dbus_req && dbus_we) writes++;
end
always @(negedge clk) begin
    rd_ready=(perf_cycles%3==0);
    rd_rsp_valid=0;
    for(int i=0;i<(1<<MID_W);i++) if(due[i]>0 && due[i]<=int'(perf_cycles)) begin
        rd_rsp_valid=1; rd_rsp_id=MID_W'(i); rd_rsp_data=result[i];
    end
end
task automatic setup(input int mode);
    rst_n=0;
    repeat(4) @(negedge clk);
    scenario=mode;
    pending=0; peak=0; reads=0; forwards=0; writes=0; backpressure=0;
    reordered=0; dropped=0; partial=0; fenced=0;
    dut.engine.sim_wait=0;
    for(int i=0;i<(1<<MID_W);i++) due[i]=0;
    for(int i=0;i<256;i++) ram[i]=32'heafffffe;
    ram[0]=32'he3a00101; // mov r0,#0x40000000
    ram[1]=32'he3a0102a; // mov r1,#42
    ram[2]=32'he5902100; // ldr r2,[r0,#256] (slow)
    ram[3]=32'he5801104; // str r1,[r0,#260]
    ram[4]=32'he5800104; // str r0,[r0,#260]
    ram[5]=32'he5903104; // ldr r3,[r0,#260] (youngest)
    ram[6]=32'he5904108;
    ram[7]=32'he590510c;
    ram[8]=32'he5906110;
    ram[9]=32'he0847005; // add r7,r4,r5
    ram[10]=32'he0877006;
    ram[11]=32'he0877002;
    ram[12]=32'he5807114;
    ram[64]=7; ram[65]=1; ram[66]=10; ram[67]=20; ram[68]=30; ram[69]=0;
endtask
task automatic execute_case;
    @(negedge clk); #1; rst_n=1;
    repeat(220) @(negedge clk);
    $display("LSU case=%0d partial=%0d dropped=%0d",scenario,partial,dropped);
    $display("LSU peak=%0d reads=%0d forwarded=%0d writes=%0d reversed=%0d stalls=%0d r2=%h r3=%h mem=%h pc=%h",
        peak,reads,forwards,writes,reordered,backpressure,dbg_r2,dbg_r3,ram[69],dbg_pc);
endtask
initial begin
    setup(0);
    if (MID_W==3) begin
        for (int k=12;k>=9;k--) ram[k+4]=ram[k];
        for (int k=0;k<4;k++) ram[9+k]=32'he5908100 + (k<<12) + 32 + 4*k;
    end
    execute_case();
    if(peak!=dut.engine.NM || reads!=dut.engine.NM || !forwards || writes!=3 || !reordered || !backpressure ||
       pending!=0 || dbg_r2!==7 || dbg_r3!==32'h40000000 || ram[65]!==dbg_r3 || ram[69]!==67)
        $fatal(1,"LSU mismatch");
    setup(1);
    ram[1]=32'he2808c01; // add r8,r0,#256
    ram[2]=32'he3a010ab;
    ram[3]=32'he5902100;
    ram[4]=32'he5c81005; // strb r1,[r8,#5]
    ram[5]=32'he1c810b6; // strh r1,[r8,#6]
    ram[6]=32'he5983004; // ldr r3,[r8,#4]
    ram[7]=32'he5888008; // str r8,[r8,#8]
    ram[8]=32'he5d84009; // ldrb r4,[r8,#9]
    ram[9]=32'he5884014;
    ram[10]=32'heafffffe;
    ram[65]=32'h12345678;
    execute_case();
    if(dbg_r3!==32'h00abab78 || ram[65]!==dbg_r3 || ram[69]!==1 ||
        !partial || !forwards || reads!=2) $fatal(1,"byte merge");

    setup(2);
    ram[3]=32'haa000003; // cold conditional taken branch (bge) to word 8
    ram[4]=32'he5903104; // wrong path, returns after redirect
    ram[5]=32'he5801108;
    ram[6]=32'he5904110;
    ram[7]=32'he590510c;
    for(int j=9;j<16;j++) ram[j]=32'heafffffe;
    ram[8]=32'he3a03055;
    ram[9]=32'heafffffe;
    if (MID_W==3) begin
        ram[3]=32'haa000007; // target word 12, seven speculative reads
        for (int k=0;k<4;k++) ram[8+k]=32'he5908100 + (k<<12) + 32 + 4*k;
        ram[12]=32'he3a03055;
    end
    execute_case();
    if(dbg_r3!==85 || writes || dropped!=dut.engine.NM-1 || reads!=dut.engine.NM || pending)
        $fatal(1,"late response");

    for(int k=3;k<=6;k++) begin
        setup(k);
        ram[1]=(k==6)?32'he3a01102:32'he2801c01; // device or RAM
        ram[3]=32'he5800104;
        ram[4]=32'he1a00000;
        case(k)
            3: ram[5]=32'hf57ff05f; // DMB SY
            4: ram[5]=32'hf57ff04f; // DSB SY
            5: begin
                ram[4]=32'he1913f9f; // LDREX r3,[r1]
                ram[5]=32'he1814f93; // STREX r4,r3,[r1]
            end
            6: ram[5]=32'he5913000; // MMIO
        endcase
        ram[6]=32'he5902108;
        for(int j=7;j<16;j++) ram[j]=32'heafffffe;
        execute_case();
        if(reads!=2 || dbg_r2!==10 || writes!=((k==5)?2:1) || pending)
            $fatal(1,"ordering %0d",k);
    end
    $display("LSU PASS");
    $finish;
end
