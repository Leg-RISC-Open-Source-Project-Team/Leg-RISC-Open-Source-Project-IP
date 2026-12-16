`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-7
// File:    max9_soc.sv
// Vendor-Neutral Standalone Minimal SoC Wrapper for Legv7Max ("Radix-Max9")
//
// Features:
// - 100% Vendor-Neutral Synthesizable SystemVerilog-2012 (Zero Xilinx/Intel
//   primitives: directly portable across Vivado, Quartus Prime Pro Arria 10
//   10AX115H, Verilator, and ASIC flows)
// - 64-bit Dual-Instruction Physical Fetch Bus + Zero-Wait Physical Data RAM
//   (0x0000_0000..0x0000_17FF, including L2 Coarse Page Tables @ 0x0000_1400)
//   + 16KB-Aligned VMSAv7 L1 Translation Table Storage @ PA 0x0000_4000
// - Hardware IPC Benchmark Window ([0x0708] start -> [0x070C] stop) & Mailboxes
//   ([0x0700] mbox0, [0x0704] mbox1) accessible via Physical or Virtual Address
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////

module max9_soc #(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000,
    parameter int          MEM_WORDS    = 1536,
    parameter int          L1PT_WORDS   = 64,
    parameter string       HEX_FILE     = "sw/baremetal/max9_rom.hex"
)(
    input  logic        clk,
    input  logic        rst_n,

    // External Interrupt Lines
    input  logic        ext_irq,
    input  logic        ext_fiq,

    // Optional Telemetry / Debug Readback Port
    input  logic [3:0]  mon_addr,
    output logic [31:0] mon_rdata,

    // Result Mailboxes & Cycle-Exact 2-Wide OoO Telemetry
    output logic [31:0] mbox0,
    output logic [31:0] mbox1,
    output logic [31:0] bench_cycles,
    output logic [31:0] bench_instret,
    output logic [31:0] total_cycles,
    output logic [31:0] total_instret,
    output logic [31:0] total_dual_retires,
    output logic [31:0] total_ooo_execs,
    output logic [31:0] total_bp_hits,
    output logic [31:0] tlb_walks,
    output logic        core_pass
);

    logic [31:0] main_mem [0:MEM_WORDS-1];
    logic [31:0] l1pt_mem [0:L1PT_WORDS-1];

    initial begin
        for (int i = 0; i < MEM_WORDS;  i++) main_mem[i] = 32'd0;
        for (int i = 0; i < L1PT_WORDS; i++) l1pt_mem[i] = 32'd0;
        if (HEX_FILE != "") begin
            $readmemh(HEX_FILE, main_mem);
        end
    end

    logic [31:0] ibus_paddr, ibus_rdata0, ibus_rdata1;
    logic [31:0] dbus_rpaddr, dbus_paddr, dbus_wdata, dbus_rdata;
    logic        dbus_req, dbus_we;
    logic [3:0]  dbus_be;

    logic [31:0] dbg_pc, dbg_cpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3;
    logic [31:0] dbg_s0, dbg_s1, dbg_s2, dbg_dfsr, dbg_dfar;
    logic [31:0] perf_cycles, perf_instret, perf_dual_retires;
    logic [31:0] perf_ooo_execs, perf_bp_hits, perf_tlb_walks;
    logic [31:0] b_cyc0, b_inst0;

    // =========================================================================
    // 1. 64-bit Physical Fetch Bus + Main RAM & 16KB-Aligned L1 Page Table RAM
    // =========================================================================
    logic        r_is_l1pt, w_is_l1pt;
    logic [10:0] iw_idx, dr_idx, dw_idx;

    assign r_is_l1pt   = (dbus_rpaddr[15:8] == 8'h40);
    assign w_is_l1pt   = (dbus_paddr[15:8]  == 8'h40);
    assign iw_idx      = (ibus_paddr[12:2]  < 11'(MEM_WORDS - 1)) ? ibus_paddr[12:2]  : 11'd0;
    assign dr_idx      = (dbus_rpaddr[12:2] < 11'(MEM_WORDS))     ? dbus_rpaddr[12:2] : 11'd0;
    assign dw_idx      = (dbus_paddr[12:2]  < 11'(MEM_WORDS))     ? dbus_paddr[12:2]  : 11'd0;

    assign ibus_rdata0 = main_mem[iw_idx];
    assign ibus_rdata1 = main_mem[iw_idx + 11'd1];
    assign dbus_rdata  = r_is_l1pt ? l1pt_mem[dbus_rpaddr[7:2]] : main_mem[dr_idx];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mbox0              <= 32'd0;
            mbox1              <= 32'd0;
            b_cyc0             <= 32'd0;
            b_inst0            <= 32'd0;
            bench_cycles       <= 32'd0;
            bench_instret      <= 32'd0;
            total_cycles       <= 32'd0;
            total_instret      <= 32'd0;
            total_dual_retires <= 32'd0;
            total_ooo_execs    <= 32'd0;
            total_bp_hits      <= 32'd0;
        end else if (dbus_req && dbus_we) begin
            if (w_is_l1pt) begin
                if (dbus_be[0]) l1pt_mem[dbus_paddr[7:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) l1pt_mem[dbus_paddr[7:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) l1pt_mem[dbus_paddr[7:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) l1pt_mem[dbus_paddr[7:2]][31:24] <= dbus_wdata[31:24];
            end else if (dbus_paddr[15:13] == 3'b000 && dbus_paddr[12:2] < 11'(MEM_WORDS)) begin
                if (dbus_be[0]) main_mem[dw_idx][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) main_mem[dw_idx][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) main_mem[dw_idx][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) main_mem[dw_idx][31:24] <= dbus_wdata[31:24];

                case (dbus_paddr[12:0])
                    13'h0708: begin
                        b_cyc0  <= perf_cycles;
                        b_inst0 <= perf_instret;
                    end
                    13'h070C: begin
                        bench_cycles  <= perf_cycles  - b_cyc0;
                        bench_instret <= perf_instret - b_inst0;
                    end
                    13'h0700: begin
                        mbox0              <= dbus_wdata;
                        total_cycles       <= perf_cycles;
                        total_instret      <= perf_instret;
                        total_dual_retires <= perf_dual_retires;
                        total_ooo_execs    <= perf_ooo_execs;
                        total_bp_hits      <= perf_bp_hits;
                    end
                    13'h0704: begin
                        mbox1 <= dbus_wdata;
                    end
                    default: ;
                endcase
            end
        end
    end

    // =========================================================================
    // 2. Clean-Room Max9 2-Wide Superscalar OoO Application Processor Instance
    // =========================================================================
    max9_core #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .RESET_PC    (RESET_PC)
    ) u_core (
        .clk               (clk),
        .rst_n             (rst_n),
        .ibus_paddr        (ibus_paddr),
        .ibus_rdata0       (ibus_rdata0),
        .ibus_rdata1       (ibus_rdata1),
        .dbus_rpaddr       (dbus_rpaddr),
        .dbus_req          (dbus_req),
        .dbus_we           (dbus_we),
        .dbus_be           (dbus_be),
        .dbus_paddr        (dbus_paddr),
        .dbus_wdata        (dbus_wdata),
        .dbus_rdata        (dbus_rdata),
        .ext_irq           (ext_irq),
        .ext_fiq           (ext_fiq),
        .dbg_pc            (dbg_pc),
        .dbg_cpsr          (dbg_cpsr),
        .dbg_r0            (dbg_r0),
        .dbg_r1            (dbg_r1),
        .dbg_r2            (dbg_r2),
        .dbg_r3            (dbg_r3),
        .dbg_s0            (dbg_s0),
        .dbg_s1            (dbg_s1),
        .dbg_s2            (dbg_s2),
        .dbg_dfsr          (dbg_dfsr),
        .dbg_dfar          (dbg_dfar),
        .perf_cycles       (perf_cycles),
        .perf_instret      (perf_instret),
        .perf_dual_retires (perf_dual_retires),
        .perf_ooo_execs    (perf_ooo_execs),
        .perf_bp_hits      (perf_bp_hits),
        .perf_tlb_walks    (perf_tlb_walks)
    );

    assign tlb_walks = perf_tlb_walks;
    assign core_pass = (mbox0 == 32'hA909_CAFE) && (mbox1 == 32'hABCD_1234) &&
                       (total_dual_retires >= 32'd50) && (total_ooo_execs >= 32'd1) &&
                       (total_bp_hits >= 32'd30) && (perf_tlb_walks >= 32'd2) &&
                       (dbg_s1 == 32'h40B4_0000);

    always_comb begin
        case (mon_addr)
            4'h0: mon_rdata = 32'h4D41_5839; // 'MAX9'
            4'h1: mon_rdata = {16'(PATENT_EPOCH), 15'd0, core_pass};
            4'h2: mon_rdata = mbox0;
            4'h3: mon_rdata = mbox1;
            4'h4: mon_rdata = total_instret;
            4'h5: mon_rdata = total_cycles;
            4'h6: mon_rdata = bench_instret;
            4'h7: mon_rdata = bench_cycles;
            4'h8: mon_rdata = dbg_s1;          // 5.625f = 0x40B40000
            4'h9: mon_rdata = dbg_s2;          // 3.75f  = 0x40700000
            4'hA: mon_rdata = total_dual_retires;
            4'hB: mon_rdata = total_ooo_execs;
            4'hC: mon_rdata = total_bp_hits;
            4'hD: mon_rdata = perf_tlb_walks;
            4'hE: mon_rdata = dbg_dfar;
            4'hF: mon_rdata = dbg_pc;
            default: mon_rdata = 32'h0000_0000;
        endcase
    end

endmodule
