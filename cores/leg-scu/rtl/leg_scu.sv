`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Multi-Core Coherency Interconnect IP
// Module:  leg_scu
// Clean-Room Parameterizable 1..8 Core Snoop Control Unit (SCU) IP:
//   - Standard MPCore / A7 / A9 PERIPHBASE + 0x0000 Register Interface:
//       +0x00  SCU_CTRL            (R/W: bit[0] = SCU Hardware Coherency Enable)
//       +0x04  SCU_CONFIG          (RO : {smp_en_mask[11:4], 1'b0, num_cores_m1[2:0]})
//       +0x08  SCU_CPU_PWR         (R/W: Secondary SMP Core Reset Release Mask)
//       +0x0C  SCU_INV_ALL         (WO : Write 1 -> Single-Cycle Cluster L1 D$ Inv)
//       +0x10  SCU_SNOOP_BCASTS    (RO : Hardware Snoop Broadcast Counter)
//       +0x14  SCU_EXCL_COMMITS    (RO : Global STREX Commit Counter)
//       +0x18  SCU_EXCL_COLLISIONS (RO : Global STREX Collision Counter)
//   - 1-Cycle Hardware L1 D-Cache Write-Snoop Invalidation Broadcaster
//     (Patent-clear write-through snoop invalidation — zero MESI/MOESI dirty
//      cache-to-cache intervention patents touched at PATENT_EPOCH = 2026!)
//   - Multi-Core Global Exclusive Monitor (LDREX / STREX / CLREX) with
//     rotating Round-Robin same-cycle tie-breaking and store-snoop invalidation.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_scu #(
    parameter int          NUM_CORES     = 4,
    parameter logic [3:0]  COHERENT_HI4  = 4'h2 // Upper nibble of coherent shared RAM (0x2000_0000)
)(
    input  logic                          clk,
    input  logic                          rst_n,

    // Per-Core Reset Release (Core 0 active at reset; Cores 1..N-1 released via SCU_CPU_PWR)
    output logic [NUM_CORES-1:0]          core_rst_n,

    // Per-Core Coherency Participation (ACTLR.SMP && SCTLR.C)
    input  logic [NUM_CORES-1:0]          core_smp_en,

    // Snoop Observation of Granted Coherent RAM Writes
    input  logic [NUM_CORES-1:0]          wr_valid,
    input  logic [NUM_CORES-1:0][31:0]    wr_paddr,

    // Hardware L1 D-Cache Snoop Invalidation Broadcast Output (1-Cycle)
    output logic [NUM_CORES-1:0]          snoop_valid,
    output logic [31:2]                   snoop_paddr,
    output logic                          scu_inv_all,

    // Multi-Core Global Exclusive Monitor Ports (01=LDREX, 10=STREX, 11=CLREX)
    input  logic [NUM_CORES-1:0][1:0]     core_excl_op,
    input  logic [NUM_CORES-1:0][31:2]    core_excl_paddr,
    output logic [NUM_CORES-1:0]          core_excl_strex_ok,

    // MMIO Register Access (PERIPHBASE + 0x0000 .. +0x001C)
    input  logic                          reg_we,
    input  logic [7:0]                    reg_addr,
    input  logic [31:0]                   reg_wdata,
    output logic [31:0]                   reg_rdata,

    // Telemetry Outputs
    output logic [31:0]                   perf_snoop_bcasts,
    output logic [31:0]                   perf_excl_commits,
    output logic [31:0]                   perf_excl_collisions,
    // Registered stores waiting for arbitration. They block competing STREX
    // on the same word but must never generate snoops or data forwarding.
    input logic [NUM_CORES-1:0] wr_pending = '0
);

    logic                       scu_enable;
    logic [NUM_CORES-1:0]       boot_mask;
    logic [NUM_CORES-1:0]       gexcl_valid;
    logic [NUM_CORES-1:0][31:2] gexcl_addr;
    logic [2:0]                 rr_ptr;

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_rst
        assign core_rst_n[c] = rst_n & boot_mask[c];
    end

    // -------------------------------------------------------------------------
    // 1. Combinational Write-Snoop Election & Global STREX Tie-Breaking
    // -------------------------------------------------------------------------
    logic        any_coh_wr;
    logic [2:0]  wr_src_core;
    logic [31:2] wr_snoop_word;

    always_comb begin
        any_coh_wr    = 1'b0;
        wr_src_core   = 3'd0;
        wr_snoop_word = 30'd0;
        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            idx = (int'(rr_ptr) + off) % NUM_CORES;
            if (!any_coh_wr && wr_valid[idx] && (wr_paddr[idx][31:28] == COHERENT_HI4)) begin
                any_coh_wr    = 1'b1;
                wr_src_core   = idx[2:0];
                wr_snoop_word = wr_paddr[idx][31:2];
            end
        end

        snoop_paddr = wr_snoop_word;
        for (int c = 0; c < NUM_CORES; c++) begin
            snoop_valid[c] = scu_enable && any_coh_wr && (c != int'(wr_src_core)) && core_smp_en[c];
        end

        // Global Exclusive Monitor combinational STREX grant
        for (int c = 0; c < NUM_CORES; c++) core_excl_strex_ok[c] = 1'b0;
        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            logic conflict;
            idx      = (int'(rr_ptr) + off) % NUM_CORES;
            conflict = 1'b0;
            for (int w = 0; w < NUM_CORES; w++) begin
                if ((wr_valid[w] || wr_pending[w]) && wr_paddr[w][31:2] == core_excl_paddr[idx])
                    conflict = 1'b1;
            end
            for (int p = 0; p < off; p++) begin
                int pidx;
                pidx = (int'(rr_ptr) + p) % NUM_CORES;
                if (core_excl_strex_ok[pidx] && core_excl_paddr[pidx] == core_excl_paddr[idx])
                    conflict = 1'b1;
            end
            if (core_excl_op[idx] == 2'b10 && gexcl_valid[idx] &&
                gexcl_addr[idx] == core_excl_paddr[idx] && !conflict) begin
                core_excl_strex_ok[idx] = 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 2. MMIO Readback (PERIPHBASE + 0x0000 .. +0x001C)
    // -------------------------------------------------------------------------
    always_comb begin
        case (reg_addr)
            8'h00:   reg_rdata = {31'd0, scu_enable};
            8'h04:   reg_rdata = {20'd0, 8'(core_smp_en), 1'b0, 3'(NUM_CORES - 1)};
            8'h08:   reg_rdata = {{(32-NUM_CORES){1'b0}}, boot_mask};
            8'h10:   reg_rdata = perf_snoop_bcasts;
            8'h14:   reg_rdata = perf_excl_commits;
            8'h18:   reg_rdata = perf_excl_collisions;
            default: reg_rdata = 32'd0;
        endcase
    end

    // -------------------------------------------------------------------------
    // 3. Sequential State: Coherency Control, Global Monitor & Telemetry
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scu_enable           <= 1'b0;
            boot_mask            <= {{(NUM_CORES-1){1'b0}}, 1'b1};
            scu_inv_all          <= 1'b0;
            gexcl_valid          <= '0;
            for (int c = 0; c < NUM_CORES; c++) gexcl_addr[c] <= 30'd0;
            rr_ptr               <= 3'd0;
            perf_snoop_bcasts    <= 32'd0;
            perf_excl_commits    <= 32'd0;
            perf_excl_collisions <= 32'd0;
        end else begin
            scu_inv_all <= 1'b0;
            rr_ptr      <= (int'(rr_ptr) + 1 >= NUM_CORES) ? 3'd0 : (rr_ptr + 3'd1);

            if (scu_enable && any_coh_wr)
                perf_snoop_bcasts <= perf_snoop_bcasts + 32'd1;

            // Global Exclusive Monitor updates (accumulate exact same-cycle commits & collisions)
            begin
                logic [31:0] com_inc, col_inc;
                com_inc = 32'd0;
                col_inc = 32'd0;
                for (int c = 0; c < NUM_CORES; c++) begin
                    if (core_excl_op[c] == 2'b01) begin
                        gexcl_valid[c] <= 1'b1;
                        gexcl_addr[c]  <= core_excl_paddr[c];
                    end else if (core_excl_op[c] == 2'b11) begin
                        gexcl_valid[c] <= 1'b0;
                    end else if (core_excl_op[c] == 2'b10) begin
                        gexcl_valid[c] <= 1'b0;
                        if (core_excl_strex_ok[c]) begin
                            com_inc = com_inc + 32'd1;
                            for (int j = 0; j < NUM_CORES; j++) begin
                                if (j != c && gexcl_valid[j] && gexcl_addr[j] == core_excl_paddr[c])
                                    gexcl_valid[j] <= 1'b0;
                            end
                        end else begin
                            col_inc = col_inc + 32'd1;
                        end
                    end
                end
                perf_excl_commits    <= perf_excl_commits    + com_inc;
                perf_excl_collisions <= perf_excl_collisions + col_inc;
            end

            // Snoop normal writes to invalidate peer exclusive reservations
            for (int w = 0; w < NUM_CORES; w++) begin
                if (wr_valid[w] && wr_paddr[w][31:28] == COHERENT_HI4) begin
                    for (int j = 0; j < NUM_CORES; j++) begin
                        if (j != w && gexcl_valid[j] && gexcl_addr[j] == wr_paddr[w][31:2])
                            gexcl_valid[j] <= 1'b0;
                    end
                end
            end

            // MMIO register writes
            if (reg_we) begin
                case (reg_addr)
                    8'h00: scu_enable  <= reg_wdata[0];
                    8'h08: boot_mask   <= reg_wdata[NUM_CORES-1:0] | {{(NUM_CORES-1){1'b0}}, 1'b1};
                    8'h0C: if (reg_wdata[0]) scu_inv_all <= 1'b1;
                    default: ;
                endcase
            end
        end
    end

endmodule
