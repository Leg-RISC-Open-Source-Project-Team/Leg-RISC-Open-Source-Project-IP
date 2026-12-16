`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-4
// File:    embedded3_soc.sv
// Vendor-Neutral Standalone Minimal SoC Wrapper for Legv7Embedded ("Radix-Embedded3")
//
// Features:
// - 100% Vendor-Neutral Synthesizable SystemVerilog-2012 (Zero Xilinx/Intel
//   primitives: directly portable across Vivado, Quartus Prime Pro Arria 10
//   10AX115H, Verilator, and ASIC flows)
// - Parameterizable Harvard Dual-Port Unified Tightly-Coupled SRAM
//   (SEPARATE_DMEM = 0, default) or Split Harvard IMEM + DMEM (SEPARATE_DMEM = 1)
// - Cycle-exact Hardware IPC Benchmark Window ([0x708] start -> [0x70C] stop)
// - Hardware Result Mailbox ([0x700] mbox0, [0x704] mbox1) & Telemetry Mux
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module embedded3_soc #(
    parameter int          PATENT_EPOCH  = 2026,
    parameter logic [31:0] INIT_VTOR     = 32'h0000_0000,
    parameter int          MEM_WORDS     = 512,
    parameter bit          SEPARATE_DMEM = 1'b0,
    parameter logic [31:0] DMEM_BASE     = 32'h2000_0000,
    parameter string       HEX_FILE      = "sw/baremetal/embedded3_rom.hex"
)(
    input  logic        clk,
    input  logic        rst_n,

    // External Interrupt Lines (IRQ0..IRQ7 -> LegVIC vectors #16..#23)
    input  logic [7:0]  ext_irq,

    // Optional Telemetry / Debug Readback Port
    input  logic [3:0]  mon_addr,
    output logic [31:0] mon_rdata,

    // Result Mailbox & Cycle-Exact Hardware IPC Counters
    output logic [31:0] mbox0,
    output logic [31:0] mbox1,
    output logic [31:0] bench_cycles,
    output logic [31:0] bench_instret,
    output logic [31:0] total_cycles,
    output logic [31:0] total_instret,
    output logic [31:0] irq_count,
    output logic        core_pass
);

    localparam int ADDR_W = $clog2(MEM_WORDS);

    logic [31:0] imem_addr, imem_rdata_lo, imem_rdata_hi;
    logic [31:0] dmem_raddr, dmem_addr, dmem_wdata, dmem_rdata;
    logic        dmem_req, dmem_we;
    logic [3:0]  dmem_be;

    logic [31:0] dbg_pc, dbg_xpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_msp, dbg_psp;
    logic [31:0] perf_cycles, perf_instret, perf_irqs;
    logic [31:0] b_cyc0, b_inst0;

    // =========================================================================
    // 1. Parameterizable Harvard / Unified Tightly-Coupled Zero-Wait SRAM
    // =========================================================================
    generate
        if (!SEPARATE_DMEM) begin : gen_unified_harvard_tcm
            logic [31:0] tcm_mem [0:MEM_WORDS-1];

            initial begin
                for (int i = 0; i < MEM_WORDS; i++) tcm_mem[i] = 32'd0;
                if (HEX_FILE != "") begin
                    $readmemh(HEX_FILE, tcm_mem);
                end
            end

            wire [ADDR_W-1:0] i_idx_lo = imem_addr[ADDR_W+1:2];
            wire [ADDR_W-1:0] i_idx_hi = imem_addr[ADDR_W+1:2] + {{(ADDR_W-1){1'b0}}, 1'b1};
            wire [ADDR_W-1:0] d_ridx   = dmem_raddr[ADDR_W+1:2];
            wire [ADDR_W-1:0] d_widx   = dmem_addr[ADDR_W+1:2];

            assign imem_rdata_lo = tcm_mem[i_idx_lo];
            assign imem_rdata_hi = tcm_mem[i_idx_hi];
            assign dmem_rdata    = tcm_mem[d_ridx];

            always_ff @(posedge clk) begin
                if (rst_n && dmem_req && dmem_we) begin
                    if (dmem_be[0]) tcm_mem[d_widx][7:0]   <= dmem_wdata[7:0];
                    if (dmem_be[1]) tcm_mem[d_widx][15:8]  <= dmem_wdata[15:8];
                    if (dmem_be[2]) tcm_mem[d_widx][23:16] <= dmem_wdata[23:16];
                    if (dmem_be[3]) tcm_mem[d_widx][31:24] <= dmem_wdata[31:24];
                end
            end
        end else begin : gen_split_harvard_sram
            logic [31:0] imem_sram [0:MEM_WORDS-1];
            logic [31:0] dmem_sram [0:MEM_WORDS-1];

            initial begin
                for (int i = 0; i < MEM_WORDS; i++) begin
                    imem_sram[i] = 32'd0;
                    dmem_sram[i] = 32'd0;
                end
                if (HEX_FILE != "") begin
                    $readmemh(HEX_FILE, imem_sram);
                end
            end

            wire [ADDR_W-1:0] i_idx_lo = imem_addr[ADDR_W+1:2];
            wire [ADDR_W-1:0] i_idx_hi = imem_addr[ADDR_W+1:2] + {{(ADDR_W-1){1'b0}}, 1'b1};
            wire              r_in_imem = (dmem_raddr[31:16] != DMEM_BASE[31:16]);
            wire [ADDR_W-1:0] d_ridx    = dmem_raddr[ADDR_W+1:2];
            wire [ADDR_W-1:0] d_widx    = dmem_addr[ADDR_W+1:2];

            assign imem_rdata_lo = imem_sram[i_idx_lo];
            assign imem_rdata_hi = imem_sram[i_idx_hi];
            assign dmem_rdata    = r_in_imem ? imem_sram[d_ridx] : dmem_sram[d_ridx];

            always_ff @(posedge clk) begin
                if (rst_n && dmem_req && dmem_we) begin
                    if (dmem_be[0]) dmem_sram[d_widx][7:0]   <= dmem_wdata[7:0];
                    if (dmem_be[1]) dmem_sram[d_widx][15:8]  <= dmem_wdata[15:8];
                    if (dmem_be[2]) dmem_sram[d_widx][23:16] <= dmem_wdata[23:16];
                    if (dmem_be[3]) dmem_sram[d_widx][31:24] <= dmem_wdata[31:24];
                end
            end
        end
    endgenerate

    // =========================================================================
    // 2. Result Mailbox & Hardware IPC Benchmark Window ([0x700]..[0x70C])
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mbox0         <= 32'd0;
            mbox1         <= 32'd0;
            b_cyc0        <= 32'd0;
            b_inst0       <= 32'd0;
            bench_cycles  <= 32'd0;
            bench_instret <= 32'd0;
            total_cycles  <= 32'd0;
            total_instret <= 32'd0;
        end else if (dmem_req && dmem_we) begin
            case (dmem_addr[11:0])
                12'h700: begin
                    mbox0         <= dmem_wdata;
                    total_cycles  <= perf_cycles;
                    total_instret <= perf_instret;
                end
                12'h704: begin
                    mbox1         <= dmem_wdata;
                end
                12'h708: begin
                    b_cyc0        <= perf_cycles;
                    b_inst0       <= perf_instret;
                end
                12'h70C: begin
                    bench_cycles  <= perf_cycles  - b_cyc0;
                    bench_instret <= perf_instret - b_inst0;
                end
                default: ;
            endcase
        end
    end

    // =========================================================================
    // 3. Clean-Room Radix-Embedded3 Processor Core Instance
    // =========================================================================
    embedded3_core #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .INIT_VTOR   (INIT_VTOR)
    ) u_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (imem_addr),
        .imem_rdata_lo (imem_rdata_lo),
        .imem_rdata_hi (imem_rdata_hi),
        .dmem_raddr    (dmem_raddr),
        .dmem_req      (dmem_req),
        .dmem_we       (dmem_we),
        .dmem_be       (dmem_be),
        .dmem_addr     (dmem_addr),
        .dmem_wdata    (dmem_wdata),
        .dmem_rdata    (dmem_rdata),
        .ext_irq       (ext_irq),
        .dbg_pc        (dbg_pc),
        .dbg_xpsr      (dbg_xpsr),
        .dbg_r0        (dbg_r0),
        .dbg_r1        (dbg_r1),
        .dbg_r2        (dbg_r2),
        .dbg_r3        (dbg_r3),
        .dbg_msp       (dbg_msp),
        .dbg_psp       (dbg_psp),
        .perf_cycles   (perf_cycles),
        .perf_instret  (perf_instret),
        .perf_irqs     (perf_irqs)
    );

    assign irq_count = perf_irqs;
    assign core_pass = (mbox0 == 32'hE303_CAFE) && (mbox1 == 32'h0019_0380) && (perf_irqs >= 32'd1);

    always_comb begin
        case (mon_addr)
            4'h0: mon_rdata = 32'h454D_4233; // 'EMB3'
            4'h1: mon_rdata = {16'(PATENT_EPOCH), 15'd0, core_pass};
            4'h2: mon_rdata = mbox0;
            4'h3: mon_rdata = mbox1;
            4'h4: mon_rdata = total_instret;
            4'h5: mon_rdata = total_cycles;
            4'h6: mon_rdata = bench_instret;
            4'h7: mon_rdata = bench_cycles;
            4'h8: mon_rdata = dbg_pc;
            4'h9: mon_rdata = dbg_xpsr;
            4'hA: mon_rdata = dbg_msp;
            4'hB: mon_rdata = dbg_psp;
            4'hC: mon_rdata = perf_irqs;
            4'hD: mon_rdata = dbg_r0;
            default: mon_rdata = 32'h0000_0000;
        endcase
    end

endmodule
