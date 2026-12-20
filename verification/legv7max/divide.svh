// SPDX-License-Identifier: Apache-2.0
initial begin
    logic [31:0] x,y,expected;
    int fd,n,tests;
    dut.engine.sim_wait=0;
    fd=$fopen("divide.txt","r");
    tests=0;
    if(!fd) $fatal(1,"missing vectors");
    while(!$feof(fd)) begin
        rst_n=0;
        repeat(3) @(negedge clk);
        n=$fscanf(fd,"%h %h %h %h\n",ram[2],x,y,expected);
        if(n!=4) break;
        ram[0]=32'he59f0038; // ldr r0,[pc,#56]
        ram[1]=32'he59f1038;
        ram[3]=32'he2823001; // add r3,r2,#1
        ram[4]=32'heafffffe;
        ram[16]=x;
        ram[17]=y;
        rst_n=1;
        repeat(64) @(negedge clk);
        if(dbg_r2!==expected || dbg_r3!==expected+1 || dbg_pc!==32'h40000010)
            $fatal(1,"divide op=%h x=%h y=%h got=%h expected=%h pc=%h",ram[2],x,y,dbg_r2,expected,dbg_pc);
        tests++;
    end
    if(tests<100) $fatal(1,"incomplete");
    $display("DIV PASS %0d",tests);
    $finish;
end
