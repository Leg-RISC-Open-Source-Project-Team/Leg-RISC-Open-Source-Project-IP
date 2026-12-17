`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Heterogeneous AMP SoC
// Module:  leg_soc_rt4_e3
// Clean-Room Asymmetric Multiprocessing (AMP) SoC combining:
//   - Core 0: Radix-RT4 (Legv7Realtime, 2-Wide In-Order, ITCM/DTCM, 8-Region MPU, FIQ)
//   - Core 1: Radix-Embedded3 (Legv7Embedded, 3-Stage Harvard, LegVIC, Thumb-2)
//   - Shared AMP Bridge @ 0x3000_0000:
//       * 0x3000_0000..0x3000_0FFF : 4 KB Dual-Port Zero-Wait IPC Shared SRAM
//       * 0x3000_2000..0x3000_207F : Bidirectional Doorbells (E3->RT4 FIQ, RT4->E3 IRQ),
//                                    8 Hardware Atomic Spinlocks, & 16 Telemetry Mailboxes
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_soc_rt4_e3 #(
    parameter int    PATENT_EPOCH = 2026,
    parameter int    RT4_ITCM_WDS = 2048,
    parameter int    RT4_DTCM_WDS = 2048,
    parameter int    E3_ROM_WDS   = 2048,
    parameter int    E3_RAM_WDS   = 2048,
    parameter int    SHM_WDS      = 1024,
    parameter string RT4_HEX      = "sw/rt4_realtime_fw.hex",
    parameter string E3_HEX       = "sw/e3_housekeeping_fw.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [4:0]  mon_addr,
    output logic [31:0] mon_rdata,
    output logic        soc_pass,
    output logic        soc_fail
);
    localparam int RT4_IA = $clog2(RT4_ITCM_WDS);
    localparam int RT4_DA = $clog2(RT4_DTCM_WDS);
    localparam int E3_IA  = $clog2(E3_ROM_WDS);
    localparam int E3_DA  = $clog2(E3_RAM_WDS);
    localparam int SHM_A  = $clog2(SHM_WDS);

    // Private Memories
    (* rom_style = "distributed" *) logic [31:0] rt4_itcm [0:RT4_ITCM_WDS-1];
    (* ram_style = "distributed" *) logic [31:0] rt4_dtcm [0:RT4_DTCM_WDS-1];
    (* rom_style = "distributed" *) logic [31:0] e3_rom   [0:E3_ROM_WDS-1];
    (* ram_style = "distributed" *) logic [31:0] e3_ram   [0:E3_RAM_WDS-1];

    // Shared 4 KB Dual-Port AMP IPC SRAM
    (* ram_style = "distributed" *) logic [31:0] shm_ram  [0:SHM_WDS-1];

    initial begin
        for (int i = 0; i < RT4_ITCM_WDS; i++) rt4_itcm[i] = 32'd0;
        for (int i = 0; i < RT4_DTCM_WDS; i++) rt4_dtcm[i] = 32'd0;
        for (int i = 0; i < E3_ROM_WDS;   i++) e3_rom[i]   = 32'd0;
        for (int i = 0; i < E3_RAM_WDS;   i++) e3_ram[i]   = 32'd0;
        for (int i = 0; i < SHM_WDS;      i++) shm_ram[i]  = 32'd0;
        if (RT4_HEX != "") $readmemh(RT4_HEX, rt4_itcm);
        if (E3_HEX  != "") $readmemh(E3_HEX,  e3_rom);
    end

    // Shared AMP Bridge Registers
    logic        db_e3_to_rt4_fiq;
    logic        db_rt4_to_e3_irq;
    logic [1:0]  hw_spinlock [0:7];
    logic [31:0] sys_mbox [0:15];
    logic [31:0] global_cyc;
    logic [31:0] fiq_cnt, irq_cnt;

    // -------------------------------------------------------------------------
    // Core 0: Radix-RT4 (Legv7Realtime)
    // -------------------------------------------------------------------------
    logic [31:0] rt4_iaddr, rt4_ir0, rt4_ir1;
    logic [31:0] rt4_draddr, rt4_daddr, rt4_dwdata, rt4_drdata;
    logic        rt4_dreq, rt4_dwe;
    logic [3:0]  rt4_dbe;
    logic [31:0] rt4_cyc, rt4_inst, rt4_dual, rt4_mpu;

    assign rt4_ir0 = rt4_itcm[rt4_iaddr[RT4_IA+1:2]];
    assign rt4_ir1 = rt4_itcm[rt4_iaddr[RT4_IA+1:2] + 1'b1];

    radix_rt4_core #(.PATENT_EPOCH(PATENT_EPOCH)) u_rt4 (
        .clk              (clk),
        .rst_n            (rst_n),
        .itcm_addr        (rt4_iaddr),
        .itcm_rdata0      (rt4_ir0),
        .itcm_rdata1      (rt4_ir1),
        .dtcm_raddr       (rt4_draddr),
        .dtcm_req         (rt4_dreq),
        .dtcm_we          (rt4_dwe),
        .dtcm_be          (rt4_dbe),
        .dtcm_addr        (rt4_daddr),
        .dtcm_wdata       (rt4_dwdata),
        .dtcm_rdata       (rt4_drdata),
        .ext_fiq          (db_e3_to_rt4_fiq),
        .ext_irq          (1'b0),
        .dbg_pc           (),
        .dbg_cpsr         (),
        .dbg_r0           (),
        .dbg_r1           (),
        .dbg_r2           (),
        .dbg_r3           (),
        .dbg_dfsr         (),
        .dbg_dfar         (),
        .perf_cycles      (rt4_cyc),
        .perf_instret     (rt4_inst),
        .perf_dual_issues (rt4_dual),
        .perf_mpu_aborts  (rt4_mpu)
    );

    // -------------------------------------------------------------------------
    // Core 1: Radix-Embedded3 (Legv7Embedded)
    // -------------------------------------------------------------------------
    logic [31:0] e3_iaddr, e3_ir0, e3_ir1;
    logic [31:0] e3_draddr, e3_daddr, e3_dwdata, e3_drdata;
    logic        e3_dren, e3_dreq, e3_dwe;
    logic [3:0]  e3_dbe;
    logic [31:0] e3_cyc, e3_inst, e3_irqs;

    assign e3_ir0 = e3_rom[e3_iaddr[E3_IA+1:2]];
    assign e3_ir1 = e3_rom[e3_iaddr[E3_IA+1:2] + 1'b1];

    radix_embedded3_core #(.PATENT_EPOCH(PATENT_EPOCH)) u_e3 (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (e3_iaddr),
        .imem_rdata_lo (e3_ir0),
        .imem_rdata_hi (e3_ir1),
        .dmem_raddr    (e3_draddr),
        .dmem_ren      (e3_dren),
        .dmem_req      (e3_dreq),
        .dmem_we       (e3_dwe),
        .dmem_be       (e3_dbe),
        .dmem_addr     (e3_daddr),
        .dmem_wdata    (e3_dwdata),
        .dmem_rdata    (e3_drdata),
        .dmem_ready    (1'b1),
        .excl_op       (),
        .excl_paddr    (),
        .excl_strex_ok (1'b1),
        .ext_irq       ({7'd0, db_rt4_to_e3_irq}),
        .dbg_pc        (),
        .dbg_xpsr      (),
        .dbg_r0        (),
        .dbg_r1        (),
        .dbg_r2        (),
        .dbg_r3        (),
        .dbg_msp       (),
        .dbg_psp       (),
        .perf_cycles   (e3_cyc),
        .perf_instret  (e3_inst),
        .perf_irqs     (e3_irqs)
    );

    // -------------------------------------------------------------------------
    // Combinational Read Decode (Private TCM/SRAM + Shared AMP SRAM + Bridge)
    // -------------------------------------------------------------------------
    function automatic logic [31:0] read_bridge(input logic [7:0] off);
        case (off)
            8'h00: return {31'd0, db_e3_to_rt4_fiq};
            8'h08: return {31'd0, db_rt4_to_e3_irq};
            8'h30: return global_cyc;
            8'h34: return fiq_cnt;
            8'h38: return irq_cnt;
            default: begin
                if (off >= 8'h10 && off < 8'h30)
                    return {30'd0, hw_spinlock[off[4:2] & 3'd3]};
                else if (off >= 8'h40 && off < 8'h80)
                    return sys_mbox[off[5:2]];
                else
                    return 32'd0;
            end
        endcase
    endfunction

    always_comb begin
        // RT4 Read Path
        if (rt4_draddr[31:16] == 16'h0000)
            rt4_drdata = rt4_itcm[rt4_draddr[RT4_IA+1:2]];
        else if (rt4_draddr[31:16] == 16'h2000)
            rt4_drdata = rt4_dtcm[rt4_draddr[RT4_DA+1:2]];
        else if (rt4_draddr[31:12] == 20'h30000)
            rt4_drdata = shm_ram[rt4_draddr[SHM_A+1:2]];
        else if (rt4_draddr[31:8] == 24'h300020)
            rt4_drdata = read_bridge(rt4_draddr[7:0]);
        else
            rt4_drdata = 32'd0;

        // E3 Read Path
        if (e3_draddr[31:16] == 16'h0000)
            e3_drdata = e3_rom[e3_draddr[E3_IA+1:2]];
        else if (e3_draddr[31:16] == 16'h2000)
            e3_drdata = e3_ram[e3_draddr[E3_DA+1:2]];
        else if (e3_draddr[31:12] == 20'h30000)
            e3_drdata = shm_ram[e3_draddr[SHM_A+1:2]];
        else if (e3_draddr[31:8] == 24'h300020)
            e3_drdata = read_bridge(e3_draddr[7:0]);
        else
            e3_drdata = 32'd0;
    end

    // -------------------------------------------------------------------------
    // Byte-Enable Write Helper
    // -------------------------------------------------------------------------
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

    // -------------------------------------------------------------------------
    // Sequential Writes, Atomic Hardware Spinlocks, & Bidirectional Doorbells
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            db_e3_to_rt4_fiq <= 1'b0;
            db_rt4_to_e3_irq <= 1'b0;
            for (int k = 0; k < 8;  k++) hw_spinlock[k] <= 2'd0;
            global_cyc       <= 32'd0;
            fiq_cnt          <= 32'd0;
            irq_cnt          <= 32'd0;
            for (int k = 0; k < 16; k++) sys_mbox[k] <= 32'd0;
        end else begin
            global_cyc <= global_cyc + 32'd1;

            // Private DTCM / SRAM writes
            if (rt4_dreq && rt4_dwe && rt4_daddr[31:16] == 16'h2000)
                rt4_dtcm[rt4_daddr[RT4_DA+1:2]] <= merge_be(rt4_dtcm[rt4_daddr[RT4_DA+1:2]], rt4_dwdata, rt4_dbe);
            if (e3_dreq && e3_dwe && e3_daddr[31:16] == 16'h2000)
                e3_ram[e3_daddr[E3_DA+1:2]] <= merge_be(e3_ram[e3_daddr[E3_DA+1:2]], e3_dwdata, e3_dbe);

            // Shared 4 KB IPC SRAM writes (RT4 & E3 concurrent to distinct words)
            if (rt4_dreq && rt4_dwe && rt4_daddr[31:12] == 20'h30000)
                shm_ram[rt4_daddr[SHM_A+1:2]] <= merge_be(shm_ram[rt4_daddr[SHM_A+1:2]], rt4_dwdata, rt4_dbe);
            if (e3_dreq && e3_dwe && e3_daddr[31:12] == 20'h30000)
                shm_ram[e3_daddr[SHM_A+1:2]] <= merge_be(shm_ram[e3_daddr[SHM_A+1:2]], e3_dwdata, e3_dbe);

            // Bridge Writes from RT4 (Write-to-Claim Spinlocks: 1=RT4, 2=E3, 0=Free)
            if (rt4_dreq && rt4_dwe && rt4_daddr[31:8] == 24'h300020) begin
                if (rt4_daddr[7:0] == 8'h04 && rt4_dwdata[0]) db_e3_to_rt4_fiq <= 1'b0;
                if (rt4_daddr[7:0] == 8'h08 && rt4_dwdata[0]) begin
                    db_rt4_to_e3_irq <= 1'b1;
                    irq_cnt <= irq_cnt + 32'd1;
                end
                if (rt4_daddr[7:0] >= 8'h10 && rt4_daddr[7:0] < 8'h20) begin
                    logic [1:0] lid;
                    lid = rt4_daddr[3:2];
                    if (rt4_dwdata[1:0] == 2'd0)
                        hw_spinlock[lid] <= 2'd0;
                    else if (hw_spinlock[lid] == 2'd0)
                        hw_spinlock[lid] <= rt4_dwdata[1:0];
                end
                if (rt4_daddr[7:0] >= 8'h40 && rt4_daddr[7:0] < 8'h80)
                    sys_mbox[rt4_daddr[5:2]] <= rt4_dwdata;
            end

            // Bridge Writes from E3 (RT4 wins same-cycle claim tie)
            if (e3_dreq && e3_dwe && e3_daddr[31:8] == 24'h300020) begin
                if (e3_daddr[7:0] == 8'h00 && e3_dwdata[0]) begin
                    db_e3_to_rt4_fiq <= 1'b1;
                    fiq_cnt <= fiq_cnt + 32'd1;
                end
                if (e3_daddr[7:0] == 8'h0C && e3_dwdata[0]) db_rt4_to_e3_irq <= 1'b0;
                if (e3_daddr[7:0] >= 8'h10 && e3_daddr[7:0] < 8'h20) begin
                    logic [1:0] lid;
                    lid = e3_daddr[3:2];
                    if (e3_dwdata[1:0] == 2'd0)
                        hw_spinlock[lid] <= 2'd0;
                    else if (hw_spinlock[lid] == 2'd0 &&
                             !(rt4_dreq && rt4_dwe && rt4_daddr == e3_daddr && rt4_dwdata[1:0] != 2'd0))
                        hw_spinlock[lid] <= e3_dwdata[1:0];
                end
                if (e3_daddr[7:0] >= 8'h40 && e3_daddr[7:0] < 8'h80)
                    sys_mbox[e3_daddr[5:2]] <= e3_dwdata;
            end
        end
    end

    assign soc_pass = (sys_mbox[0] == 32'h5234_E301);
    assign soc_fail = (sys_mbox[0][31:16] == 16'hFA11);

    always_comb begin
        if (mon_addr[4]) mon_rdata = sys_mbox[mon_addr[3:0]];
        else case (mon_addr[3:0])
            4'h0: mon_rdata = 32'h5234_4533; // "R4E3"
            4'h1: mon_rdata = {16'(PATENT_EPOCH), 14'd0, soc_fail, soc_pass};
            4'h2: mon_rdata = global_cyc;
            4'h3: mon_rdata = rt4_inst;
            4'h4: mon_rdata = rt4_dual;
            4'h5: mon_rdata = e3_inst;
            4'h6: mon_rdata = fiq_cnt;
            4'h7: mon_rdata = irq_cnt;
            default: mon_rdata = 32'd0;
        endcase
    end

endmodule
