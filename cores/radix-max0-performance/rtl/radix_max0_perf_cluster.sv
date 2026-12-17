`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0Performance (Legv7Max)
// Module:  radix_max0_perf_cluster
// Clean-Room Dual-Core-First (1..4 Configurable, Default NUM_CORES = 2)
// Cortex-A7-Class Restricted Dual-Decode + In-Order Partial Dual-Issue
// Cache-Coherent Symmetric Multiprocessor Cluster SoC
//
// Integrated SMP Subsystems @ PERIPHBASE = 0x1F00_0000:
// - LegSCU (+0x0000): 1-Cycle Hardware L1 D$ Write-Snoop Broadcaster,
//   Multi-Core Global Exclusive Monitor, & SCU_BOOT_RELEASE (+0x0008)
// - LegDIC (+0x0100 Banked CPU Interface, +0x1000..+0x1F00 Distributor):
//   3D Per-(Target, Source, ID) SGI 0..15, PPI #29, & SPI 32..63
// - Per-CPU Private Timers (+0x0600, PPI #29) & 64-Bit Global Timer (+0x0200)
// - 96-Bit (3-Word) Zero-Bubble Multi-Port Instruction Fetch from Boot ROM
//   (0x0000_0000) & 4-Bank Pure-RAM64M Coherent Shared SRAM (0x2000_0000)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_perf_cluster #(
    parameter int          NUM_CORES    = 2,
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] PERIPHBASE   = 32'h1F00_0000,
    parameter bit          ENABLE_VFP   = 1'b1,
    parameter bit          ALLOW_HW_DIV = 1'b1,
    parameter int          ROM_WORDS    = 8192,  // 32 KB Boot ROM (2048 = 8 KB for compact FPGA)
    parameter int          SRAM_WORDS   = 16384, // 64 KB Coherent Shared RAM (4096 = 16 KB for compact FPGA)
    parameter string       ROM_HEX      = "sw/max0_perf_dual.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [31:0] ext_spi_irqs = 32'd0, // Shared Peripheral Interrupts SPI 32..63
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    output logic        cluster_pass,
    output logic        cluster_fail
);

    localparam int RA       = $clog2(ROM_WORDS);
    localparam int BANK_WDS = SRAM_WORDS / 4;
    localparam int BA       = $clog2(BANK_WDS);

    // -------------------------------------------------------------------------
    // 1. Shared Boot ROM & 4-Bank Pure-RAM64M (Distributed LUTRAM) Coherent SRAM
    // -------------------------------------------------------------------------
    (* rom_style = "distributed" *) logic [31:0] rom [0:ROM_WORDS-1];

    (* ram_style = "distributed" *) logic [7:0] ram_b0_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b0_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b0_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b0_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] ram_b1_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b1_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b1_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b1_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] ram_b2_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b2_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b2_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b2_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] ram_b3_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b3_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b3_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] ram_b3_3 [0:BANK_WDS-1];

    initial begin
        for (int i = 0; i < ROM_WORDS; i++) rom[i] = 32'd0;
        if (ROM_HEX != "") $readmemh(ROM_HEX, rom);
        for (int i = 0; i < BANK_WDS; i++) begin
            {ram_b0_3[i], ram_b0_2[i], ram_b0_1[i], ram_b0_0[i]} = 32'd0;
            {ram_b1_3[i], ram_b1_2[i], ram_b1_1[i], ram_b1_0[i]} = 32'd0;
            {ram_b2_3[i], ram_b2_2[i], ram_b2_1[i], ram_b2_0[i]} = 32'd0;
            {ram_b3_3[i], ram_b3_2[i], ram_b3_1[i], ram_b3_0[i]} = 32'd0;
        end
    end

    function automatic logic [31:0] read_sram_word(input logic [31:0] pa);
        logic [BA-1:0] bw;
        bw = pa[BA+3:4];
        case (pa[3:2])
            2'd0:    return {ram_b0_3[bw], ram_b0_2[bw], ram_b0_1[bw], ram_b0_0[bw]};
            2'd1:    return {ram_b1_3[bw], ram_b1_2[bw], ram_b1_1[bw], ram_b1_0[bw]};
            2'd2:    return {ram_b2_3[bw], ram_b2_2[bw], ram_b2_1[bw], ram_b2_0[bw]};
            default: return {ram_b3_3[bw], ram_b3_2[bw], ram_b3_1[bw], ram_b3_0[bw]};
        endcase
    endfunction

    // -------------------------------------------------------------------------
    // 2. Core Interconnect & LegSCU / LegDIC Signals
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0]       core_rst_n;
    logic [NUM_CORES-1:0][31:0] core_ibus_pa, core_ibus_r0, core_ibus_r1, core_ibus_r2;
    logic [NUM_CORES-1:0][31:0] core_dbus_rpa, core_dbus_pa, core_dbus_wdata, core_dbus_rdata;
    logic [NUM_CORES-1:0]       core_dbus_ren, core_dbus_req, core_dbus_we, core_dbus_ready;
    logic [NUM_CORES-1:0][3:0]  core_dbus_be;
    logic [NUM_CORES-1:0][1:0]  core_excl_op;
    logic [NUM_CORES-1:0][31:2] core_excl_pa;
    logic [NUM_CORES-1:0]       core_excl_ok;
    logic [NUM_CORES-1:0]       core_smp_en;
    logic [NUM_CORES-1:0]       core_snoop_valid;
    logic [31:2]                scu_snoop_paddr;
    logic                       scu_inv_all_pulse;
    logic [NUM_CORES-1:0]       core_irq, core_sev;

    logic [31:0] dbg_pc      [0:3];
    logic [31:0] perf_cycles [0:3];
    logic [31:0] perf_inst   [0:3];
    logic [31:0] perf_dual   [0:3];
    logic [31:0] perf_dchits [0:3];
    logic [31:0] perf_snoop  [0:3];
    logic [31:0] perf_ptw    [0:3];

    for (genvar g = NUM_CORES; g < 4; g++) begin : gen_tie
        assign dbg_pc[g]      = 32'd0;
        assign perf_cycles[g] = 32'd0;
        assign perf_inst[g]   = 32'd0;
        assign perf_dual[g]   = 32'd0;
        assign perf_dchits[g] = 32'd0;
        assign perf_snoop[g]  = 32'd0;
        assign perf_ptw[g]    = 32'd0;
    end

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_max0_perf_cores
        // 96-Bit (3-Word) Zero-Bubble Instruction Fetch from Boot ROM & Coherent Shared SRAM
        always_comb begin
            if (core_ibus_pa[c][31:28] == 4'h2) begin
                logic [31:0] pa0, pa1, pa2;
                pa0 = {core_ibus_pa[c][31:2], 2'b00};
                pa1 = pa0 + 32'd4;
                pa2 = pa0 + 32'd8;
                core_ibus_r0[c] = read_sram_word(pa0);
                core_ibus_r1[c] = read_sram_word(pa1);
                core_ibus_r2[c] = read_sram_word(pa2);
            end else begin
                logic [RA-1:0] iw0, iw1, iw2;
                iw0 = core_ibus_pa[c][RA+1:2];
                iw1 = iw0 + 1'b1;
                iw2 = iw0 + 2'd2;
                core_ibus_r0[c] = rom[iw0];
                core_ibus_r1[c] = rom[iw1];
                core_ibus_r2[c] = rom[iw2];
            end
        end

        radix_max0_perf_core #(
            .CORE_ID      (c),
            .NUM_CORES    (NUM_CORES),
            .PATENT_EPOCH (PATENT_EPOCH),
            .RESET_PC     (32'h0000_0000),
            .PERIPHBASE   (PERIPHBASE),
            .ENABLE_VFP   (ENABLE_VFP),
            .ALLOW_HW_DIV (ALLOW_HW_DIV)
        ) u_core (
            .clk              (clk),
            .rst_n            (core_rst_n[c]),
            .ibus_paddr       (core_ibus_pa[c]),
            .ibus_rdata0      (core_ibus_r0[c]),
            .ibus_rdata1      (core_ibus_r1[c]),
            .ibus_rdata2      (core_ibus_r2[c]),
            .dbus_rpaddr      (core_dbus_rpa[c]),
            .dbus_ren         (core_dbus_ren[c]),
            .dbus_req         (core_dbus_req[c]),
            .dbus_we          (core_dbus_we[c]),
            .dbus_be          (core_dbus_be[c]),
            .dbus_paddr       (core_dbus_pa[c]),
            .dbus_wdata       (core_dbus_wdata[c]),
            .dbus_rdata       (core_dbus_rdata[c]),
            .dbus_ready       (core_dbus_ready[c]),
            .excl_op          (core_excl_op[c]),
            .excl_paddr       (core_excl_pa[c]),
            .excl_strex_ok    (core_excl_ok[c]),
            .smp_coherent_en  (core_smp_en[c]),
            .snoop_valid      (core_snoop_valid[c]),
            .snoop_paddr      (scu_snoop_paddr),
            .scu_inv_all      (scu_inv_all_pulse),
            .ext_irq          (core_irq[c]),
            .ext_fiq          (1'b0),
            .event_in         (|core_sev),
            .sev_out          (core_sev[c]),
            .dbg_pc           (dbg_pc[c]),
            .dbg_cpsr         (),
            .dbg_dual_retired (),
            .dbg_retire_cnt   (),
            .dbg_trap_event   (),
            .dbg_exec_pc0     (),
            .dbg_exec_pc1     (),
            .perf_cycles      (perf_cycles[c]),
            .perf_instret     (perf_inst[c]),
            .perf_dual_issues (perf_dual[c]),
            .perf_dcache_hits (perf_dchits[c]),
            .perf_snoop_inv   (perf_snoop[c]),
            .perf_tlb_walks   (perf_ptw[c])
        );
    end

    // -------------------------------------------------------------------------
    // 3. LegSCU, LegDIC (GICv1-Compatible), Private Timers & Global Timer State
    // -------------------------------------------------------------------------
    logic                 scu_en;
    logic [NUM_CORES-1:0] cpu_boot_en;
    logic [31:0]          scu_snoop_bcasts;
    logic [63:0]          gtimer_cnt;
    logic                 gtimer_en;

    // Per-CPU Private Timers (PPI #29)
    logic [31:0] ptimer_load [0:NUM_CORES-1];
    logic [31:0] ptimer_cnt  [0:NUM_CORES-1];
    logic [2:0]  ptimer_ctrl [0:NUM_CORES-1]; // [2]=IRQ_EN, [1]=AUTO_RELOAD, [0]=ENABLE
    logic        ptimer_isr  [0:NUM_CORES-1];

    // LegDIC (Distributed Interrupt Controller)
    logic                 dic_dcr;
    logic [NUM_CORES-1:0] dic_icr;
    logic [7:0]           dic_pmr        [0:NUM_CORES-1];
    logic [31:0]          dic_iser0      [0:NUM_CORES-1];
    logic [31:0]          dic_iser1;
    logic [15:0]          dic_sgi_pend   [0:NUM_CORES-1][0:NUM_CORES-1];
    logic                 dic_ppi29_pend [0:NUM_CORES-1];
    logic [31:0]          dic_spi_pend;

    // Global Exclusive Monitor Table inside LegSCU
    logic [NUM_CORES-1:0]       gexcl_valid;
    logic [NUM_CORES-1:0][31:2] gexcl_addr;
    logic [31:0]                sys_mbox [0:31];
    logic [2:0]                 rr_ptr;

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_boot_rst
        assign core_rst_n[c] = rst_n & cpu_boot_en[c];
    end

    // Per-CPU Best Pending Interrupt Selection (SGI 0..15 > PPI #29 > SPI 32..63)
    logic [9:0] best_int_id  [0:NUM_CORES-1];
    logic [2:0] best_int_src [0:NUM_CORES-1];
    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            best_int_id[c]  = 10'd1023;
            best_int_src[c] = 3'd0;
            if (dic_dcr && dic_icr[c] && (dic_pmr[c] > 8'h10)) begin
                for (int s = 0; s < 16; s++) begin
                    for (int src = 0; src < NUM_CORES; src++) begin
                        if (best_int_id[c] == 10'd1023 && dic_sgi_pend[c][src][s] && dic_iser0[c][s]) begin
                            best_int_id[c]  = 10'(s);
                            best_int_src[c] = 3'(src);
                        end
                    end
                end
                if (best_int_id[c] == 10'd1023 && dic_ppi29_pend[c] && dic_iser0[c][29]) begin
                    best_int_id[c]  = 10'd29;
                    best_int_src[c] = 3'd0;
                end
                if (c == 0 && best_int_id[c] == 10'd1023) begin
                    for (int k = 0; k < 32; k++) begin
                        if (best_int_id[c] == 10'd1023 && dic_spi_pend[k] && dic_iser1[k])
                            best_int_id[c] = 10'd32 + 10'(k);
                    end
                end
            end
            core_irq[c] = (best_int_id[c] != 10'd1023);
        end
    end

    // -------------------------------------------------------------------------
    // 4. Round-Robin Write Arbiter & LegSCU Hardware Snoop Broadcast
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0] ram_wgrant;
    logic [NUM_CORES-1:0] mmio_wgrant;

    always_comb begin
        logic found_r, found_m;
        ram_wgrant  = '0;
        mmio_wgrant = '0;
        found_r     = 1'b0;
        found_m     = 1'b0;

        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            idx = (int'(rr_ptr) + off) % NUM_CORES;
            if (!found_r && core_dbus_req[idx] && core_dbus_we[idx] && core_dbus_pa[idx][31:28] == 4'h2) begin
                ram_wgrant[idx] = 1'b1;
                found_r         = 1'b1;
            end
            if (!found_m && core_dbus_req[idx] && core_dbus_we[idx] &&
                (core_dbus_pa[idx][31:28] == 4'h4 || core_dbus_pa[idx][31:16] == PERIPHBASE[31:16])) begin
                mmio_wgrant[idx] = 1'b1;
                found_m          = 1'b1;
            end
        end

        for (int c = 0; c < NUM_CORES; c++) begin
            if (core_dbus_req[c] && core_dbus_we[c]) begin
                if (core_dbus_pa[c][31:28] == 4'h2)
                    core_dbus_ready[c] = ram_wgrant[c];
                else if (core_dbus_pa[c][31:28] == 4'h4 || core_dbus_pa[c][31:16] == PERIPHBASE[31:16])
                    core_dbus_ready[c] = mmio_wgrant[c];
                else
                    core_dbus_ready[c] = 1'b1;
            end else begin
                core_dbus_ready[c] = 1'b1;
            end
        end

        // LegSCU 1-Cycle Hardware Write-Snoop Broadcast to all peer SMP cores!
        core_snoop_valid = '0;
        scu_snoop_paddr  = 30'd0;
        for (int w = 0; w < NUM_CORES; w++) begin
            if (ram_wgrant[w]) begin
                scu_snoop_paddr = core_dbus_pa[w][31:2];
                if (scu_en) begin
                    for (int j = 0; j < NUM_CORES; j++) begin
                        if (j != w) core_snoop_valid[j] = 1'b1;
                    end
                end
            end
        end

        // Global Exclusive Monitor STREX Grant
        for (int c = 0; c < NUM_CORES; c++) core_excl_ok[c] = 1'b0;
        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            logic conflict;
            idx      = (int'(rr_ptr) + off) % NUM_CORES;
            conflict = 1'b0;
            for (int w = 0; w < NUM_CORES; w++) begin
                if (ram_wgrant[w] && core_dbus_pa[w][31:2] == core_excl_pa[idx])
                    conflict = 1'b1;
            end
            for (int p = 0; p < off; p++) begin
                int pidx;
                pidx = (int'(rr_ptr) + p) % NUM_CORES;
                if (core_excl_ok[pidx] && core_excl_pa[pidx] == core_excl_pa[idx])
                    conflict = 1'b1;
            end
            if (core_excl_op[idx] == 2'b10 && gexcl_valid[idx] &&
                gexcl_addr[idx] == core_excl_pa[idx] && !conflict)
                core_excl_ok[idx] = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // 5. Coherent Data & Private-Memory-Region Read Mux
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0] icciar_read_pulse;

    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            logic [31:0] ra, rom_w, ram_w, pmr_w;
            ra = core_dbus_rpa[c];
            icciar_read_pulse[c] = core_dbus_ren[c] && (ra == (PERIPHBASE + 32'h0000_010C));

            rom_w = rom[ra[RA+1:2]];
            ram_w = read_sram_word(ra);

            // Cross-core in-flight RAM store forwarding
            for (int w = 0; w < NUM_CORES; w++) begin
                if (ram_wgrant[w] && core_dbus_pa[w][31:2] == ra[31:2]) begin
                    if (core_dbus_be[w][0]) ram_w[7:0]   = core_dbus_wdata[w][7:0];
                    if (core_dbus_be[w][1]) ram_w[15:8]  = core_dbus_wdata[w][15:8];
                    if (core_dbus_be[w][2]) ram_w[23:16] = core_dbus_wdata[w][23:16];
                    if (core_dbus_be[w][3]) ram_w[31:24] = core_dbus_wdata[w][31:24];
                end
            end

            pmr_w = 32'd0;
            if (ra[31:16] == PERIPHBASE[31:16]) begin
                case (ra[15:8])
                    // +0x0000: LegSCU
                    8'h00: case (ra[7:0])
                        8'h00: pmr_w = {31'd0, scu_en};
                        8'h04: pmr_w = {24'd0, {{(4-NUM_CORES){1'b0}}, core_smp_en}, 2'd0, 2'(NUM_CORES - 1)};
                        8'h08: pmr_w = {{(32-NUM_CORES){1'b0}}, cpu_boot_en};
                        8'h10: pmr_w = scu_snoop_bcasts;
                        default: pmr_w = 32'd0;
                    endcase
                    // +0x0100: LegDIC Banked Per-CPU Interface
                    8'h01: case (ra[7:0])
                        8'h00: pmr_w = {31'd0, dic_icr[c]};
                        8'h04: pmr_w = {24'd0, dic_pmr[c]};
                        8'h0C: pmr_w = {19'd0, best_int_src[c], best_int_id[c]};
                        default: pmr_w = 32'd0;
                    endcase
                    // +0x0200: 64-Bit Global Timer
                    8'h02: case (ra[7:0])
                        8'h00: pmr_w = gtimer_cnt[31:0];
                        8'h04: pmr_w = gtimer_cnt[63:32];
                        8'h08: pmr_w = {31'd0, gtimer_en};
                        default: pmr_w = 32'd0;
                    endcase
                    // +0x0600: Banked Per-CPU Private Timer (PPI #29)
                    8'h06: case (ra[7:0])
                        8'h00: pmr_w = ptimer_load[c];
                        8'h04: pmr_w = ptimer_cnt[c];
                        8'h08: pmr_w = {29'd0, ptimer_ctrl[c]};
                        8'h0C: pmr_w = {31'd0, ptimer_isr[c]};
                        default: pmr_w = 32'd0;
                    endcase
                    // +0x1000..+0x1100: LegDIC Distributor
                    8'h10: case (ra[7:0])
                        8'h00: pmr_w = {31'd0, dic_dcr};
                        8'h04: pmr_w = {24'd0, 3'(NUM_CORES-1), 5'b00001};
                        default: pmr_w = 32'd0;
                    endcase
                    8'h11: case (ra[7:0])
                        8'h00: pmr_w = dic_iser0[c];
                        8'h04: pmr_w = dic_iser1;
                        default: pmr_w = 32'd0;
                    endcase
                    default: pmr_w = 32'd0;
                endcase
            end

            if (ra[31:16] == PERIPHBASE[31:16])
                core_dbus_rdata[c] = pmr_w;
            else if (ra[31:28] == 4'h0)
                core_dbus_rdata[c] = rom_w;
            else if (ra[31:28] == 4'h2)
                core_dbus_rdata[c] = ram_w;
            else if (ra[31:28] == 4'h4)
                core_dbus_rdata[c] = sys_mbox[ra[6:2]];
            else
                core_dbus_rdata[c] = 32'd0;
        end
    end

    // -------------------------------------------------------------------------
    // 6. Pure-RAM64M 4-Bank Coherent Shared SRAM Synchronous Write Commit
    // -------------------------------------------------------------------------
    logic          rw_we;
    logic [1:0]    rw_bank;
    logic [3:0]    rw_be;
    logic [BA-1:0] rw_addr;
    logic [31:0]   rw_wdata;

    always_comb begin
        rw_we    = 1'b0;
        rw_bank  = 2'd0;
        rw_be    = 4'd0;
        rw_addr  = '0;
        rw_wdata = 32'd0;
        for (int c = 0; c < NUM_CORES; c++) begin
            if (ram_wgrant[c]) begin
                rw_we    = 1'b1;
                rw_bank  = core_dbus_pa[c][3:2];
                rw_be    = core_dbus_be[c];
                rw_addr  = core_dbus_pa[c][BA+3:4];
                rw_wdata = core_dbus_wdata[c];
            end
        end
    end

    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd0 && rw_be[0]) ram_b0_0[rw_addr] <= rw_wdata[7:0];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd0 && rw_be[1]) ram_b0_1[rw_addr] <= rw_wdata[15:8];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd0 && rw_be[2]) ram_b0_2[rw_addr] <= rw_wdata[23:16];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd0 && rw_be[3]) ram_b0_3[rw_addr] <= rw_wdata[31:24];

    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd1 && rw_be[0]) ram_b1_0[rw_addr] <= rw_wdata[7:0];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd1 && rw_be[1]) ram_b1_1[rw_addr] <= rw_wdata[15:8];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd1 && rw_be[2]) ram_b1_2[rw_addr] <= rw_wdata[23:16];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd1 && rw_be[3]) ram_b1_3[rw_addr] <= rw_wdata[31:24];

    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd2 && rw_be[0]) ram_b2_0[rw_addr] <= rw_wdata[7:0];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd2 && rw_be[1]) ram_b2_1[rw_addr] <= rw_wdata[15:8];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd2 && rw_be[2]) ram_b2_2[rw_addr] <= rw_wdata[23:16];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd2 && rw_be[3]) ram_b2_3[rw_addr] <= rw_wdata[31:24];

    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd3 && rw_be[0]) ram_b3_0[rw_addr] <= rw_wdata[7:0];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd3 && rw_be[1]) ram_b3_1[rw_addr] <= rw_wdata[15:8];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd3 && rw_be[2]) ram_b3_2[rw_addr] <= rw_wdata[23:16];
    always_ff @(posedge clk) if (rw_we && rw_bank == 2'd3 && rw_be[3]) ram_b3_3[rw_addr] <= rw_wdata[31:24];

    // -------------------------------------------------------------------------
    // 7. Sequential LegSCU, LegDIC, Timers & Global Exclusive Monitor Logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scu_en            <= 1'b0;
            cpu_boot_en       <= {{(NUM_CORES-1){1'b0}}, 1'b1}; // CPU0 boots first!
            scu_snoop_bcasts  <= 32'd0;
            scu_inv_all_pulse <= 1'b0;
            gtimer_cnt        <= 64'd0;
            gtimer_en         <= 1'b1;
            dic_dcr           <= 1'b0;
            dic_icr           <= '0;
            dic_iser1         <= 32'd0;
            dic_spi_pend      <= 32'd0;
            gexcl_valid       <= '0;
            rr_ptr            <= 3'd0;
            for (int c = 0; c < NUM_CORES; c++) begin
                ptimer_load[c]    <= 32'd0;
                ptimer_cnt[c]     <= 32'd0;
                ptimer_ctrl[c]    <= 3'd0;
                ptimer_isr[c]     <= 1'b0;
                dic_pmr[c]        <= 8'hFF;
                dic_iser0[c]      <= 32'h0000_FFFF; // SGIs 0..15 enabled by default
                dic_ppi29_pend[c] <= 1'b0;
                gexcl_addr[c]     <= 30'd0;
                for (int src = 0; src < NUM_CORES; src++) dic_sgi_pend[c][src] <= 16'd0;
            end
            for (int i = 0; i < 32; i++) sys_mbox[i] <= 32'd0;
        end else begin
            scu_inv_all_pulse <= 1'b0;
            rr_ptr            <= (int'(rr_ptr) + 1 >= NUM_CORES) ? 3'd0 : (rr_ptr + 3'd1);
            if (gtimer_en) gtimer_cnt <= gtimer_cnt + 64'd1;
            dic_spi_pend <= dic_spi_pend | ext_spi_irqs;

            if (rw_we && scu_en)
                scu_snoop_bcasts <= scu_snoop_bcasts + 32'd1;

            // Per-CPU Private Timers (PPI #29)
            for (int c = 0; c < NUM_CORES; c++) begin
                if (ptimer_ctrl[c][0]) begin
                    if (ptimer_cnt[c] == 32'd0) begin
                        ptimer_isr[c] <= 1'b1;
                        if (ptimer_ctrl[c][2]) dic_ppi29_pend[c] <= 1'b1;
                        if (ptimer_ctrl[c][1]) ptimer_cnt[c]  <= ptimer_load[c];
                        else                   ptimer_ctrl[c][0] <= 1'b0;
                    end else begin
                        ptimer_cnt[c] <= ptimer_cnt[c] - 32'd1;
                    end
                end
            end

            // LegDIC ICCIAR Acknowledge clears pending bit of (target, source, int_id)
            for (int c = 0; c < NUM_CORES; c++) begin
                if (icciar_read_pulse[c] && best_int_id[c] != 10'd1023) begin
                    if (best_int_id[c] < 10'd16)
                        dic_sgi_pend[c][best_int_src[c]][best_int_id[c][3:0]] <= 1'b0;
                    else if (best_int_id[c] == 10'd29)
                        dic_ppi29_pend[c] <= 1'b0;
                    else if (best_int_id[c] >= 10'd32 && best_int_id[c] < 10'd64)
                        dic_spi_pend[best_int_id[c] - 10'd32] <= 1'b0;
                end
            end

            // Global Coherent Exclusive Monitor inside LegSCU
            for (int c = 0; c < NUM_CORES; c++) begin
                if (core_excl_op[c] == 2'b01) begin
                    gexcl_valid[c] <= 1'b1;
                    gexcl_addr[c]  <= core_excl_pa[c];
                end else if (core_excl_op[c] == 2'b11) begin
                    gexcl_valid[c] <= 1'b0;
                end else if (core_excl_op[c] == 2'b10) begin
                    gexcl_valid[c] <= 1'b0;
                    if (core_excl_ok[c]) begin
                        for (int j = 0; j < NUM_CORES; j++)
                            if (j != c && gexcl_valid[j] && gexcl_addr[j] == core_excl_pa[c])
                                gexcl_valid[j] <= 1'b0;
                    end
                end
            end
            for (int w = 0; w < NUM_CORES; w++) begin
                if (ram_wgrant[w]) begin
                    for (int j = 0; j < NUM_CORES; j++)
                        if (j != w && gexcl_valid[j] && gexcl_addr[j] == core_dbus_pa[w][31:2])
                            gexcl_valid[j] <= 1'b0;
                end
            end

            // Private Memory Region & System Mailbox Writes
            for (int c = 0; c < NUM_CORES; c++) begin
                if (mmio_wgrant[c]) begin
                    logic [31:0] wa, wd;
                    wa = core_dbus_pa[c];
                    wd = core_dbus_wdata[c];
                    if (wa[31:28] == 4'h4) begin
                        sys_mbox[wa[6:2]] <= wd;
                    end else if (wa[31:16] == PERIPHBASE[31:16]) begin
                        case (wa[15:8])
                            8'h00: case (wa[7:0])
                                8'h00: scu_en            <= wd[0];
                                8'h08: cpu_boot_en       <= wd[NUM_CORES-1:0] | {{(NUM_CORES-1){1'b0}}, 1'b1};
                                8'h0C: scu_inv_all_pulse <= 1'b1;
                                default: ;
                            endcase
                            8'h01: case (wa[7:0])
                                8'h00: dic_icr[c] <= wd[0];
                                8'h04: dic_pmr[c] <= wd[7:0];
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
                            8'h11: case (wa[7:0])
                                8'h00: dic_iser0[c] <= dic_iser0[c] | wd;
                                8'h04: dic_iser1    <= dic_iser1    | wd;
                                8'h80: dic_iser0[c] <= dic_iser0[c] & ~wd;
                                8'h84: dic_iser1    <= dic_iser1    & ~wd;
                                default: ;
                            endcase
                            // +0x1F00: ICDSGIR (Software Generated Interrupt Trigger!)
                            8'h1F: if (wa[7:0] == 8'h00) begin
                                logic [NUM_CORES-1:0] tgt_mask;
                                logic [3:0]           sgi_id;
                                sgi_id = wd[3:0];
                                case (wd[25:24])
                                    2'b00:   tgt_mask = wd[16 +: NUM_CORES];
                                    2'b01:   tgt_mask = (~(1 << c)) & ((1 << NUM_CORES) - 1);
                                    2'b10:   tgt_mask = (1 << c);
                                    default: tgt_mask = '0;
                                endcase
                                for (int t = 0; t < NUM_CORES; t++) begin
                                    if (tgt_mask[t]) begin
                                        dic_sgi_pend[t][c][sgi_id] <= 1'b1;
                                    end
                                end
                            end
                            default: ;
                        endcase
                    end
                end
            end
        end
    end

    assign cluster_pass = (sys_mbox[0] == 32'hA702_CAFE);
    assign cluster_fail = (sys_mbox[0][31:16] == 16'hFA11);

    logic [31:0] total_instret, total_dual_issues, total_dchits, total_snoops, total_ptw;
    assign total_instret     = perf_inst[0]   + perf_inst[1]   + perf_inst[2]   + perf_inst[3];
    assign total_dual_issues = perf_dual[0]   + perf_dual[1]   + perf_dual[2]   + perf_dual[3];
    assign total_dchits      = perf_dchits[0] + perf_dchits[1] + perf_dchits[2] + perf_dchits[3];
    assign total_snoops      = perf_snoop[0]  + perf_snoop[1]  + perf_snoop[2]  + perf_snoop[3];
    assign total_ptw         = perf_ptw[0]    + perf_ptw[1]    + perf_ptw[2]    + perf_ptw[3];

    always_comb begin
        if (mon_addr[5]) mon_rdata = sys_mbox[mon_addr[4:0]];
        else case (mon_addr[4:0])
            5'h00: mon_rdata = 32'h4D58_3050; // "MX0P" Magic Signature!
            5'h01: mon_rdata = {16'(PATENT_EPOCH), 8'(NUM_CORES), 6'd0, cluster_fail, cluster_pass};
            5'h02: mon_rdata = perf_cycles[0];
            5'h03: mon_rdata = total_instret;
            5'h04: mon_rdata = total_dual_issues;
            5'h05: mon_rdata = perf_inst[0];
            5'h06: mon_rdata = perf_inst[1];
            5'h07: mon_rdata = perf_dual[0];
            5'h08: mon_rdata = perf_dual[1];
            5'h09: mon_rdata = total_dchits;
            5'h0A: mon_rdata = total_snoops;
            5'h0B: mon_rdata = scu_snoop_bcasts;
            5'h0C: mon_rdata = total_ptw;
            5'h0D: mon_rdata = perf_inst[2];
            5'h0E: mon_rdata = perf_inst[3];
            5'h0F: mon_rdata = perf_dual[2] + perf_dual[3];
            default: mon_rdata = 32'd0;
        endcase
    end

endmodule
