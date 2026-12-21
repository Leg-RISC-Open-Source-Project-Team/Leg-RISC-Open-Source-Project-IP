`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
module tb_performance;
    import legv7_pkg::*;
`ifdef BASE_MAX9
    `define ENGINE dut.u_radix_max9
    localparam int TAG_W=4;
`else
    `define ENGINE dut.engine
`ifdef ULTRA
    localparam int TAG_W=6;
`else
    localparam int TAG_W=5;
`endif
`endif

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [31:0] ibus_paddr, ibus_rdata0, ibus_rdata1;
    logic [31:0] dbus_rpaddr, dbus_paddr, dbus_wdata, dbus_rdata;
    logic        dbus_req, dbus_we;
    logic [3:0]  dbus_be;
    logic        ext_irq = 1'b0, ext_fiq = 1'b0;
    logic [31:0] dbg_pc, dbg_cpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_s0, dbg_s1, dbg_s2, dbg_dfsr, dbg_dfar;
    logic [31:0] perf_cycles, perf_instret, perf_dual_retires, perf_ooo_execs, perf_bp_hits, perf_tlb_walks;

    logic [31:0] pf_addr, pf_fills, pf_uses;
    logic [127:0] pf_data;
    logic pf_req;
    logic [31:0] word2,word3;
    logic dbus_ren;
    logic rd_valid,rd_rsp_ready,rd_ready=0,rd_rsp_valid=0;
    localparam int MID_W = TAG_W==6 ? 3 : 2;
    logic [MID_W-1:0] rd_id,rd_rsp_id=0;
    logic [31:0] rd_addr,rd_rsp_data=0;
    logic [31:0] ram     [0:65535];
    logic [31:0] vec_ram [0:1023];

`ifdef BASE_MAX9
    assign pf_fills=0;
    assign pf_uses=0;
    radix_max9_core #(
`elsif ULTRA
    radix_max9_ultra_core #(
`else
    radix_max9_performance_core #(
