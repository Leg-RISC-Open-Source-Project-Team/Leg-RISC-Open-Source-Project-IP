`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module tb_legacy;
    logic clk=0, rst_n=0;
    always #5 clk=~clk;
    logic [31:0] pc, retired, fetch, addr, data;
    logic [3:0] be;
    logic req, we;
    logic [31:0] raddr, ram[0:4095];
    always @(posedge clk) if(rst_n && req && we)
        for(int i=0;i<4;i++) if(be[i]) ram[addr[13:2]][8*i+:8] <= data[8*i+:8];

    // r0 = 37, r1 = 64, r0 += 5, store r0 at [r1], branch to self.
    function automatic logic [31:0] rom(input logic [31:0] a);
        case(a)
`ifdef THUMB_RESET
            0: return 32'h20001000; // MSP
            4: return 32'h00000009; // reset vector
            8: return 32'h21402025;
            12: return 32'h60083005;
            default: return 32'he7fee7fe;
`else
            0: return 32'he3a00025;
            4: return 32'he3a01040;
            8: return 32'he2800005;
            12: return 32'he5810000;
            16: return 32'hf57ff05b; // dmb ish
            20: return 32'hf57ff04b; // dsb ish
            24: return 32'he3a04080; // mov r4,#128
            28: return 32'he3a00007; // mov r0,#7
            32: return 32'he3e01000; // mvn r1,#0
            36: return 32'he1630180; // smulbb r3,r0,r1
            40: return 32'he5843004; // str r3,[r4,#4]
            44: return 32'he3a0200d; // mov r2,#13
            48: return 32'he0632190; // mls r3,r0,r1,r2
            52: return 32'he0a32190; // umlal r2,r3,r0,r1
            56: return 32'he1c420f8; // strd r2,r3,[r4,#8]
            60: return 32'he3a02000; // mov r2,#0
            64: return 32'he3a03000; // mov r3,#0
            68: return 32'he1c420d8; // ldrd r2,r3,[r4,#8]
            72: return 32'he6ff5f32; // rbit r5,r2
            76: return 32'he6bf6fb3; // rev16 r6,r3
            80: return 32'he6ff7875; // uxth r7,r5,ror #16
            84: return 32'he5846010; // str r6,[r4,#16]
            88: return 32'he5847014; // str r7,[r4,#20]
            92: return 32'he1d42f9f; // ldrexb r2,[r4]
            96: return 32'he1c42f90; // strexb r2,r0,[r4]
            100: return 32'he5842018; // str r2,[r4,#24]
`ifndef RT4
            104: return 32'he3a0d901; // mov sp,#0x4000
            108: return 32'he3a00101; // mov r0,#0x40000000
            112: return 32'heee80a10; // vmsr fpexc,r0
            116: return 32'he3000000; // movw r0,#0
            120: return 32'he34b0f80; // movt r0,#0xbf80
            124: return 32'hee000a10; // vmov s0,r0
            128: return 32'heef00ac0; // vabs.f32 s1,s0
            132: return 32'hed2d0a02; // vpush {s0-s1}
            136: return 32'he584d01c; // str sp,[r4,#28]
            140: return 32'hecbd1a02; // vpop {s2-s3}
            144: return 32'hee113a90; // vmov r3,s3
            148: return 32'he5843020; // str r3,[r4,#32]
            152: return 32'he584d024; // str sp,[r4,#36]
