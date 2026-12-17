`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Full-Strength 2 Big + 2 Little SMP
// Module:  leg_soc_biglittle_4c
// Parameterized Transparent Heterogeneous big.LITTLE SMP Cluster:
//   - Cores 0..NUM_BIG-1        : BIG    (ENABLE_DUAL_ISSUE=1, VFPv3-D16, HW_DIV, cap=1024)
//   - Cores NUM_BIG..NUM_CORES-1: LITTLE (ENABLE_DUAL_ISSUE=0, VFPv3-D16, HW_DIV, cap=600)
//   - Unified LegSCU (1-cycle L1 D$ write-snoop + global LDREX/STREX monitor)
//   - Unified LegDIC (SGI 0..15, PPI #29 private timers, 64-bit global timer)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_soc_biglittle_4c #(
    parameter int          NUM_BIG      = 2,
    parameter int          NUM_LITTLE   = 2,
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] PERIPHBASE   = 32'h1F00_0000,
    parameter bit          ENABLE_VFP   = 1'b1,
    parameter bit          ALLOW_HW_DIV = 1'b1,
    parameter int          ROM_WORDS    = 4096,
    parameter int          SRAM_WORDS   = 16384,
    parameter string       ROM_HEX      = "sw/leg_rv_het_sched_full.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    output logic        cluster_pass,
    output logic        cluster_fail
);
    localparam int NUM_CORES = NUM_BIG + NUM_LITTLE;
    localparam int RA        = $clog2(ROM_WORDS);
    localparam int BANK_WDS  = SRAM_WORDS / 4;
    localparam int BA        = $clog2(BANK_WDS);

    (* rom_style = "distributed" *) logic [31:0] rom [0:ROM_WORDS-1];
    (* ram_style = "distributed" *) logic [31:0] ram_b0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [31:0] ram_b1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [31:0] ram_b2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [31:0] ram_b3 [0:BANK_WDS-1];

    initial begin
        for (int i = 0; i < ROM_WORDS; i++) rom[i] = 32'd0;
        if (ROM_HEX != "") $readmemh(ROM_HEX, rom);
        for (int i = 0; i < BANK_WDS; i++) begin
            ram_b0[i] = 32'd0; ram_b1[i] = 32'd0;
            ram_b2[i] = 32'd0; ram_b3[i] = 32'd0;
        end
    end

    function automatic logic [31:0] read_sram_word(input logic [31:0] pa);
        logic [BA-1:0] bw;
        bw = pa[BA+3:4];
        case (pa[3:2])
            2'd0:    return ram_b0[bw];
            2'd1:    return ram_b1[bw];
            2'd2:    return ram_b2[bw];
            default: return ram_b3[bw];
        endcase
    endfunction

    function automatic logic [31:0] merge_be(
        input logic [31:0] old_w, input logic [31:0] new_w, input logic [3:0] be
    );
        logic [31:0] r;
        r[7:0]   = be[0] ? new_w[7:0]   : old_w[7:0];
        r[15:8]  = be[1] ? new_w[15:8]  : old_w[15:8];
        r[23:16] = be[2] ? new_w[23:16] : old_w[23:16];
        r[31:24] = be[3] ? new_w[31:24] : old_w[31:24];
        return r;
    endfunction

    logic [31:0] ibus_paddr  [0:NUM_CORES-1];
    logic [31:0] ibus_r0     [0:NUM_CORES-1];
    logic [31:0] ibus_r1     [0:NUM_CORES-1];
    logic [31:0] ibus_r2     [0:NUM_CORES-1];
    logic [31:0] dbus_rpaddr [0:NUM_CORES-1];
    logic        dbus_ren    [0:NUM_CORES-1];
    logic        dbus_req    [0:NUM_CORES-1];
    logic        dbus_we     [0:NUM_CORES-1];
    logic [3:0]  dbus_be     [0:NUM_CORES-1];
    logic [31:0] dbus_paddr  [0:NUM_CORES-1];
    logic [31:0] dbus_wdata  [0:NUM_CORES-1];
    logic [31:0] dbus_rdata  [0:NUM_CORES-1];
    logic        dbus_ready  [0:NUM_CORES-1];
    logic [1:0]  wr_rr_ptr;
    logic [NUM_CORES-1:0] coh_wr_grant;

    logic [1:0]  excl_op     [0:NUM_CORES-1];
    logic [31:2] excl_paddr  [0:NUM_CORES-1];
    logic        excl_ok     [0:NUM_CORES-1];
    logic        smp_coh_en  [0:NUM_CORES-1];
    logic        snoop_val   [0:NUM_CORES-1];
    logic [31:2] snoop_pa    [0:NUM_CORES-1];
    logic        ext_irq     [0:NUM_CORES-1];
    logic        sev_out     [0:NUM_CORES-1];
    logic [31:0] perf_cyc    [0:NUM_CORES-1];
    logic [31:0] perf_inst   [0:NUM_CORES-1];
    logic [31:0] perf_dual   [0:NUM_CORES-1];
    logic [31:0] perf_dchit  [0:NUM_CORES-1];
    logic [31:0] perf_snoop  [0:NUM_CORES-1];
    logic [31:0] perf_ptw    [0:NUM_CORES-1];

    logic [NUM_CORES-1:0]       scu_wr_req, scu_excl_ok_v, scu_snoop_v, scu_smp_en_v, scu_core_rst_n;
    logic [NUM_CORES-1:0][1:0]  scu_excl_op_v;
    logic [NUM_CORES-1:0][31:0] scu_wr_pa_v;
    logic [NUM_CORES-1:0][31:2] scu_excl_pa_v;
    logic [31:2]                scu_snoop_pa_bus;
    logic                       scu_inv_all_bus;
    logic                       scu_reg_we;
    logic [7:0]                 scu_reg_addr;
    logic [31:0]                scu_reg_wdata, scu_reg_rdata;
    logic [31:0]                scu_snoop_bcasts, scu_excl_commits, scu_excl_collisions;

    logic                 scu_en, scu_inv_all;
    logic [NUM_CORES-1:0] cpu_boot_en;
    logic                 dic_dcr;
    logic                 dic_icr      [0:NUM_CORES-1];
    logic [7:0]           dic_pmr      [0:NUM_CORES-1];
    logic [31:0]          dic_iser0    [0:NUM_CORES-1];
    logic [15:0]          dic_sgi_pend [0:NUM_CORES-1][0:NUM_CORES-1];
    logic [31:0]          ptimer_load  [0:NUM_CORES-1];
    logic [31:0]          ptimer_cnt   [0:NUM_CORES-1];
    logic [2:0]           ptimer_ctrl  [0:NUM_CORES-1];
    logic                 ptimer_isr   [0:NUM_CORES-1];
    logic [63:0]          gtimer_cnt;
    logic                 gtimer_en;
    logic [31:0]          sys_mbox     [0:31];

    always_comb begin
        logic found_wr;
        coh_wr_grant = '0;
        found_wr     = 1'b0;
        for (int i = 0; i < NUM_CORES; i++) begin
            int idx;
            idx = (int'(wr_rr_ptr) + i) % NUM_CORES;
            if (!found_wr && dbus_req[idx] && dbus_we[idx] && (dbus_paddr[idx][31:28] == 4'h2)) begin
                coh_wr_grant[idx] = 1'b1;
                found_wr          = 1'b1;
            end
        end
        for (int c = 0; c < NUM_CORES; c++) begin
            dbus_ready[c]    = !(dbus_req[c] && dbus_we[c] && (dbus_paddr[c][31:28] == 4'h2)) || coh_wr_grant[c];
            scu_wr_req[c]    = coh_wr_grant[c];
            scu_wr_pa_v[c]   = dbus_paddr[c];
            scu_excl_op_v[c] = excl_op[c];
            scu_excl_pa_v[c] = excl_paddr[c];
            scu_smp_en_v[c]  = smp_coh_en[c];
            excl_ok[c]       = scu_excl_ok_v[c];
            snoop_val[c]     = scu_snoop_v[c];
            snoop_pa[c]      = scu_snoop_pa_bus;
        end
        scu_reg_we    = 1'b0;
        scu_reg_addr  = 8'd0;
        scu_reg_wdata = 32'd0;
        for (int c = 0; c < NUM_CORES; c++) begin
            if (dbus_req[c] && dbus_we[c] && dbus_paddr[c][31:8] == {PERIPHBASE[31:16], 8'h00}) begin
                scu_reg_we    = 1'b1;
                scu_reg_addr  = dbus_paddr[c][7:0];
                scu_reg_wdata = dbus_wdata[c];
            end
        end
    end

    leg_scu #(.NUM_CORES(NUM_CORES)) u_leg_scu (
        .clk                  (clk),
        .rst_n                (rst_n),
        .core_rst_n           (scu_core_rst_n),
        .core_smp_en          (scu_smp_en_v),
        .wr_valid             (scu_wr_req),
        .wr_paddr             (scu_wr_pa_v),
        .snoop_valid          (scu_snoop_v),
        .snoop_paddr          (scu_snoop_pa_bus),
        .scu_inv_all          (scu_inv_all_bus),
        .core_excl_op         (scu_excl_op_v),
        .core_excl_paddr      (scu_excl_pa_v),
        .core_excl_strex_ok   (scu_excl_ok_v),
        .reg_we               (scu_reg_we),
        .reg_addr             (scu_reg_addr),
        .reg_wdata            (scu_reg_wdata),
        .reg_rdata            (scu_reg_rdata),
        .perf_snoop_bcasts    (scu_snoop_bcasts),
        .perf_excl_commits    (scu_excl_commits),
        .perf_excl_collisions (scu_excl_collisions)
    );

    logic any_sev;
    always_comb begin
        any_sev = 1'b0;
        for (int c = 0; c < NUM_CORES; c++) any_sev |= sev_out[c];
    end

    genvar g;
    generate
        for (g = 0; g < NUM_CORES; g++) begin : gen_het_cores
            localparam bit IS_BIG = (g < NUM_BIG) ? 1'b1 : 1'b0;
            radix_max0_perf_core #(
                .CORE_ID           (g),
                .NUM_CORES         (NUM_CORES),
                .PATENT_EPOCH      (PATENT_EPOCH),
                .PERIPHBASE        (PERIPHBASE),
                .ENABLE_VFP        (ENABLE_VFP),
                .ALLOW_HW_DIV      (ALLOW_HW_DIV),
                .ENABLE_DUAL_ISSUE (IS_BIG)
            ) u_core (
                .clk(clk), .rst_n((g == 0) ? rst_n : (rst_n & cpu_boot_en[g])),
                .ibus_paddr(ibus_paddr[g]), .ibus_rdata0(ibus_r0[g]), .ibus_rdata1(ibus_r1[g]), .ibus_rdata2(ibus_r2[g]),
                .dbus_rpaddr(dbus_rpaddr[g]), .dbus_ren(dbus_ren[g]), .dbus_req(dbus_req[g]), .dbus_we(dbus_we[g]),
                .dbus_be(dbus_be[g]), .dbus_paddr(dbus_paddr[g]), .dbus_wdata(dbus_wdata[g]), .dbus_rdata(dbus_rdata[g]),
                .dbus_ready(dbus_ready[g]),
                .excl_op(excl_op[g]), .excl_paddr(excl_paddr[g]), .excl_strex_ok(excl_ok[g]),
                .smp_coherent_en(smp_coh_en[g]), .snoop_valid(snoop_val[g]), .snoop_paddr(snoop_pa[g]), .scu_inv_all(scu_inv_all),
                .ext_irq(ext_irq[g]), .ext_fiq(1'b0), .event_in(any_sev), .sev_out(sev_out[g]),
                .dbg_pc(), .dbg_cpsr(), .dbg_dual_retired(), .dbg_retire_cnt(),
                .dbg_trap_event(), .dbg_exec_pc0(), .dbg_exec_pc1(),
                .perf_cycles(perf_cyc[g]), .perf_instret(perf_inst[g]), .perf_dual_issues(perf_dual[g]),
                .perf_dcache_hits(perf_dchit[g]), .perf_snoop_inv(perf_snoop[g]), .perf_tlb_walks(perf_ptw[g])
            );
        end
    endgenerate

    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            logic [31:0] pa0, pa1, pa2;
            pa0 = {ibus_paddr[c][31:2], 2'b00};
            pa1 = pa0 + 32'd4;
            pa2 = pa0 + 32'd8;
            if (pa0[31:28] == 4'h2) begin
                ibus_r0[c] = read_sram_word(pa0);
                ibus_r1[c] = read_sram_word(pa1);
                ibus_r2[c] = read_sram_word(pa2);
            end else begin
                ibus_r0[c] = rom[pa0[RA+1:2]];
                ibus_r1[c] = rom[pa1[RA+1:2]];
                ibus_r2[c] = rom[pa2[RA+1:2]];
            end
        end
    end

    logic [31:0] dic_iar [0:NUM_CORES-1];
    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            dic_iar[c] = 32'd1023;
            ext_irq[c] = 1'b0;
            if (dic_dcr && dic_icr[c]) begin
                for (int s = 0; s < NUM_CORES; s++) begin
                    for (int id = 0; id < 16; id++) begin
                        if (dic_iar[c] == 32'd1023 && dic_sgi_pend[c][s][id] && dic_iser0[c][id]) begin
                            dic_iar[c] = {19'd0, 3'(s), 10'(id)};
                            ext_irq[c] = 1'b1;
                        end
                    end
                end
                if (dic_iar[c] == 32'd1023 && ptimer_isr[c] && dic_iser0[c][29]) begin
                    dic_iar[c] = 32'd29;
                    ext_irq[c] = 1'b1;
                end
            end
        end
    end

    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            logic [31:0] ra;
            ra = dbus_rpaddr[c];
            if (ra[31:28] == 4'h0) begin
                dbus_rdata[c] = rom[ra[RA+1:2]];
            end else if (ra[31:28] == 4'h2) begin
                logic [31:0] fw;
                fw = read_sram_word(ra);
                for (int k = 0; k < NUM_CORES; k++) begin
                    if (dbus_req[k] && dbus_we[k] && (dbus_paddr[k][31:2] == ra[31:2]))
                        fw = merge_be(fw, dbus_wdata[k], dbus_be[k]);
                end
                dbus_rdata[c] = fw;
            end else if (ra[31:16] == PERIPHBASE[31:16]) begin
                case (ra[15:8])
                    8'h00: case (ra[7:0])
                        8'h00: dbus_rdata[c] = {31'd0, scu_en};
                        8'h04: dbus_rdata[c] = {24'd0, 4'hF, 2'b00, 2'(NUM_CORES-1)};
                        8'h08: dbus_rdata[c] = {{(32-NUM_CORES){1'b0}}, cpu_boot_en};
                        8'h10: dbus_rdata[c] = scu_snoop_bcasts;
                        8'h14: dbus_rdata[c] = scu_excl_commits;
                        default: dbus_rdata[c] = 32'd0;
                    endcase
                    8'h01: case (ra[7:0])
                        8'h00: dbus_rdata[c] = {31'd0, dic_icr[c]};
                        8'h04: dbus_rdata[c] = {24'd0, dic_pmr[c]};
                        8'h0C: dbus_rdata[c] = dic_iar[c];
                        default: dbus_rdata[c] = 32'd0;
                    endcase
                    8'h02: case (ra[7:0])
                        8'h00: dbus_rdata[c] = gtimer_cnt[31:0];
                        8'h04: dbus_rdata[c] = gtimer_cnt[63:32];
                        default: dbus_rdata[c] = {31'd0, gtimer_en};
                    endcase
                    8'h06: case (ra[7:0])
                        8'h00: dbus_rdata[c] = ptimer_load[c];
                        8'h04: dbus_rdata[c] = ptimer_cnt[c];
                        8'h08: dbus_rdata[c] = {29'd0, ptimer_ctrl[c]};
                        8'h0C: dbus_rdata[c] = {31'd0, ptimer_isr[c]};
                        default: dbus_rdata[c] = 32'd0;
                    endcase
                    default: dbus_rdata[c] = 32'd0;
                endcase
            end else if (ra[31:12] == 20'h40000) begin
                dbus_rdata[c] = sys_mbox[ra[6:2]];
            end else begin
                dbus_rdata[c] = 32'd0;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scu_en      <= 1'b0;
            scu_inv_all <= 1'b0;
            wr_rr_ptr   <= 2'd0;
            cpu_boot_en <= {{(NUM_CORES-1){1'b0}}, 1'b1};
            dic_dcr     <= 1'b0;
            gtimer_cnt  <= 64'd0;
            gtimer_en   <= 1'b1;
            for (int c = 0; c < NUM_CORES; c++) begin
                dic_icr[c]     <= 1'b0;
                dic_pmr[c]     <= 8'hFF;
                dic_iser0[c]   <= 32'd0;
                ptimer_load[c] <= 32'd0;
                ptimer_cnt[c]  <= 32'd0;
                ptimer_ctrl[c] <= 3'd0;
                ptimer_isr[c]  <= 1'b0;
                for (int s = 0; s < NUM_CORES; s++) dic_sgi_pend[c][s] <= 16'd0;
            end
            for (int k = 0; k < 32; k++) sys_mbox[k] <= 32'd0;
        end else begin
            scu_inv_all <= 1'b0;
            if (|coh_wr_grant) wr_rr_ptr <= wr_rr_ptr + 2'd1;
            if (gtimer_en) gtimer_cnt <= gtimer_cnt + 64'd1;

            for (int c = 0; c < NUM_CORES; c++) begin
                if (ptimer_ctrl[c][0]) begin
                    if (ptimer_cnt[c] == 32'd0) begin
                        if (ptimer_ctrl[c][2]) ptimer_isr[c] <= 1'b1;
                        if (ptimer_ctrl[c][1]) ptimer_cnt[c] <= ptimer_load[c];
                        else                   ptimer_ctrl[c][0] <= 1'b0;
                    end else begin
                        ptimer_cnt[c] <= ptimer_cnt[c] - 32'd1;
                    end
                end
            end

            for (int c = 0; c < NUM_CORES; c++) begin
                if (dbus_req[c] && dbus_we[c] && dbus_ready[c]) begin
                    logic [31:0] wa, wd;
                    logic [3:0]  be;
                    wa = dbus_paddr[c]; wd = dbus_wdata[c]; be = dbus_be[c];
                    if (wa[31:28] == 4'h2) begin
                        logic [BA-1:0] bw;
                        bw = wa[BA+3:4];
                        case (wa[3:2])
                            2'd0:    ram_b0[bw] <= merge_be(ram_b0[bw], wd, be);
                            2'd1:    ram_b1[bw] <= merge_be(ram_b1[bw], wd, be);
                            2'd2:    ram_b2[bw] <= merge_be(ram_b2[bw], wd, be);
                            default: ram_b3[bw] <= merge_be(ram_b3[bw], wd, be);
                        endcase
                    end else if (wa[31:12] == 20'h40000) begin
                        sys_mbox[wa[6:2]] <= wd;
                    end else if (wa[31:16] == PERIPHBASE[31:16]) begin
                        case (wa[15:8])
                            8'h00: case (wa[7:0])
                                8'h00: scu_en      <= wd[0];
                                8'h08: cpu_boot_en <= wd[NUM_CORES-1:0] | {{(NUM_CORES-1){1'b0}}, 1'b1};
                                8'h0C: scu_inv_all <= 1'b1;
                                default: ;
                            endcase
                            8'h01: case (wa[7:0])
                                8'h00: dic_icr[c] <= wd[0];
                                8'h04: dic_pmr[c] <= wd[7:0];
                                8'h10: if (wd[9:0] < 10'd16) dic_sgi_pend[c][wd[11:10]][wd[3:0]] <= 1'b0;
                                default: ;
                            endcase
                            8'h02: if (wa[7:0] == 8'h08) gtimer_en <= wd[0];
                            8'h06: case (wa[7:0])
                                8'h00: begin ptimer_load[c] <= wd; ptimer_cnt[c] <= wd; end
                                8'h04: ptimer_cnt[c]  <= wd;
                                8'h08: ptimer_ctrl[c] <= wd[2:0];
                                8'h0C: if (wd[0]) ptimer_isr[c] <= 1'b0;
                                default: ;
                            endcase
                            8'h10: if (wa[7:0] == 8'h00) dic_dcr <= wd[0];
                            8'h11: if (wa[7:0] == 8'h00) dic_iser0[c] <= dic_iser0[c] | wd;
                            8'h1F: if (wa[7:0] == 8'h00) begin
                                logic [NUM_CORES-1:0] tmask;
                                case (wd[25:24])
                                    2'b00: tmask = wd[16 +: NUM_CORES];
                                    2'b01: tmask = (~(1 << c)) & ((1 << NUM_CORES) - 1);
                                    2'b10: tmask = (1 << c);
                                    default: tmask = '0;
                                endcase
                                for (int t = 0; t < NUM_CORES; t++)
                                    if (tmask[t]) dic_sgi_pend[t][c][wd[3:0]] <= 1'b1;
                            end
                            default: ;
                        endcase
                    end
                end
            end
        end
    end

    assign cluster_pass = (sys_mbox[0] == 32'hB164_C0DE);
    assign cluster_fail = (sys_mbox[0][31:16] == 16'hFA11);

    always_comb begin
        if (mon_addr[5]) mon_rdata = sys_mbox[mon_addr[4:0]];
        else case (mon_addr[4:0])
            5'h00: mon_rdata = 32'h424C_3232; // "BL22"
            5'h01: mon_rdata = {16'(PATENT_EPOCH), 8'(NUM_CORES), 6'd0, cluster_fail, cluster_pass};
            5'h02: mon_rdata = perf_cyc[0];
            5'h03: mon_rdata = perf_inst[0] + perf_inst[1] + perf_inst[2] + perf_inst[3];
            5'h04: mon_rdata = perf_dual[0] + perf_dual[1];
            5'h05: mon_rdata = scu_snoop_bcasts;
            5'h06: mon_rdata = scu_excl_commits;
            default: mon_rdata = 32'd0;
        endcase
    end
endmodule