`endif
`ifdef SYNC_TEST
.SYNC_DMEM(1),
`endif
`ifdef LSU_TEST
.OOO_RAM(1),
`elsif BENCH_OOO
.OOO_RAM(1),
`endif
.PATENT_EPOCH(2026), .RESET_PC(32'h4000_0000)) dut (
`ifdef ULTRA
        .ibus_rdata2(word2), .ibus_rdata3(word3),
`endif
`ifndef BASE_MAX9
        .dbus_ren,.rd_valid,.rd_ready,.rd_addr,.rd_id,.rd_rsp_valid,.rd_rsp_ready,.rd_rsp_id,.rd_rsp_data,
        .dbus_ready(1'b1), .snoop_valid(1'b0), .snoop_paddr(30'd0),
        .scu_inv_all(1'b0), .strex_ok(1'b1),
        .pf_req, .pf_addr, .pf_ready(pf_req && pf_addr[31:18]==14'h1000),
        .pf_data, .pf_fills, .pf_uses,
`endif
        .clk(clk), .rst_n(rst_n), .ibus_paddr(ibus_paddr), .ibus_rdata0(ibus_rdata0), .ibus_rdata1(ibus_rdata1),
        .dbus_rpaddr(dbus_rpaddr), .dbus_req(dbus_req), .dbus_we(dbus_we), .dbus_be(dbus_be), .dbus_paddr(dbus_paddr),
        .dbus_wdata(dbus_wdata), .dbus_rdata(dbus_rdata), .ext_irq(ext_irq), .ext_fiq(ext_fiq), .dbg_pc(dbg_pc),
        .dbg_cpsr(dbg_cpsr), .dbg_r0(dbg_r0), .dbg_r1(dbg_r1), .dbg_r2(dbg_r2), .dbg_r3(dbg_r3), .dbg_s0(dbg_s0),
        .dbg_s1(dbg_s1), .dbg_s2(dbg_s2), .dbg_dfsr(dbg_dfsr), .dbg_dfar(dbg_dfar), .perf_cycles(perf_cycles),
        .perf_instret(perf_instret), .perf_dual_retires(perf_dual_retires), .perf_ooo_execs(perf_ooo_execs),
        .perf_bp_hits(perf_bp_hits), .perf_tlb_walks(perf_tlb_walks));

    function automatic logic [31:0] rd32(input logic [31:0] a);
        if (a[31:18] == 14'h1000)      return ram[a[17:2]];
        else if (a[31:12] == 20'h0)    return vec_ram[a[11:2]];
        else                           return 32'd0;
    endfunction
    always_comb begin
        for(int i=0;i<4;i++) pf_data[32*i+:32]=rd32(pf_addr+4*i);
        word2 = rd32(ibus_paddr+8); word3 = rd32(ibus_paddr+12);
        ibus_rdata0 = rd32({ibus_paddr[31:2], 2'b00});
        ibus_rdata1 = rd32({ibus_paddr[31:2], 2'b00} + 32'd4);
`ifndef SYNC_TEST
        dbus_rdata  = rd32({dbus_rpaddr[31:2], 2'b00});
`endif
    end
`ifdef SYNC_TEST
    always_ff @(posedge clk) begin
        if(dbus_ren) dbus_rdata <= rd32(dbus_rpaddr);
        else dbus_rdata <= 'x;
    end
`endif
    always_ff @(posedge clk) begin
        if (rst_n && dbus_req && dbus_we) begin
            if (dbus_paddr[31:18] == 14'h1000) begin
                if (dbus_be[0]) ram[dbus_paddr[17:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) ram[dbus_paddr[17:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) ram[dbus_paddr[17:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) ram[dbus_paddr[17:2]][31:24] <= dbus_wdata[31:24];
            end else if (dbus_paddr[31:12] == 20'h0) begin
                if (dbus_be[0]) vec_ram[dbus_paddr[11:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) vec_ram[dbus_paddr[11:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) vec_ram[dbus_paddr[11:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) vec_ram[dbus_paddr[11:2]][31:24] <= dbus_wdata[31:24];
            end
        end
    end

`ifdef DIV_TEST
    `include "divide.svh"
`elsif LSU_TEST
    `include "lsu.svh"
`elsif BENCHMARK
    `include "benchmark/monitor.svh"
`else
    int fd;
    string g_mhex, g_vhex, g_outf;

    // Exclude at least 32 warm-up instructions. Match the same
    // retirement phase at both boundaries. No loops or memory latency.
    int latency, remaining, stalls;
    logic [15:0] lfsr;
    always @(negedge clk) begin
        if (!rst_n) begin
            remaining=0; stalls=0; lfsr=16'hace1;
            `ENGINE.sim_wait=0;
        end else if(`ENGINE.sim_access) begin
            if(!`ENGINE.sim_wait) begin
                remaining=latency<0 ? int'(lfsr[5:0]) : latency;
                lfsr={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
            end
            `ENGINE.sim_wait=remaining>0;
            if(remaining>0) begin remaining--; stalls++; end
        end else `ENGINE.sim_wait=0;
    end

    int max_issued, max_rob, max_dispatch;
    int start_ir, start_cycle, window_cycles, peak_width, last_count;
    always @(negedge clk) begin
        if (!rst_n) begin
            max_dispatch=0; max_issued = 0; max_rob = 0;
            start_cycle = -1;
            window_cycles = -1;
            peak_width = 0;
            last_count = 0;
        end else begin
            if (`ENGINE.dispatched_width>max_dispatch) max_dispatch=`ENGINE.dispatched_width;
            if (`ENGINE.issued_width>max_issued) max_issued=`ENGINE.issued_width;
            if (`ENGINE.rob_count>max_rob) max_rob=`ENGINE.rob_count;
            if (`ENGINE.rob_count>(1<<TAG_W) || `ENGINE.issued_width>6) $fatal(1,"issue/ROB overflow");
            if (perf_instret-last_count > peak_width) peak_width = perf_instret-last_count;
            if (perf_instret>=32 && start_cycle<0) begin
                start_cycle = perf_cycles;
                start_ir = perf_instret;
            end
            if (start_cycle>=0 && perf_instret-start_ir==1024) window_cycles = perf_cycles-start_cycle;
            last_count = perf_instret;
        end
    end

    task automatic rec(input int step, input logic [31:0] epc, input logic [31:0] r [0:15], input logic [31:0] psr,
                       input logic [31:0] s [0:31], input logic [31:0] fnzcv, input int dual);
        $fwrite(fd, "{\"step\":%0d,\"exec_pc\":%0d,\"r\":[", step, epc);
        for (int i = 0; i < 15; i++) $fwrite(fd, "%0d,", r[i]);
        $fwrite(fd, "%0d],\"psr\":%0d,\"s\":[", r[15], psr);
        for (int i = 0; i < 31; i++) $fwrite(fd, "%0d,", s[i]);
        $fwrite(fd, "%0d],\"fpscr\":%0d,\"dual\":%0d}\n", s[31], fnzcv, dual);
    endtask
    task automatic sample(output logic [31:0] r [0:15], output logic [31:0] psr, output logic [31:0] s [0:31], output logic [31:0] fz);
        for (int i = 0; i < 15; i++) r[i] = `ENGINE.read_banked_gpr(i[3:0], `ENGINE.cpsr_mode, `ENGINE.cpsr_t, `ENGINE.arch_pc);
        r[15] = `ENGINE.arch_pc;
        psr   = `ENGINE.dbg_cpsr;
        for (int i = 0; i < 32; i++) s[i] = `ENGINE.vfp_s[i];
        fz = {`ENGINE.fpscr_nzcv,`ENGINE.fpscr_low};
    endtask

    task automatic run_one(input logic [31:0] halt_pc, input int max_steps);
        int step, guard;
        logic [31:0] packet_pc[0:3], packet_res[0:3], packet_hi[0:3], packet_seq[0:3];
        logic [3:0]  packet_rd[0:3], packet_nzcv[0:3], packet_fpscr_nzcv[0:3];
        logic [4:0]  packet_fp_exc[0:3];
        logic        packet_q[0:3], packet_cpass[0:3], packet_vfp_wr[0:3], packet_vfp_wr64[0:3], packet_fpscr_wr[0:3];
        leg_uop_t    packet_uop[0:3];
        logic [31:0] prev_ir, pc0, pc1, mid_psr, cur_psr;
        logic [31:0] mid_r [0:15];
        logic [31:0] cur_r [0:15];
        logic [31:0] mid_s [0:31];
        logic [31:0] cur_s [0:31];
        logic [31:0] mid_f, cur_f;
        for (int i = 0; i < 65536; i++) ram[i] = 32'd0;
        for (int i = 0; i < 1024; i++) vec_ram[i] = 32'd0;
        $readmemh(g_mhex, ram);
        $readmemh(g_vhex, vec_ram);
        fd = $fopen(g_outf, "w");
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #1 rst_n = 1'b1;
        `ENGINE.svc_sp = 32'h4002_0000;
        #1;
        step = 0; guard = 0;
        prev_ir = `ENGINE.perf_instret;
        sample(cur_r, cur_psr, cur_s, cur_f);
        rec(0, 32'hFFFF_FFFF, cur_r, cur_psr, cur_s, cur_f, 0);
        while (step < max_steps && cur_r[15] != halt_pc && guard < 200000) begin
            logic emitted;
            logic [31:0] last_epc;
            @(negedge clk);
            begin
                logic [TAG_W-1:0] h0, h1;
                for (int k=0;k<4;k++) begin
                    logic [TAG_W-1:0] idx;
                    idx = `ENGINE.rob_head + TAG_W'(k);
                    packet_uop[k]   = `ENGINE.rob[idx].uop;
                    packet_pc[k]    = `ENGINE.rob[idx].uop.pc;
                    packet_rd[k]    = `ENGINE.rob[idx].uop.rd;
                    packet_res[k]   = `ENGINE.rob[idx].res_lo;
                    packet_hi[k]    = `ENGINE.rob[idx].res_hi;
                    packet_seq[k]   = `ENGINE.rob[idx].seq_pc;
                    packet_nzcv[k]       = `ENGINE.rob[idx].res_nzcv;
                    packet_q[k]          = `ENGINE.rob[idx].res_q;
                    packet_cpass[k]      = `ENGINE.rob[idx].cond_pass;
                    packet_vfp_wr[k]     = `ENGINE.rob[idx].vfp_wr;
                    packet_vfp_wr64[k]   = `ENGINE.rob[idx].vfp_wr64;
                    packet_fp_exc[k]     = `ENGINE.rob[idx].fp_exc;
                    packet_fpscr_wr[k]   = `ENGINE.rob[idx].fpscr_wr;
                    packet_fpscr_nzcv[k] = `ENGINE.rob[idx].res_fpscr_nzcv;
                end
                h0 = `ENGINE.rob_head;
                h1 = `ENGINE.rob_head + TAG_W'(1);
                pc0 = `ENGINE.rob[h0].uop.pc;
                pc1 = `ENGINE.rob[h1].uop.pc;
                for (int i = 0; i < 15; i++) mid_r[i] = `ENGINE.read_banked_gpr(i[3:0], `ENGINE.cpsr_mode, `ENGINE.cpsr_t, `ENGINE.arch_pc);
                for (int i = 0; i < 32; i++) mid_s[i] = `ENGINE.vfp_s[i];
                mid_f = {`ENGINE.fpscr_nzcv,`ENGINE.fpscr_low};
                if (`ENGINE.rob_count > 4'd0 && `ENGINE.rob[h0].busy && `ENGINE.rob[h0].ready) begin
                    logic [3:0] m_nzcv; logic m_q, m_t; logic [7:0] m_it; logic [31:0] m_pc;
                    leg_uop_t hu0;
                    hu0    = `ENGINE.rob[h0].uop;
                    m_nzcv = `ENGINE.cpsr_nzcv; m_q = `ENGINE.cpsr_q; m_t = `ENGINE.cpsr_t;
                    m_it   = (`ENGINE.cpsr_t && it_is_active(`ENGINE.cpsr_it) && hu0.uclass != UOP_IT) ? it_advance(`ENGINE.cpsr_it) : `ENGINE.cpsr_it;
                    m_pc   = `ENGINE.rob[h0].seq_pc;
                    if (`ENGINE.rob[h0].cond_pass) begin
                        if (hu0.uclass == UOP_IT) m_it = hu0.sysm;
                        if (hu0.mem_wb && (hu0.uclass inside {UOP_LOAD, UOP_STORE}) &&
                            !(hu0.rd_write && hu0.rn == hu0.rd) && hu0.rn < 4'd15)
                            mid_r[hu0.rn] = `ENGINE.rob[h0].res_hi;
                        if (hu0.rd_write && hu0.rd < 4'd15) mid_r[hu0.rd] = `ENGINE.rob[h0].res_lo;
                        if (hu0.uclass == UOP_MULL && hu0.ra < 4'd15) mid_r[hu0.ra] = `ENGINE.rob[h0].res_hi;
                        if (`ENGINE.rob[h0].vfp_wr64) begin
                            mid_s[{hu0.vfp_vd[4:1], 1'b0}] = `ENGINE.rob[h0].res_lo;
                            mid_s[{hu0.vfp_vd[4:1], 1'b1}] = `ENGINE.rob[h0].res_hi;
                        end else if (`ENGINE.rob[h0].vfp_wr) begin
                            mid_s[hu0.vfp_vd] = `ENGINE.rob[h0].res_lo;
                        end
                        mid_f[4:0] |= `ENGINE.rob[h0].fp_exc;
                        if (`ENGINE.rob[h0].fpscr_wr) mid_f[31:28] = `ENGINE.rob[h0].res_fpscr_nzcv;
                        if (hu0.set_flags && !(hu0.rd_write && hu0.rd == 4'd15)) m_nzcv = `ENGINE.rob[h0].res_nzcv;
                        if (hu0.uclass==UOP_MISC || (hu0.uclass==UOP_MUL && hu0.sub_op==4))
                            m_q |= `ENGINE.rob[h0].res_q;
                        if (hu0.uclass == UOP_BRANCH || hu0.uclass == UOP_BX) begin
                            if (hu0.branch_link) mid_r[14] = `ENGINE.rob[h0].res_lo;
                            m_pc = `ENGINE.rob[h0].target_pc; m_t = `ENGINE.rob[h0].target_t;
                        end else if (`ENGINE.rob[h0].is_ctrl_redirect) begin
                            m_pc = `ENGINE.rob[h0].target_pc; m_t = `ENGINE.rob[h0].target_t;
                        end
                    end
                    mid_r[15] = m_pc;
                    mid_psr   = {m_nzcv, m_q, m_it[1:0], 9'd0, m_it[7:2], 1'b0, `ENGINE.cpsr_a, `ENGINE.cpsr_i, `ENGINE.cpsr_f, m_t, `ENGINE.cpsr_mode};
                end
            end
            @(posedge clk); #1;
            guard++;
            emitted = 1'b0;
            if (`ENGINE.perf_instret > prev_ir + 2) begin
                int width;
                width = `ENGINE.perf_instret-prev_ir;
                if (width>4) $fatal(1,"retirement overflow");
                prev_ir = `ENGINE.perf_instret;
                // Reconstruct intermediate states for 3-wide / 4-wide commit packets.
                // Use the real architectural snapshot for the final instruction.
                begin
                    logic [31:0] wr[0:15];
                    logic [31:0] ws[0:31];
                    logic [31:0] wf;
                    logic [3:0]  w_nzcv;
                    logic        w_q;
                    for (int i = 0; i < 15; i++) wr[i] = cur_r[i];
                    for (int i = 0; i < 32; i++) ws[i] = cur_s[i];
                    wf     = cur_f;
                    w_nzcv = cur_psr[31:28];
                    w_q    = cur_psr[27];
                    for (int k = 0; k < width - 1; k++) begin
                        leg_uop_t pk;
                        logic [31:0] w_psr;
                        pk = packet_uop[k];
                        if (packet_cpass[k]) begin
                            if (pk.mem_wb && (pk.uclass inside {UOP_LOAD, UOP_STORE}) &&
                                !(pk.rd_write && pk.rn == pk.rd) && pk.rn < 4'd15)
                                wr[pk.rn] = packet_hi[k];
                            if (pk.rd_write && pk.rd < 4'd15) wr[pk.rd] = packet_res[k];
                            if (pk.uclass == UOP_MULL && pk.ra < 4'd15) wr[pk.ra] = packet_hi[k];
                            if (packet_vfp_wr64[k]) begin
                                ws[{pk.vfp_vd[4:1], 1'b0}] = packet_res[k];
                                ws[{pk.vfp_vd[4:1], 1'b1}] = packet_hi[k];
                            end else if (packet_vfp_wr[k]) begin
                                ws[pk.vfp_vd] = packet_res[k];
                            end
                            wf[4:0] |= packet_fp_exc[k];
                            if (packet_fpscr_wr[k]) wf[31:28] = packet_fpscr_nzcv[k];
                            if (pk.set_flags && !(pk.rd_write && pk.rd == 4'd15)) w_nzcv = packet_nzcv[k];
                            if (pk.uclass == UOP_MISC || (pk.uclass == UOP_MUL && pk.sub_op == 4)) w_q |= packet_q[k];
                        end
                        wr[15] = packet_seq[k];
                        w_psr  = {w_nzcv, w_q, cur_psr[26:0]};
                        step++;
                        rec(step, packet_pc[k], wr, w_psr, ws, wf, k + 1);
                    end
                end
                sample(cur_r,cur_psr,cur_s,cur_f);
                step++;
                rec(step,packet_pc[width-1],cur_r,cur_psr,cur_s,cur_f,width);
                emitted=1; last_epc=packet_pc[width-1];
            end else if (`ENGINE.perf_instret == prev_ir + 32'd2) begin
                prev_ir = `ENGINE.perf_instret;
                step++; rec(step, pc0, mid_r, mid_psr, mid_s, mid_f, 1);
                if (mid_r[15] == halt_pc || pc1 == halt_pc) break;
                step++; sample(cur_r, cur_psr, cur_s, cur_f); rec(step, pc1, cur_r, cur_psr, cur_s, cur_f, 2);
                emitted = 1'b1; last_epc = pc1;
            end else if (`ENGINE.perf_instret == prev_ir + 32'd1) begin
                prev_ir = `ENGINE.perf_instret;
                step++; sample(cur_r, cur_psr, cur_s, cur_f); rec(step, pc0, cur_r, cur_psr, cur_s, cur_f, 0);
                emitted = 1'b1; last_epc = pc0;
            end
            if (emitted && cur_r[15] == last_epc) break;
        end
        $display("STALL %s %0d",g_outf,stalls);
        $display("FRONT %s %0d %0d %0d %0d %0d",g_outf,`ENGINE.branches,`ENGINE.redirects,`ENGINE.tagged_hits,pf_fills,pf_uses);
        $display("PACKETS %s %0d %0d",g_outf,`ENGINE.perf_quad_packets,`ENGINE.perf_dispatch_packets);
        $display("DISPATCH %s %0d",g_outf,max_dispatch);
        $display("BACKEND %s %0d %0d %0d",g_outf,max_issued,max_rob,`ENGINE.perf_ooo_execs);
        $display("PRESSURE %s rob=%0d mshr=%0d sb=%0d iq=%0d stop=%0d", g_outf,
                `ENGINE.rob_full,`ENGINE.mshr_full,`ENGINE.sb_full,`ENGINE.iq_bank_full,`ENGINE.lsu_stop_cycles);
        $display("RESULT %s %0d %0d %0d %0d",g_outf,step,`ENGINE.perf_cycles,window_cycles,peak_width);
        $fclose(fd);
        // Allow the last registered write to reach the memory array.
        @(posedge clk); #1;
        fd=$fopen({g_outf,".mem"},"w");
        if (!fd) $fatal(1,"memory dump open failed");
        for(int k=0;k<1024;k++) $fwrite(fd,"%08x\n",vec_ram[k]);
        for(int k=0;k<65536;k++) $fwrite(fd,"%08x\n",ram[k]);
        $fclose(fd);
    endtask

    // Direct the architectural state at reset, then execute real A32 words.
    task automatic exception_case(input int vector, input int slot);
        int pos, peak, cycles;
        logic [31:0] saved, lr, psr, expect_lr;
        rst_n=0; ext_irq=0;
        repeat(3) @(posedge clk);
        #1;
        ram[0]=32'he3a00101; // mov r0,#0x40000000
        for(int i=1;i<320;i++) ram[i]=32'he5904000; // ldr r4,[r0]
        pos=192+slot;
        case(vector)
            4: ram[pos]=32'he1400070; // reserved HVC in this profile
            8: ram[pos]=32'hef000001; // svc #1
            16: ram[pos]=32'he5914000; // unmapped [r1]
            default: ;
        endcase
        ram[pos+1]=32'he3a03055;
        ram[pos+2]=32'he5803000;
        if(vector==12 || vector==16) begin
            ram['h1400]=(vector==16)?32'h40000c02:0;
            ram['h1000]=0;
            `ENGINE.cp15_ttbr0=32'h40004000;
            `ENGINE.cp15_dacr=3;
            `ENGINE.cp15_sctlr=1;
        end
        if(vector==24) `ENGINE.cpsr_i=0;
        rst_n=1;
        #1;
        saved=`ENGINE.pack_cpsr();
        expect_lr=32'h40000000+4*pos+((vector==16)?8:4);
        if(vector==12) expect_lr=32'h40000004;
        cycles=0; peak=0;
        while(`ENGINE.arch_pc!=vector && cycles<1200) begin
            @(negedge clk);
            cycles++;
            if(`ENGINE.cp15_sctlr[0] && pf_req) $fatal(1,"MMU speculative fetch");
            if(`ENGINE.rob_count>peak) peak=`ENGINE.rob_count;
            if(vector==24 && !ext_irq && peak==(1<<TAG_W)) begin
                ext_irq=1;
                expect_lr=`ENGINE.fetch_pc+4;
            end
        end
        if(cycles>=1200 || (vector!=12 && peak!=(1<<TAG_W)))
            $fatal(1,"vector=%0d peak=%0d PC=%h",vector,peak,`ENGINE.arch_pc);
        case(vector)
            4: begin lr=`ENGINE.und_lr; psr=`ENGINE.spsr_und; end
            8: begin lr=`ENGINE.svc_lr; psr=`ENGINE.spsr_svc; end
            24: begin lr=`ENGINE.irq_lr; psr=`ENGINE.spsr_irq; end
            default: begin lr=`ENGINE.abt_lr; psr=`ENGINE.spsr_abt; end
        endcase
        if(lr!==expect_lr || psr!==saved || `ENGINE.rob_count!==0 ||
           `ENGINE.frat_v!==0 || dbg_r3!==0 || ram[0]!==32'he3a00101)
            $fatal(1,"vector=%0d LR=%h expected=%h SPSR=%h expected=%h",vector,lr,expect_lr,psr,saved);
        if(vector==12 && (`ENGINE.cp15_ifar!==32'h40000000 || `ENGINE.cp15_ifsr!==5))
            $fatal(1,"prefetch abort syndrome");
        if(vector==16 && (dbg_dfar!==0 || dbg_dfsr[3:0]!==5)) $fatal(1,"data abort syndrome");
        for(int i=0;i<15;i++) if(`ENGINE.rat_v[i]!==0) $fatal(1,"RAT");
        for(int i=0;i<32;i++) if(`ENGINE.vrat_v[i]!==0) $fatal(1,"VRAT");
        for(int i=0;i<(1<<TAG_W);i++) if(`ENGINE.rob[i].busy!==0) $fatal(1,"ROB");
        $display("EXCEPTION PASS %0d %0d %0d",vector,slot,peak);
        ext_irq=0;
    endtask

    task automatic branch_stress;
        int cycles, prev_miss, prev_ret, lost, gaps, pending;
        rst_n=0;
        repeat(3) @(posedge clk);
        #1;
        ram[0]=32'he3a00a01; // mov r0,#4096
        ram[1]=32'he3a01001; // seed
        ram[2]=32'he0211681; // eor r1,r1,r1,lsl #13
        ram[3]=32'he02118a1; // eor r1,r1,r1,lsr #17
        ram[4]=32'he0211281; // eor r1,r1,r1,lsl #5
        ram[5]=32'he3110001; // tst r1,#1
        ram[6]=32'h0a000000; // beq +8
        ram[7]=32'he2822001; // add r2,r2,#1
        ram[8]=32'he2500001; // subs r0,r0,#1
        ram[9]=32'h1afffff7; // bne word 2
        ram[10]=32'heafffffe;
        rst_n=1;
        cycles=0; prev_miss=0; prev_ret=0; lost=0; gaps=0; pending=0;
        while(`ENGINE.arch_pc!=32'h40000028 && cycles<100000) begin
            @(negedge clk);
            cycles++;
            if(pending!=0 && prev_ret!=perf_instret) begin
                lost+=cycles-pending-1;
                gaps++;
                pending=0;
            end
            if(`ENGINE.redirects!=prev_miss) pending=cycles;
            prev_miss=`ENGINE.redirects;
            prev_ret=perf_instret;
        end
        if(cycles>=100000 || dbg_r1!==32'h9d2ab30a || dbg_r2!==32'd2123 ||
           `ENGINE.branches!=8192 || !gaps) $fatal(1,"stress cycles=%d state=%h ones=%d branches=%d",cycles,dbg_r1,dbg_r2,`ENGINE.branches);
        $display("STRESS %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",cycles,
            `ENGINE.branches,`ENGINE.redirects,`ENGINE.tagged_hits,
            `ENGINE.bank_hits[1],`ENGINE.bank_hits[2],`ENGINE.bank_hits[3],
            `ENGINE.bank_hits[4],`ENGINE.bank_hits[5],lost,gaps);
    endtask

    initial begin
        string listf;
        int lf, maxs, n;
        logic [31:0] halt;
        if (!$value$plusargs("LIST=%s", listf)) listf = "cases.txt";
        lf = $fopen(listf, "r");
        while (!$feof(lf)) begin
            n = $fscanf(lf, "%s %s %s %h %d %d\n", g_mhex, g_vhex, g_outf, halt, maxs, latency);
            if (n == 6) run_one(halt, maxs);
        end
        $fclose(lf);
        latency=0;
`ifndef BASE_MAX9
        branch_stress();
        for(int slot=1;slot<=3;slot++) begin
            exception_case(4,slot);
            exception_case(8,slot);
            exception_case(16,slot);
        end
        exception_case(12,0);
        exception_case(24,0);
`endif
        $finish;
    end
`endif
endmodule
