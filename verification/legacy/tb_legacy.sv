`timescale 1ns/1ps
// SPDX-License-Identifier: Apache-2.0
module tb_legacy;
    logic clk=0, rst_n=0;
    always #5 clk=~clk;
    logic [31:0] pc, retired, fetch, addr, data;
    logic [3:0] be;
    logic req, we;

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
        .dtcm_wdata(data), .dtcm_rdata('0), .ext_fiq(1'b0)
`else
        .ibus_paddr(fetch), .ibus_rdata0(rom(fetch)), .ibus_rdata1(rom(fetch+4)),
        .dbus_req(req), .dbus_we(we), .dbus_be(be), .dbus_paddr(addr),
        .dbus_wdata(data), .dbus_rdata('0), .ext_fiq(1'b0)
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
        repeat(4) @(negedge clk);
        rst_n=1;
        repeat(128) begin
            @(negedge clk);
            if(req && we) begin
                if(addr!==64 || data!==42 || be!==4'hf)
                    $fatal(1,"wrong store addr=%h data=%h be=%h",addr,data,be);
                stores++;
            end
        end
        if(stores!=1 || !(retired>=4) || $isunknown(retired))
            $fatal(1,"stores=%d retired=%d pc=%h",stores,retired,pc);
        $display("LEGACY PASS stores=%0d retired=%0d pc=%h",stores,retired,pc);
        $finish;
    end
endmodule
