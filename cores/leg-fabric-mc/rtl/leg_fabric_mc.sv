`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — LegFabric Multi-Core Interconnect IP
// Module:  leg_fabric_mc
// Clean-Room Parameterizable 2..8 Core Shared-Memory Crossbar, 4-Bank SRAM
// Round-Robin Arbiter, Global Coherent Exclusive Monitor (LDREX/STREX),
// 32 Hardware Test-and-Set Spinlocks, IPI Doorbell Matrix & Boot Controller.
//
// Memory Map:
//   0x0000_0000 .. 0x0000_3FFF  Shared Program ROM (multi-port zero-wait fetch)
//   0x2000_0000 .. 0x2000_7FFF  4-Bank Interleaved Coherent Shared SRAM (32 KB)
//   0x4000_0000 .. 0x4000_007F  32-Word System Result & JTAG Telemetry Mailbox
//   0x5000_0000                 CORE_ID (RO, per-core banked: returns 0..NUM_CORES-1)
//   0x5000_0004                 NUM_CORES (RO)
//   0x5000_0008                 CORE_BOOT_ENABLE (R/W, bit[0]=1 on reset; Core 0 wakes 1..N-1)
//   0x5000_0010                 BOOT_ENTRY_ADDR (R/W, optional secondary jump hint)
//   0x5000_0014                 BOOT_ARG (R/W, shared startup argument)
//   0x5000_0030 / 0x5000_0034   GLOBAL_CYCLE_LO / GLOBAL_CYCLE_HI (64-bit RO counter)
//   0x5000_0100 .. 0x5000_017C  SPINLOCK[0..31] (Read=atomic claim 1/0, Write=release)
//   0x5000_0180                 SPINLOCK_BITMAP (RO)
//   0x5000_0200                 IPI_SEND_MASK (WO: bit[c]=1 triggers IPI IRQ on Core c)
//   0x5000_0204                 IPI_CLEAR_MASK (WO: bit[c]=1 clears IPI IRQ on Core c)
//   0x5000_0208                 IPI_PENDING (RO)
//   0x5000_0300 .. 0x5000_037C  IPC_MBOX[0..31] (4 words per core for RPC command/args)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_fabric_mc #(
    parameter int    NUM_CORES    = 4,
    parameter int    ROM_WORDS    = 4096,  // 16 KB
    parameter int    SRAM_WORDS   = 8192,  // 32 KB (2048 words x 4 interleaved banks)
    parameter string ROM_EVEN_HEX = "sw/mc_fw_even.hex",
    parameter string ROM_ODD_HEX  = "sw/mc_fw_odd.hex"
)(
    input  logic                          clk,
    input  logic                          rst_n,

    // Per-Core Reset Release (Core 0 active on rst_n; Cores 1..N-1 released via CORE_BOOT_ENABLE)
    output logic [NUM_CORES-1:0]          core_rst_n,

    // Per-Core Zero-Wait Harvard Instruction Fetch Ports
    input  logic [NUM_CORES-1:0][31:0]    core_imem_addr,
    output logic [NUM_CORES-1:0][31:0]    core_imem_rdata_lo,
    output logic [NUM_CORES-1:0][31:0]    core_imem_rdata_hi,

    // Per-Core Data & Synchronization Ports
    input  logic [NUM_CORES-1:0][31:0]    core_dmem_raddr,
    input  logic [NUM_CORES-1:0]          core_dmem_ren,
    input  logic [NUM_CORES-1:0]          core_dmem_req,
    input  logic [NUM_CORES-1:0]          core_dmem_we,
    input  logic [NUM_CORES-1:0][3:0]     core_dmem_be,
    input  logic [NUM_CORES-1:0][31:0]    core_dmem_addr,
    input  logic [NUM_CORES-1:0][31:0]    core_dmem_wdata,
    output logic [NUM_CORES-1:0][31:0]    core_dmem_rdata,
    output logic [NUM_CORES-1:0]          core_dmem_ready,

    // Per-Core Global Exclusive Monitor Ports (LDREX / STREX / CLREX)
    input  logic [NUM_CORES-1:0][1:0]     core_excl_op,
    input  logic [NUM_CORES-1:0][31:2]    core_excl_paddr,
    output logic [NUM_CORES-1:0]          core_excl_strex_ok,

    // Per-Core Inter-Processor Interrupt Output (connect to ext_irq[0])
    output logic [NUM_CORES-1:0]          core_ipi_irq,

    // System Telemetry & Status
    input  logic [4:0]                    sys_mbox_ridx,
    output logic [31:0]                   sys_mbox_rdata,
    output logic                          cluster_pass,
    output logic                          cluster_fail,
    output logic [31:0]                   perf_arb_stalls,
    output logic [31:0]                   perf_excl_commits,
    output logic [31:0]                   perf_excl_collisions,
    output logic [31:0]                   perf_ipi_triggers
);

    localparam int RA       = $clog2(ROM_WORDS);
    localparam int BANK_WDS = SRAM_WORDS / 4;
    localparam int BA       = $clog2(BANK_WDS);

    // -------------------------------------------------------------------------
    // 1. Shared Program ROM (Even/Odd word banks, zero-wait multi-core reads)
    // -------------------------------------------------------------------------
    (* rom_style = "distributed" *) logic [31:0] rom_even [0:ROM_WORDS/2-1];
    (* rom_style = "distributed" *) logic [31:0] rom_odd  [0:ROM_WORDS/2-1];

    // 4-Bank Word-Interleaved Shared Coherent SRAM (bank = addr[3:2])
    // Split into 4 independent byte lanes per bank with a single pre-muxed write
    // port per bank so Xilinx/Intel synthesis infers pure multi-port LUTRAM (0 FFs)!
    (* ram_style = "distributed" *) logic [7:0] sram_b0_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b0_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b0_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b0_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] sram_b1_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b1_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b1_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b1_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] sram_b2_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b2_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b2_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b2_3 [0:BANK_WDS-1];

    (* ram_style = "distributed" *) logic [7:0] sram_b3_0 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b3_1 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b3_2 [0:BANK_WDS-1];
    (* ram_style = "distributed" *) logic [7:0] sram_b3_3 [0:BANK_WDS-1];

    initial begin
        for (int i = 0; i < ROM_WORDS/2; i++) begin
            rom_even[i] = 32'd0;
            rom_odd[i]  = 32'd0;
        end
        if (ROM_EVEN_HEX != "") $readmemh(ROM_EVEN_HEX, rom_even);
        if (ROM_ODD_HEX  != "") $readmemh(ROM_ODD_HEX,  rom_odd);
        for (int i = 0; i < BANK_WDS; i++) begin
            {sram_b0_3[i], sram_b0_2[i], sram_b0_1[i], sram_b0_0[i]} = 32'd0;
            {sram_b1_3[i], sram_b1_2[i], sram_b1_1[i], sram_b1_0[i]} = 32'd0;
            {sram_b2_3[i], sram_b2_2[i], sram_b2_1[i], sram_b2_0[i]} = 32'd0;
            {sram_b3_3[i], sram_b3_2[i], sram_b3_1[i], sram_b3_0[i]} = 32'd0;
        end
    end

    // Parallel Harvard Instruction Fetch for all NUM_CORES
    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_ifetch
        logic [RA-1:0] iw, iw1;
        logic [31:0]   e_rd, o_rd;
        assign iw   = core_imem_addr[c][RA+1:2];
        assign iw1  = iw + 1'b1;
        assign e_rd = rom_even[iw1[RA-1:1]];
        assign o_rd = rom_odd [iw [RA-1:1]];
        assign core_imem_rdata_lo[c] = iw[0] ? o_rd : e_rd;
        assign core_imem_rdata_hi[c] = iw[0] ? e_rd : o_rd;
    end

    // -------------------------------------------------------------------------
    // 2. Interconnect Coordination & Synchronization State
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0] boot_enable;
    logic [31:0]          boot_entry_addr;
    logic [31:0]          boot_arg;
    logic [63:0]          global_cycles;
    logic [31:0]          spinlock_bitmap;
    logic [NUM_CORES-1:0] ipi_pending;
    logic [31:0]          ipc_mbox [0:31];
    logic [31:0]          sys_mbox [0:31];

    // Global Exclusive Monitor per-core reservation table
    logic [NUM_CORES-1:0]       gexcl_valid;
    logic [NUM_CORES-1:0][31:2] gexcl_addr;

    // Rotating Round-Robin Priority Pointer
    logic [2:0] rr_ptr;

    for (genvar c = 0; c < NUM_CORES; c++) begin : gen_rst_ipi
        assign core_rst_n[c]   = rst_n & boot_enable[c];
        assign core_ipi_irq[c] = ipi_pending[c];
    end

    // -------------------------------------------------------------------------
    // 3. Fair Round-Robin Write Arbitration (4 SRAM Banks + 1 MMIO Port)
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0] bank_wgrant [0:3];
    logic [NUM_CORES-1:0] mmio_wgrant;

    always_comb begin
        for (int b = 0; b < 4; b++) bank_wgrant[b] = '0;
        mmio_wgrant = '0;

        // Per-SRAM-bank independent Round-Robin grant (allows 4 simultaneous writes to 4 banks!)
        for (int b = 0; b < 4; b++) begin
            logic found;
            found = 1'b0;
            for (int off = 0; off < NUM_CORES; off++) begin
                int idx;
                idx = (int'(rr_ptr) + off) % NUM_CORES;
                if (!found && core_dmem_req[idx] && core_dmem_we[idx] &&
                    core_dmem_addr[idx][31:28] == 4'h2 && core_dmem_addr[idx][3:2] == b[1:0]) begin
                    bank_wgrant[b][idx] = 1'b1;
                    found               = 1'b1;
                end
            end
        end

        // Shared MMIO (0x4000_0000 / 0x5000_0000) Round-Robin write grant
        begin
            logic found_m;
            found_m = 1'b0;
            for (int off = 0; off < NUM_CORES; off++) begin
                int idx;
                idx = (int'(rr_ptr) + off) % NUM_CORES;
                if (!found_m && core_dmem_req[idx] && core_dmem_we[idx] &&
                    (core_dmem_addr[idx][31:28] == 4'h4 || core_dmem_addr[idx][31:28] == 4'h5)) begin
                    mmio_wgrant[idx] = 1'b1;
                    found_m          = 1'b1;
                end
            end
        end

        for (int c = 0; c < NUM_CORES; c++) begin
            if (core_dmem_req[c] && core_dmem_we[c]) begin
                if (core_dmem_addr[c][31:28] == 4'h2)
                    core_dmem_ready[c] = bank_wgrant[core_dmem_addr[c][3:2]][c];
                else if (core_dmem_addr[c][31:28] == 4'h4 || core_dmem_addr[c][31:28] == 4'h5)
                    core_dmem_ready[c] = mmio_wgrant[c];
                else
                    core_dmem_ready[c] = 1'b1;
            end else begin
                core_dmem_ready[c] = 1'b1; // Reads are 0-wait multi-ported!
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4. Global Exclusive Monitor (STREX Same-Cycle Tie-Break) & Spinlock Claim
    // -------------------------------------------------------------------------
    logic [NUM_CORES-1:0] spin_claim_win;
    logic [4:0]           spin_claim_idx [0:NUM_CORES-1];
    logic [NUM_CORES-1:0] spin_read_req;

    always_comb begin
        // Global Exclusive Monitor STREX Combinational Grant
        for (int c = 0; c < NUM_CORES; c++) core_excl_strex_ok[c] = 1'b0;
        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            logic conflict;
            idx      = (int'(rr_ptr) + off) % NUM_CORES;
            conflict = 1'b0;
            // Block if an in-flight granted write to the same word is already committing
            for (int w = 0; w < NUM_CORES; w++) begin
                if (core_dmem_req[w] && core_dmem_we[w] && core_dmem_ready[w] &&
                    core_dmem_addr[w][31:2] == core_excl_paddr[idx])
                    conflict = 1'b1;
            end
            // Block if an earlier core in RR order already won STREX on the same word this cycle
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

        // Atomic Test-and-Set Spinlock Read Tie-Breaker (0x5000_0100 .. 0x5000_017C)
        spin_claim_win = '0;
        for (int c = 0; c < NUM_CORES; c++) begin
            spin_read_req[c]  = core_dmem_ren[c] && (core_dmem_raddr[c][31:8] == 24'h5000_01) && !core_dmem_raddr[c][7];
            spin_claim_idx[c] = core_dmem_raddr[c][6:2];
        end
        for (int off = 0; off < NUM_CORES; off++) begin
            int idx;
            logic same_lock_taken;
            idx             = (int'(rr_ptr) + off) % NUM_CORES;
            same_lock_taken = spinlock_bitmap[spin_claim_idx[idx]];
            for (int p = 0; p < off; p++) begin
                int pidx;
                pidx = (int'(rr_ptr) + p) % NUM_CORES;
                if (spin_claim_win[pidx] && spin_claim_idx[pidx] == spin_claim_idx[idx])
                    same_lock_taken = 1'b1;
            end
            if (spin_read_req[idx] && !same_lock_taken)
                spin_claim_win[idx] = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // 5. Coherent Multi-Port Data Read Mux (with Cross-Core Write Forwarding!)
    // -------------------------------------------------------------------------
    always_comb begin
        for (int c = 0; c < NUM_CORES; c++) begin
            logic [31:0] ra, rom_w, sram_w, mmio_w;
            logic [RA-1:0] rw;
            logic [BA-1:0] bw;
            ra = core_dmem_raddr[c];
            rw = ra[RA+1:2];
            bw = ra[BA+3:4];

            rom_w = rw[0] ? rom_odd[rw[RA-1:1]] : rom_even[rw[RA-1:1]];
            case (ra[3:2])
                2'd0: sram_w = {sram_b0_3[bw], sram_b0_2[bw], sram_b0_1[bw], sram_b0_0[bw]};
                2'd1: sram_w = {sram_b1_3[bw], sram_b1_2[bw], sram_b1_1[bw], sram_b1_0[bw]};
                2'd2: sram_w = {sram_b2_3[bw], sram_b2_2[bw], sram_b2_1[bw], sram_b2_0[bw]};
                default: sram_w = {sram_b3_3[bw], sram_b3_2[bw], sram_b3_1[bw], sram_b3_0[bw]};
            endcase

            // Coherent cross-core write-to-read byte-lane forwarding
            for (int w = 0; w < NUM_CORES; w++) begin
                if (core_dmem_req[w] && core_dmem_we[w] && core_dmem_ready[w] &&
                    core_dmem_addr[w][31:28] == 4'h2 && core_dmem_addr[w][31:2] == ra[31:2]) begin
                    if (core_dmem_be[w][0]) sram_w[7:0]   = core_dmem_wdata[w][7:0];
                    if (core_dmem_be[w][1]) sram_w[15:8]  = core_dmem_wdata[w][15:8];
                    if (core_dmem_be[w][2]) sram_w[23:16] = core_dmem_wdata[w][23:16];
                    if (core_dmem_be[w][3]) sram_w[31:24] = core_dmem_wdata[w][31:24];
                end
            end

            mmio_w = 32'd0;
            if (ra[31:28] == 4'h4) begin
                mmio_w = sys_mbox[ra[6:2]];
            end else if (ra[31:28] == 4'h5) begin
                if (ra[11:8] == 4'h0) begin
                    case (ra[7:0])
                        8'h00: mmio_w = 32'(c);                      // Per-Core Banked CORE_ID!
                        8'h04: mmio_w = 32'(NUM_CORES);              // Total instantiated cores
                        8'h08: mmio_w = {{(32-NUM_CORES){1'b0}}, boot_enable};
                        8'h10: mmio_w = boot_entry_addr;
                        8'h14: mmio_w = boot_arg;
                        8'h30: mmio_w = global_cycles[31:0];
                        8'h34: mmio_w = global_cycles[63:32];
                        default: mmio_w = 32'd0;
                    endcase
                end else if (ra[11:8] == 4'h1) begin
                    if (!ra[7]) mmio_w = {31'd0, spin_claim_win[c]}; // Atomic Test-and-Set result
                    else        mmio_w = spinlock_bitmap;
                end else if (ra[11:8] == 4'h2) begin
                    mmio_w = {{(32-NUM_CORES){1'b0}}, ipi_pending};
                end else if (ra[11:8] == 4'h3) begin
                    mmio_w = ipc_mbox[ra[6:2]];
                end
            end

            case (ra[31:28])
                4'h0:    core_dmem_rdata[c] = rom_w;
                4'h2:    core_dmem_rdata[c] = sram_w;
                4'h4,
                4'h5:    core_dmem_rdata[c] = mmio_w;
                default: core_dmem_rdata[c] = 32'd0;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 6. 4-Bank Shared SRAM Synchronous Write Commit (Single Muxed Port / Bank)
    // -------------------------------------------------------------------------
    logic          bw_we    [0:3];
    logic [3:0]    bw_be    [0:3];
    logic [BA-1:0] bw_addr  [0:3];
    logic [31:0]   bw_wdata [0:3];

    always_comb begin
        for (int b = 0; b < 4; b++) begin
            bw_we[b]    = 1'b0;
            bw_be[b]    = 4'd0;
            bw_addr[b]  = '0;
            bw_wdata[b] = 32'd0;
            for (int c = 0; c < NUM_CORES; c++) begin
                if (bank_wgrant[b][c]) begin
                    bw_we[b]    = 1'b1;
                    bw_be[b]    = core_dmem_be[c];
                    bw_addr[b]  = core_dmem_addr[c][BA+3:4];
                    bw_wdata[b] = core_dmem_wdata[c];
                end
            end
        end
    end

    always_ff @(posedge clk) if (bw_we[0] && bw_be[0][0]) sram_b0_0[bw_addr[0]] <= bw_wdata[0][7:0];
    always_ff @(posedge clk) if (bw_we[0] && bw_be[0][1]) sram_b0_1[bw_addr[0]] <= bw_wdata[0][15:8];
    always_ff @(posedge clk) if (bw_we[0] && bw_be[0][2]) sram_b0_2[bw_addr[0]] <= bw_wdata[0][23:16];
    always_ff @(posedge clk) if (bw_we[0] && bw_be[0][3]) sram_b0_3[bw_addr[0]] <= bw_wdata[0][31:24];

    always_ff @(posedge clk) if (bw_we[1] && bw_be[1][0]) sram_b1_0[bw_addr[1]] <= bw_wdata[1][7:0];
    always_ff @(posedge clk) if (bw_we[1] && bw_be[1][1]) sram_b1_1[bw_addr[1]] <= bw_wdata[1][15:8];
    always_ff @(posedge clk) if (bw_we[1] && bw_be[1][2]) sram_b1_2[bw_addr[1]] <= bw_wdata[1][23:16];
    always_ff @(posedge clk) if (bw_we[1] && bw_be[1][3]) sram_b1_3[bw_addr[1]] <= bw_wdata[1][31:24];

    always_ff @(posedge clk) if (bw_we[2] && bw_be[2][0]) sram_b2_0[bw_addr[2]] <= bw_wdata[2][7:0];
    always_ff @(posedge clk) if (bw_we[2] && bw_be[2][1]) sram_b2_1[bw_addr[2]] <= bw_wdata[2][15:8];
    always_ff @(posedge clk) if (bw_we[2] && bw_be[2][2]) sram_b2_2[bw_addr[2]] <= bw_wdata[2][23:16];
    always_ff @(posedge clk) if (bw_we[2] && bw_be[2][3]) sram_b2_3[bw_addr[2]] <= bw_wdata[2][31:24];

    always_ff @(posedge clk) if (bw_we[3] && bw_be[3][0]) sram_b3_0[bw_addr[3]] <= bw_wdata[3][7:0];
    always_ff @(posedge clk) if (bw_we[3] && bw_be[3][1]) sram_b3_1[bw_addr[3]] <= bw_wdata[3][15:8];
    always_ff @(posedge clk) if (bw_we[3] && bw_be[3][2]) sram_b3_2[bw_addr[3]] <= bw_wdata[3][23:16];
    always_ff @(posedge clk) if (bw_we[3] && bw_be[3][3]) sram_b3_3[bw_addr[3]] <= bw_wdata[3][31:24];

    // -------------------------------------------------------------------------
    // 7. Sequential State: Arbiters, Global Exclusive Monitor, Spinlocks & IPIs
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            boot_enable          <= {{(NUM_CORES-1){1'b0}}, 1'b1}; // Only Core 0 active at reset!
            boot_entry_addr      <= 32'd0;
            boot_arg             <= 32'd0;
            global_cycles        <= 64'd0;
            spinlock_bitmap      <= 32'd0;
            ipi_pending          <= '0;
            gexcl_valid          <= '0;
            for (int c = 0; c < NUM_CORES; c++) gexcl_addr[c] <= 30'd0;
            for (int i = 0; i < 32; i++) begin
                ipc_mbox[i] <= 32'd0;
                sys_mbox[i] <= 32'd0;
            end
            rr_ptr               <= 3'd0;
            perf_arb_stalls      <= 32'd0;
            perf_excl_commits    <= 32'd0;
            perf_excl_collisions <= 32'd0;
            perf_ipi_triggers    <= 32'd0;
        end else begin
            global_cycles <= global_cycles + 64'd1;
            rr_ptr        <= (int'(rr_ptr) + 1 >= NUM_CORES) ? 3'd0 : (rr_ptr + 3'd1);

            // Count arbitration stall cycles
            for (int c = 0; c < NUM_CORES; c++) begin
                if (core_dmem_req[c] && !core_dmem_ready[c])
                    perf_arb_stalls <= perf_arb_stalls + 32'd1;
            end

            // Global Exclusive Monitor state transitions
            for (int c = 0; c < NUM_CORES; c++) begin
                if (core_excl_op[c] == 2'b01) begin
                    gexcl_valid[c] <= 1'b1;
                    gexcl_addr[c]  <= core_excl_paddr[c];
                end else if (core_excl_op[c] == 2'b11) begin
                    gexcl_valid[c] <= 1'b0;
                end else if (core_excl_op[c] == 2'b10) begin
                    gexcl_valid[c] <= 1'b0;
                    if (core_excl_strex_ok[c]) begin
                        perf_excl_commits <= perf_excl_commits + 32'd1;
                        // Invalidate reservations on all peer cores watching the same word!
                        for (int j = 0; j < NUM_CORES; j++) begin
                            if (j != c && gexcl_valid[j] && gexcl_addr[j] == core_excl_paddr[c])
                                gexcl_valid[j] <= 1'b0;
                        end
                    end else begin
                        perf_excl_collisions <= perf_excl_collisions + 32'd1;
                    end
                end
            end
            // Also snoop any normal granted SRAM store to invalidate peer reservations
            for (int w = 0; w < NUM_CORES; w++) begin
                if (core_dmem_req[w] && core_dmem_we[w] && core_dmem_ready[w] &&
                    core_dmem_addr[w][31:28] == 4'h2) begin
                    for (int j = 0; j < NUM_CORES; j++) begin
                        if (j != w && gexcl_valid[j] && gexcl_addr[j] == core_dmem_addr[w][31:2])
                            gexcl_valid[j] <= 1'b0;
                    end
                end
            end

            // Hardware Spinlock claims on atomic read
            for (int c = 0; c < NUM_CORES; c++) begin
                if (spin_claim_win[c])
                    spinlock_bitmap[spin_claim_idx[c]] <= 1'b1;
            end

            // Granted MMIO writes (System Mailbox + LegFabric-MC Control/Spinlock-Release/IPI/IPC)
            for (int c = 0; c < NUM_CORES; c++) begin
                if (mmio_wgrant[c]) begin
                    logic [31:0] wa, wd;
                    wa = core_dmem_addr[c];
                    wd = core_dmem_wdata[c];
                    if (wa[31:28] == 4'h4) begin
                        sys_mbox[wa[6:2]] <= wd;
                    end else if (wa[31:28] == 4'h5) begin
                        if (wa[11:8] == 4'h0) begin
                            case (wa[7:0])
                                8'h08: boot_enable     <= wd[NUM_CORES-1:0] | {{(NUM_CORES-1){1'b0}}, 1'b1};
                                8'h10: boot_entry_addr <= wd;
                                8'h14: boot_arg        <= wd;
                                default: ;
                            endcase
                        end else if (wa[11:8] == 4'h1 && !wa[7]) begin
                            // Writing any value to SPINLOCK[k] releases lock k
                            spinlock_bitmap[wa[6:2]] <= 1'b0;
                        end else if (wa[11:8] == 4'h2) begin
                            if (wa[3:0] == 4'h0) begin
                                ipi_pending       <= ipi_pending | wd[NUM_CORES-1:0];
                                perf_ipi_triggers <= perf_ipi_triggers + 32'd1;
                            end else if (wa[3:0] == 4'h4) begin
                                ipi_pending <= ipi_pending & ~wd[NUM_CORES-1:0];
                            end
                        end else if (wa[11:8] == 4'h3) begin
                            ipc_mbox[wa[6:2]] <= wd;
                        end
                    end
                end
            end
        end
    end

    assign sys_mbox_rdata = sys_mbox[sys_mbox_ridx];
    assign cluster_pass   = (sys_mbox[0] == 32'h4D43_5041); // "MCPA"
    assign cluster_fail   = (sys_mbox[0][31:16] == 16'hFA11);

endmodule