`endif
            default: return 32'heafffffe;
`endif
        endcase
    endfunction

    `CPU_TOP dut (
        .clk, .rst_n, .dbg_pc(pc), .perf_instret(retired), .ext_irq('0),
`ifdef THUMB_RESET
        .imem_addr(fetch), .imem_rdata_lo(rom(fetch)), .imem_rdata_hi(rom(fetch+4)),
        .dmem_req(req), .dmem_we(we), .dmem_be(be), .dmem_addr(addr),
        .dmem_wdata(data), .dmem_rdata('0), .dmem_ready(1'b1), .excl_strex_ok(1'b1)
`ifndef E3
        , .event_in(1'b0)
`endif
`ifdef E0PLUS
        , .ioport_rdata('0)
`endif
`elsif RT4
        .itcm_addr(fetch), .itcm_rdata0(rom(fetch)), .itcm_rdata1(rom(fetch+4)),
        .dtcm_req(req), .dtcm_we(we), .dtcm_be(be), .dtcm_addr(addr),
        .dtcm_wdata(data), .dtcm_raddr(raddr), .dtcm_rdata(ram[raddr[13:2]]), .ext_fiq(1'b0)
`else
        .ibus_paddr(fetch), .ibus_rdata0(rom(fetch)), .ibus_rdata1(rom(fetch+4)),
        .dbus_req(req), .dbus_we(we), .dbus_be(be), .dbus_paddr(addr),
        .dbus_wdata(data), .dbus_rpaddr(raddr), .dbus_rdata(ram[raddr[13:2]]), .ext_fiq(1'b0)
`ifdef M9U
        , .ibus_rdata2(rom(fetch+8)), .ibus_rdata3(rom(fetch+12))
`endif
`ifdef M9P
        `define MAX9_WIDE
`elsif M9U
        `define MAX9_WIDE
`endif
`ifdef MAX9_WIDE
        , .dbus_ready(1'b1), .strex_ok(1'b1), .snoop_valid(1'b0),
        .snoop_paddr('0), .scu_inv_all(1'b0), .pf_ready(1'b0), .pf_data('0)
`endif
`ifdef MAX0
        , .dbus_ready(1'b1), .excl_strex_ok(1'b1), .snoop_valid(1'b0),
        .snoop_paddr('0), .scu_inv_all(1'b0), .event_in(1'b0)
`endif
`ifdef PERF
        , .ibus_rdata2(rom(fetch+8))
`endif
`endif
    );

    initial begin
        int stores;
`ifdef M9P
        if ($size(dut.engine.rob)!=32 || $bits(dut.engine.rob_head)!=5) $fatal(1,"M9P ROB");
`elsif M9U
        if ($size(dut.engine.rob)!=64 || $bits(dut.engine.rob_head)!=6) $fatal(1,"M9U ROB");
`endif
        stores=0;
        for(int i=0;i<4096;i++) ram[i]=32'hffffffff;
        repeat(4) @(negedge clk);
        rst_n=1;
        repeat(256) begin
            @(negedge clk);
            if(req && we) begin
                if(stores==0 && (addr!==64 || data!==42 || be!==4'hf))
                    $fatal(1,"wrong store addr=%h data=%h be=%h",addr,data,be);
                stores++;
            end
        end
`ifndef THUMB_RESET
        if(ram[33]!==32'hfffffff9 || ram[34]!==6 || ram[35]!==27 ||
           ram[36]!==32'h1b00 || ram[37]!==32'h6000 || ram[32]!==32'hffffff07 || ram[38]!==0)
            $fatal(1,"A32 pc=%h SMUL=%h pair=%h,%h REV=%h EXT=%h STREXB=%h,%h",
                   pc,ram[33],ram[34],ram[35],ram[36],ram[37],ram[32],ram[38]);
`ifndef RT4
        if(ram[4094]!==32'hbf800000 || ram[4095]!==32'h3f800000 ||
           ram[39]!==32'h3ff8 || ram[40]!==32'h3f800000 || ram[41]!==32'h4000)
            $fatal(1,"VFP pc=%h stack=%h,%h SP=%h result=%h SP=%h",pc,ram[4094],ram[4095],ram[39],ram[40],ram[41]);
        if(stores!=13) $fatal(1,"unexpected writes %d",stores);
`else
        if(stores!=8) $fatal(1,"unexpected writes %d",stores);
`endif
`else
        if(stores!=1) $fatal(1,"unexpected writes %d",stores);
`endif
        if(!(retired>=4) || $isunknown(retired))
            $fatal(1,"stores=%d retired=%d pc=%h",stores,retired,pc);
        $display("LEGACY PASS stores=%0d retired=%0d pc=%h",stores,retired,pc);
        $finish;
    end
endmodule
