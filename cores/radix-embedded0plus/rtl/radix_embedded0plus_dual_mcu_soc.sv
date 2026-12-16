`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg v6 / Legv6Embedded Profile
// Module:  radix_embedded0plus_dual_mcu_soc
// Clean-Room Dual-Core (1..4 Configurable) Radix-Embedded0Plus RP2040-Class
// Symmetric Multi-Core MCU SoC powered by LegFabric-MC + Single-Cycle IOPORT!
//
// Dedicated Single-Cycle Fast IOPORT Map (0xD000_0000):
//   0xD000_0000  CPUID_FAST (RO: Per-Core Single-Cycle Core ID 0..NUM_CORES-1)
//   0xD000_0004  GPIO_IN    (RO: Live 32-bit Fast GPIO Input)
//   0xD000_0010  GPIO_OUT   (R/W: Direct 32-bit Fast GPIO Output)
//   0xD000_0014  GPIO_SET   (WO: 1-Cycle Atomic Bit-Set:   GPIO_OUT |= wdata)
//   0xD000_0018  GPIO_CLR   (WO: 1-Cycle Atomic Bit-Clear: GPIO_OUT &= ~wdata)
//   0xD000_001C  GPIO_XOR   (WO: 1-Cycle Atomic Bit-XOR:   GPIO_OUT ^= wdata)
//   0xD000_0020  GPIO_OE    (R/W: Fast GPIO Output Enable)
//   0xD000_0024  IOPORT_TOGGLE_CNT (RO: Counts 1-cycle fast GPIO writes!)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded0plus_dual_mcu_soc #(
    parameter int    NUM_CORES      = 2,
    parameter int    PATENT_EPOCH   = 2026,
    parameter bit    ENABLE_MPU     = 1'b1,
    parameter bit    STRICT_V6M_ISA = 1'b0,
    parameter int    ROM_WORDS      = 4096,
    parameter int    SRAM_WORDS     = 8192,
    parameter string ROM_EVEN_HEX   = "sw/m0p_fw_even.hex",
    parameter string ROM_ODD_HEX    = "sw/m0p_fw_odd.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    input  logic [31:0] fast_gpio_in = 32'h0000_F00D,
    output logic [31:0] fast_gpio_out,
    output logic [31:0] fast_gpio_oe,
    output logic        soc_pass,
    output logic        soc_fail
);

    logic [NUM_CORES-1:0]       core_rst_n;
    logic [NUM_CORES-1:0][31:0] core_imem_addr, core_imem_lo, core_imem_hi;
    logic [NUM_CORES-1:0][31:0] core_dmem_raddr, core_dmem_addr, core_dmem_wdata, core_dmem_rdata;
    logic [NUM_CORES-1:0]       core_dmem_ren, core_dmem_req, core_dmem_we, core_dmem_ready;
    logic [NUM_CORES-1:0][3:0]  core_dmem_be;
    logic [NUM_CORES-1:0][1:0]  core_excl_op;
    logic [NUM_CORES-1:0][31:2] core_excl_paddr;
    logic [NUM_CORES-1:0]       core_excl_strex_ok;
    logic [NUM_CORES-1:0]       core_ipi_irq;
    logic [NUM_CORES-1:0]       core_sev;

    logic [NUM_CORES-1:0][7:0]  ioport_addr;
    logic [NUM_CORES-1:0]       ioport_we;
    logic [NUM_CORES-1:0][3:0]  ioport_be;
    logic [NUM_CORES-1:0][31:0] ioport_wdata, ioport_rdata;
    logic [31:0]                ioport_writes;

    logic [31:0] perf_cycles [0:3];
    logic [31:0] perf_inst   [0:3];
    logic [31:0] perf_irqs   [0:3];
    for (genvar g = NUM_CORES; g < 4; g++) begin : gen_tie
        assign perf_cycles[g] = 32'd0;
        assign perf_inst[g]   = 32'd0;
        assign perf_irqs[g]   = 32'd0;
    end

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_m0p_cores
        radix_embedded0plus_core #(
            .PATENT_EPOCH   (PATENT_EPOCH),
            .INIT_VTOR      (32'h0000_0000),
            .ENABLE_MPU     (ENABLE_MPU),
            .STRICT_V6M_ISA (STRICT_V6M_ISA)
        ) u_m0p (
            .clk           (clk),
            .rst_n         (core_rst_n[c]),
            .imem_addr     (core_imem_addr[c]),
            .imem_rdata_lo (core_imem_lo[c]),
            .imem_rdata_hi (core_imem_hi[c]),
            .dmem_raddr    (core_dmem_raddr[c]),
            .dmem_ren      (core_dmem_ren[c]),
            .dmem_req      (core_dmem_req[c]),
            .dmem_we       (core_dmem_we[c]),
            .dmem_be       (core_dmem_be[c]),
            .dmem_addr     (core_dmem_addr[c]),
            .dmem_wdata    (core_dmem_wdata[c]),
            .dmem_rdata    (core_dmem_rdata[c]),
            .dmem_ready    (core_dmem_ready[c]),
            .excl_op       (core_excl_op[c]),
            .excl_paddr    (core_excl_paddr[c]),
            .excl_strex_ok (core_excl_strex_ok[c]),
            .ioport_addr   (ioport_addr[c]),
            .ioport_we     (ioport_we[c]),
            .ioport_be     (ioport_be[c]),
            .ioport_wdata  (ioport_wdata[c]),
            .ioport_rdata  (ioport_rdata[c]),
            .ext_irq       ({31'd0, core_ipi_irq[c]}),
            .event_in      (|core_sev),
            .sev_out       (core_sev[c]),
            .dbg_pc        (),
            .dbg_xpsr      (),
            .dbg_msp       (),
            .dbg_psp       (),
            .perf_cycles   (perf_cycles[c]),
            .perf_instret  (perf_inst[c]),
            .perf_irqs     (perf_irqs[c])
        );

        // Single-Cycle Fast IOPORT Combinational Readback
        always_comb begin
            case (ioport_addr[c])
                8'h00: ioport_rdata[c] = 32'(c);
                8'h04: ioport_rdata[c] = (fast_gpio_out & fast_gpio_oe) | (fast_gpio_in & ~fast_gpio_oe);
                8'h10: ioport_rdata[c] = fast_gpio_out;
                8'h20: ioport_rdata[c] = fast_gpio_oe;
                8'h24: ioport_rdata[c] = ioport_writes;
                default: ioport_rdata[c] = 32'd0;
            endcase
        end
    end

    // Single-Cycle Fast IOPORT Atomic SET / CLR / XOR Hardware Logic (supports simultaneous dual-core bit ops!)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fast_gpio_out <= 32'd0;
            fast_gpio_oe  <= 32'd0;
            ioport_writes <= 32'd0;
        end else begin
            logic [31:0] next_out, next_oe, add_w;
            next_out = fast_gpio_out;
            next_oe  = fast_gpio_oe;
            add_w    = 32'd0;
            for (int c = 0; c < NUM_CORES; c++) begin
                if (ioport_we[c]) begin
                    add_w = add_w + 32'd1;
                    case (ioport_addr[c])
                        8'h10: next_out = ioport_wdata[c];
                        8'h14: next_out = next_out | ioport_wdata[c];
                        8'h18: next_out = next_out & ~ioport_wdata[c];
                        8'h1C: next_out = next_out ^ ioport_wdata[c];
                        8'h20: next_oe  = ioport_wdata[c];
                        default: ;
                    endcase
                end
            end
            fast_gpio_out <= next_out;
            fast_gpio_oe  <= next_oe;
            ioport_writes <= ioport_writes + add_w;
        end
    end

    logic [31:0] sys_mbox_rdata, arb_stalls, excl_commits, excl_col, ipi_trig;
    logic        fab_pass, fab_fail;

    leg_fabric_mc #(
        .NUM_CORES    (NUM_CORES),
        .ROM_WORDS    (ROM_WORDS),
        .SRAM_WORDS   (SRAM_WORDS),
        .ROM_EVEN_HEX (ROM_EVEN_HEX),
        .ROM_ODD_HEX  (ROM_ODD_HEX)
    ) u_fabric (
        .clk                  (clk),
        .rst_n                (rst_n),
        .core_rst_n           (core_rst_n),
        .core_imem_addr       (core_imem_addr),
        .core_imem_rdata_lo   (core_imem_lo),
        .core_imem_rdata_hi   (core_imem_hi),
        .core_dmem_raddr      (core_dmem_raddr),
        .core_dmem_ren        (core_dmem_ren),
        .core_dmem_req        (core_dmem_req),
        .core_dmem_we         (core_dmem_we),
        .core_dmem_be         (core_dmem_be),
        .core_dmem_addr       (core_dmem_addr),
        .core_dmem_wdata      (core_dmem_wdata),
        .core_dmem_rdata      (core_dmem_rdata),
        .core_dmem_ready      (core_dmem_ready),
        .core_excl_op         (core_excl_op),
        .core_excl_paddr      (core_excl_paddr),
        .core_excl_strex_ok   (core_excl_strex_ok),
        .core_ipi_irq         (core_ipi_irq),
        .sys_mbox_ridx        (mon_addr[4:0]),
        .sys_mbox_rdata       (sys_mbox_rdata),
        .cluster_pass         (fab_pass),
        .cluster_fail         (fab_fail),
        .perf_arb_stalls      (arb_stalls),
        .perf_excl_commits    (excl_commits),
        .perf_excl_collisions (excl_col),
        .perf_ipi_triggers    (ipi_trig)
    );

    logic [31:0] mbox0_val;
    logic [5:0]  zero_idx;
    // Monitor mbox[0] via mon_addr or direct signature check:
    // Note sys_mbox[0] == 0xE60BCAFE indicates M0+ Dual-Core PASS!
    // Wait: let's also allow fab_pass or check sys_mbox_rdata when mon_addr==6'h20
    assign soc_fail = fab_fail;
    // Expose pass via mon_rdata / sys_mbox: let's add dedicated pass check in TB via mon_addr=6'h20 or sys_mbox!
    assign soc_pass = fab_pass;

    always_comb begin
        if (mon_addr[5]) mon_rdata = sys_mbox_rdata;
        else case (mon_addr[4:0])
            5'h00: mon_rdata = 32'h4D30_5032; // "M0P2"
            5'h02: mon_rdata = perf_cycles[0];
            5'h03: mon_rdata = perf_inst[0] + perf_inst[1];
            5'h04: mon_rdata = perf_inst[0];
            5'h05: mon_rdata = perf_inst[1];
            5'h06: mon_rdata = perf_irqs[0];
            5'h07: mon_rdata = perf_irqs[1];
            5'h08: mon_rdata = fast_gpio_out;
            5'h09: mon_rdata = ioport_writes;
            default: mon_rdata = 32'd0;
        endcase
    end

endmodule
