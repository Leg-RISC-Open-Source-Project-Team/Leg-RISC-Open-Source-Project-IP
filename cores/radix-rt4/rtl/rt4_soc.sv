`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-7
// File:    rt4_soc.sv
// Vendor-Neutral Standalone Minimal SoC Wrapper for Legv7Realtime ("Radix-RT4")
//
// Features:
// - 100% Vendor-Neutral Synthesizable SystemVerilog-2012 (Zero Xilinx/Intel
//   primitives: directly portable across Vivado, Quartus Prime Pro Arria 10
//   10AX115H, Verilator, and ASIC synthesis flows)
// - Single-Cycle 64-bit Dual-Instruction ITCM + Zero-Wait Deterministic DTCM
//   (supports Unified Dual-Port TCM when SEPARATE_DTCM = 0 or Split ITCM/DTCM
//   when SEPARATE_DTCM = 1)
// - Software FIQ Doorbell Register ([0x7F0]) OR external ext_fiq_in / ext_irq_in
// - Hardware IPC Benchmark Window ([0x708] start -> [0x70C] stop) & Mailbox [0x700]
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module rt4_soc #(
    parameter int          PATENT_EPOCH  = 2026,
    parameter logic [31:0] RESET_PC      = 32'h0000_0000,
    parameter int          TCM_WORDS     = 512,
    parameter bit          SEPARATE_DTCM = 1'b0,
    parameter logic [31:0] DTCM_BASE     = 32'h0800_0000,
    parameter string       HEX_FILE      = "sw/baremetal/rt4_rom.hex"
)(
    input  logic        clk,
    input  logic        rst_n,

    // External Real-Time Fast / Normal Interrupt Inputs
    input  logic        ext_fiq_in,
    input  logic        ext_irq_in,

    // Optional Telemetry / Debug Readback Port
    input  logic [3:0]  mon_addr,
    output logic [31:0] mon_rdata,

    // Result Mailbox & Cycle-Exact Superscalar IPC Telemetry
    output logic [31:0] mbox0,
    output logic [31:0] bench_cycles,
    output logic [31:0] bench_instret,
    output logic [31:0] total_cycles,
    output logic [31:0] total_instret,
    output logic [31:0] total_dual_issues,
    output logic [31:0] mpu_aborts,
    output logic        core_pass
);

    localparam int ADDR_W = $clog2(TCM_WORDS);

    logic [31:0] itcm_addr, itcm_rdata0, itcm_rdata1;
    logic [31:0] dtcm_raddr, dtcm_addr, dtcm_wdata, dtcm_rdata;
    logic        dtcm_req, dtcm_we;
    logic [3:0]  dtcm_be;

    logic        sw_fiq_line;
    logic [31:0] dbg_pc, dbg_cpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_dfsr, dbg_dfar;
    logic [31:0] perf_cycles, perf_instret, perf_dual_issues, perf_mpu_aborts;
    logic [31:0] b_cyc0, b_inst0;

    // =========================================================================
    // 1. Single-Cycle 64-bit ITCM + Zero-Wait Deterministic DTCM
    // =========================================================================
    generate
        if (!SEPARATE_DTCM) begin : gen_unified_tcm
            logic [31:0] tcm_mem [0:TCM_WORDS-1];

            initial begin
                for (int i = 0; i < TCM_WORDS; i++) tcm_mem[i] = 32'd0;
                if (HEX_FILE != "") begin
                    $readmemh(HEX_FILE, tcm_mem);
                end
            end

            wire [ADDR_W-1:0] i_idx0 = itcm_addr[ADDR_W+1:2];
            wire [ADDR_W-1:0] i_idx1 = itcm_addr[ADDR_W+1:2] + {{(ADDR_W-1){1'b0}}, 1'b1};
            wire [ADDR_W-1:0] d_ridx = dtcm_raddr[ADDR_W+1:2];
            wire [ADDR_W-1:0] d_widx = dtcm_addr[ADDR_W+1:2];

            assign itcm_rdata0 = tcm_mem[i_idx0];
            assign itcm_rdata1 = tcm_mem[i_idx1];
            assign dtcm_rdata  = tcm_mem[d_ridx];

            always_ff @(posedge clk) begin
                if (rst_n && dtcm_req && dtcm_we) begin
                    if (dtcm_be[0]) tcm_mem[d_widx][7:0]   <= dtcm_wdata[7:0];
                    if (dtcm_be[1]) tcm_mem[d_widx][15:8]  <= dtcm_wdata[15:8];
                    if (dtcm_be[2]) tcm_mem[d_widx][23:16] <= dtcm_wdata[23:16];
                    if (dtcm_be[3]) tcm_mem[d_widx][31:24] <= dtcm_wdata[31:24];
                end
            end
        end else begin : gen_split_itcm_dtcm
            logic [31:0] itcm_sram [0:TCM_WORDS-1];
            logic [31:0] dtcm_sram [0:TCM_WORDS-1];

            initial begin
                for (int i = 0; i < TCM_WORDS; i++) begin
                    itcm_sram[i] = 32'd0;
                    dtcm_sram[i] = 32'd0;
                end
                if (HEX_FILE != "") begin
                    $readmemh(HEX_FILE, itcm_sram);
                end
            end

            wire [ADDR_W-1:0] i_idx0    = itcm_addr[ADDR_W+1:2];
            wire [ADDR_W-1:0] i_idx1    = itcm_addr[ADDR_W+1:2] + {{(ADDR_W-1){1'b0}}, 1'b1};
            wire              r_in_dtcm = (dtcm_raddr[31:16] == DTCM_BASE[31:16]);
            wire [ADDR_W-1:0] d_ridx    = dtcm_raddr[ADDR_W+1:2];
            wire [ADDR_W-1:0] d_widx    = dtcm_addr[ADDR_W+1:2];

            assign itcm_rdata0 = itcm_sram[i_idx0];
            assign itcm_rdata1 = itcm_sram[i_idx1];
            assign dtcm_rdata  = r_in_dtcm ? dtcm_sram[d_ridx] : itcm_sram[d_ridx];

            always_ff @(posedge clk) begin
                if (rst_n && dtcm_req && dtcm_we) begin
                    if (dtcm_be[0]) dtcm_sram[d_widx][7:0]   <= dtcm_wdata[7:0];
                    if (dtcm_be[1]) dtcm_sram[d_widx][15:8]  <= dtcm_wdata[15:8];
                    if (dtcm_be[2]) dtcm_sram[d_widx][23:16] <= dtcm_wdata[23:16];
                    if (dtcm_be[3]) dtcm_sram[d_widx][31:24] <= dtcm_wdata[31:24];
                end
            end
        end
    endgenerate

    // =========================================================================
    // 2. FIQ Doorbell ([0x7F0]), IPC Window ([0x708..0x70C]) & Mailbox ([0x700])
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sw_fiq_line       <= 1'b0;
            mbox0             <= 32'd0;
            b_cyc0            <= 32'd0;
            b_inst0           <= 32'd0;
            bench_cycles      <= 32'd0;
            bench_instret     <= 32'd0;
            total_cycles      <= 32'd0;
            total_instret     <= 32'd0;
            total_dual_issues <= 32'd0;
        end else if (dtcm_req && dtcm_we) begin
            case (dtcm_addr[11:0])
                12'h7F0: sw_fiq_line <= dtcm_wdata[0];
                12'h708: begin
                    b_cyc0  <= perf_cycles;
                    b_inst0 <= perf_instret;
                end
                12'h70C: begin
                    bench_cycles  <= perf_cycles  - b_cyc0;
                    bench_instret <= perf_instret - b_inst0;
                end
                12'h700: begin
                    mbox0             <= dtcm_wdata;
                    total_cycles      <= perf_cycles;
                    total_instret     <= perf_instret;
                    total_dual_issues <= perf_dual_issues;
                end
                default: ;
            endcase
        end
    end

    // =========================================================================
    // 3. Clean-Room RT4 Dual-Issue Real-Time Core Instance
    // =========================================================================
    rt4_core #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .RESET_PC    (RESET_PC)
    ) u_core (
        .clk              (clk),
        .rst_n            (rst_n),
        .itcm_addr        (itcm_addr),
        .itcm_rdata0      (itcm_rdata0),
        .itcm_rdata1      (itcm_rdata1),
        .dtcm_raddr       (dtcm_raddr),
        .dtcm_req         (dtcm_req),
        .dtcm_we          (dtcm_we),
        .dtcm_be          (dtcm_be),
        .dtcm_addr        (dtcm_addr),
        .dtcm_wdata       (dtcm_wdata),
        .dtcm_rdata       (dtcm_rdata),
        .ext_fiq          (ext_fiq_in | sw_fiq_line),
        .ext_irq          (ext_irq_in),
        .dbg_pc           (dbg_pc),
        .dbg_cpsr         (dbg_cpsr),
        .dbg_r0           (dbg_r0),
        .dbg_r1           (dbg_r1),
        .dbg_r2           (dbg_r2),
        .dbg_r3           (dbg_r3),
        .dbg_dfsr         (dbg_dfsr),
        .dbg_dfar         (dbg_dfar),
        .perf_cycles      (perf_cycles),
        .perf_instret     (perf_instret),
        .perf_dual_issues (perf_dual_issues),
        .perf_mpu_aborts  (perf_mpu_aborts)
    );

    assign mpu_aborts = perf_mpu_aborts;
    assign core_pass  = (mbox0 == 32'hA704_CAFE) && (total_dual_issues >= 32'd50) && (perf_mpu_aborts == 32'd1);

    always_comb begin
        case (mon_addr)
            4'h0: mon_rdata = 32'h5254_3430; // 'RT40'
            4'h1: mon_rdata = {16'(PATENT_EPOCH), 15'd0, core_pass};
            4'h2: mon_rdata = mbox0;
            4'h3: mon_rdata = total_instret;
            4'h4: mon_rdata = total_cycles;
            4'h5: mon_rdata = bench_instret;
            4'h6: mon_rdata = bench_cycles;
            4'h7: mon_rdata = total_dual_issues;
            4'h8: mon_rdata = perf_mpu_aborts;
            4'h9: mon_rdata = dbg_dfar;
            4'hA: mon_rdata = dbg_dfsr;
            4'hB: mon_rdata = dbg_pc;
            4'hC: mon_rdata = dbg_cpsr;
            4'hD: mon_rdata = dbg_r0;
            default: mon_rdata = 32'h0000_0000;
        endcase
    end

endmodule
