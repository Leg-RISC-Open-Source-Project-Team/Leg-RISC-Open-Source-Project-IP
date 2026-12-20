`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Multi-Core Coherency Interconnect IP
// Module:  leg_slc
// Clean-Room Parameterizable Multi-Master System-Level Cache (L3 SLC) IP:
//   - Configurable capacity (SLC_KB), associativity (WAYS), line size (LINE_BYTES),
//     and master ports (NUM_MASTERS = 1..8) with Round-Robin arbitration.
//   - Write-back / write-allocate shared last-level cache with dirty eviction
//     writeback, non-cacheable region bypass, and 1-cycle peer snoop invalidation
//     broadcast on coherent writes.
//   - Packed per-way valid/dirty bitvectors for O(1) reset (FPGA & ASIC SRAM-friendly).
//   - MMIO Control & Telemetry Window (+0x00..+0x1C):
//       +0x00  SLC_CTRL       (R/W: bit[0]=enable, bit[1]=force write-through)
//       +0x04  SLC_CONFIG     (RO : {SLC_KB[15:0], WAYS[7:0], LINE_BYTES[7:0]})
//       +0x08  SLC_MAINT      (WO : bit[0]=invalidate all, bit[1]=clean+invalidate all)
//       +0x10  SLC_HITS       (RO : Cache hit counter)
//       +0x14  SLC_MISSES     (RO : Cache miss counter)
//       +0x18  SLC_EVICTIONS  (RO : Dirty write-back eviction counter)
//       +0x1C  SLC_SNOOPS     (RO : Peer snoop broadcast counter)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module leg_slc #(
    parameter int         NUM_MASTERS   = 4,
    parameter int         SLC_KB        = 256,
    parameter int         WAYS          = 4,
    parameter int         LINE_BYTES    = 32,
    parameter logic [3:0] CACHEABLE_HI4 = 4'h4
)(
    input  logic                         clk,
    input  logic                         rst_n,

    // Multi-Master Upstream Request / Response Ports
    input  logic [NUM_MASTERS-1:0]       m_req,
    input  logic [NUM_MASTERS-1:0]       m_we,
    input  logic [NUM_MASTERS-1:0][3:0]  m_be,
    input  logic [NUM_MASTERS-1:0][31:0] m_addr,
    input  logic [NUM_MASTERS-1:0][31:0] m_wdata,
    output logic [NUM_MASTERS-1:0]       m_ready,
    output logic [NUM_MASTERS-1:0]       m_rvalid,
    output logic [NUM_MASTERS-1:0][31:0] m_rdata,

    // Peer Master Snoop Invalidation Broadcast (1-Cycle on Coherent Write)
    output logic [NUM_MASTERS-1:0]       snoop_valid,
    output logic [31:2]                  snoop_paddr,

    // Downstream Backing Memory / DRAM Controller Port (32-bit word interface)
    output logic                         mem_req,
    output logic                         mem_we,
    output logic [3:0]                   mem_be,
    output logic [31:0]                  mem_addr,
    output logic [31:0]                  mem_wdata,
    input  logic                         mem_ready,
    input  logic                         mem_rvalid,
    input  logic [31:0]                  mem_rdata,

    // MMIO Control & Telemetry Window
    input  logic                         reg_we,
    input  logic [7:0]                   reg_addr,
    input  logic [31:0]                  reg_wdata,
    output logic [31:0]                  reg_rdata,

    // Hardware Telemetry Outputs
    output logic [31:0]                  perf_hits,
    output logic [31:0]                  perf_misses,
    output logic [31:0]                  perf_evictions,
    output logic [31:0]                  perf_snoops,
    output logic                         maint_busy
);
    localparam int LINE_WORDS = LINE_BYTES / 4;
    localparam int RAW_SETS   = (SLC_KB * 1024) / (WAYS * LINE_BYTES);
    localparam int SETS       = (RAW_SETS < 4) ? 4 : RAW_SETS;
    localparam int OFF_W      = $clog2(LINE_BYTES);
    localparam int WORD_W     = (LINE_WORDS > 1) ? $clog2(LINE_WORDS) : 1;
    localparam int SET_W      = $clog2(SETS);
    localparam int WAY_W      = (WAYS > 1) ? $clog2(WAYS) : 1;
    localparam int TAG_W      = 32 - SET_W - OFF_W;
    localparam int M_W        = (NUM_MASTERS > 1) ? $clog2(NUM_MASTERS) : 1;

    // Packed per-way valid & dirty arrays for single-cycle reset
    logic [SETS-1:0]  way_valid [0:WAYS-1];
    logic [SETS-1:0]  way_dirty [0:WAYS-1];
    logic [TAG_W-1:0] tag_mem   [0:WAYS-1][0:SETS-1];
    logic [31:0]      data_mem  [0:WAYS-1][0:SETS-1][0:LINE_WORDS-1];
    logic [WAY_W-1:0] repl_ptr  [0:SETS-1];

    // Control registers
    logic slc_enable;
    logic force_wt;

    typedef enum logic [2:0] {
        S_IDLE      = 3'd0,
        S_BYPASS    = 3'd1,
        S_WB_REQ    = 3'd2,
        S_FILL_REQ  = 3'd3,
        S_FILL_WAIT = 3'd4,
        S_WT_WRITE  = 3'd5,
        S_FLUSH_SCN = 3'd6,
        S_FLUSH_WB  = 3'd7
    } slc_state_e;

    slc_state_e       state;
    logic [M_W-1:0]   rr_ptr;
    logic [M_W-1:0]   cur_m;
    logic             cur_we;
    logic [3:0]       cur_be;
    logic [31:0]      cur_addr;
    logic [31:0]      cur_wdata;
    logic [WAY_W-1:0] cur_way;
    logic [TAG_W-1:0] wb_tag;
    logic [SET_W-1:0] wb_set;
    logic [WORD_W:0]  beat;
    logic [31:0]      line_buf [0:LINE_WORDS-1];
    logic             bypass_sent;

    // Clean+Invalidate scanner state
    logic [SET_W-1:0] flush_set;
    logic [WAY_W-1:0] flush_way;

    // Combinational Round-Robin master election
    logic           arb_valid;
    logic [M_W-1:0] arb_idx;
    always_comb begin
        arb_valid = 1'b0;
        arb_idx   = '0;
        for (int off = 0; off < NUM_MASTERS; off++) begin
            int idx;
            idx = (int'(rr_ptr) + off) % NUM_MASTERS;
            if (!arb_valid && m_req[idx]) begin
                arb_valid = 1'b1;
                arb_idx   = M_W'(idx);
            end
        end
    end

    // Address decomposition for elected master
    logic [31:0]      sel_addr;
    logic [TAG_W-1:0] sel_tag;
    logic [SET_W-1:0] sel_set;
    logic [WORD_W-1:0] sel_word;
    logic             sel_cacheable;
    logic             hit_found;
    logic [WAY_W-1:0] hit_way;
    logic             inv_found;
    logic [WAY_W-1:0] inv_way;
    logic [WAY_W-1:0] vic_way;

    assign sel_addr      = m_addr[arb_idx];
    assign sel_tag       = sel_addr[31 -: TAG_W];
    assign sel_set       = sel_addr[OFF_W +: SET_W];
    assign sel_word      = sel_addr[2 +: WORD_W];
    assign sel_cacheable = slc_enable && (sel_addr[31:28] == CACHEABLE_HI4);

    always_comb begin
        hit_found = 1'b0;
        hit_way   = '0;
        inv_found = 1'b0;
        inv_way   = '0;
        for (int w = 0; w < WAYS; w++) begin
            if (!hit_found && way_valid[w][sel_set] && (tag_mem[w][sel_set] == sel_tag)) begin
                hit_found = 1'b1;
                hit_way   = WAY_W'(w);
            end
            if (!inv_found && !way_valid[w][sel_set]) begin
                inv_found = 1'b1;
                inv_way   = WAY_W'(w);
            end
        end
        vic_way = inv_found ? inv_way : repl_ptr[sel_set];
    end

    function automatic logic [31:0] apply_be(input logic [31:0] old_w, input logic [31:0] new_w, input logic [3:0] be);
        logic [31:0] res;
        res = old_w;
        for (int b = 0; b < 4; b++) begin
            if (be[b]) res[8*b +: 8] = new_w[8*b +: 8];
        end
        return res;
    endfunction

    // Immediate grant when idle
    always_comb begin
        m_ready = '0;
        if (rst_n && state == S_IDLE && arb_valid) begin
            m_ready[arb_idx] = 1'b1;
        end
    end

    // Downstream memory interface
    logic [TAG_W-1:0] cur_tag;
    logic [SET_W-1:0] cur_set;
    logic [WORD_W-1:0] cur_word;
    assign cur_tag  = cur_addr[31 -: TAG_W];
    assign cur_set  = cur_addr[OFF_W +: SET_W];
    assign cur_word = cur_addr[2 +: WORD_W];

    always_comb begin
        mem_req   = 1'b0;
        mem_we    = 1'b0;
        mem_be    = 4'hF;
        mem_addr  = 32'd0;
        mem_wdata = 32'd0;
        case (state)
            S_BYPASS: begin
                if (!bypass_sent) begin
                    mem_req   = 1'b1;
                    mem_we    = cur_we;
                    mem_be    = cur_be;
                    mem_addr  = {cur_addr[31:2], 2'b00};
                    mem_wdata = cur_wdata;
                end
            end
            S_WT_WRITE: begin
                mem_req   = 1'b1;
                mem_we    = 1'b1;
                mem_be    = cur_be;
                mem_addr  = {cur_addr[31:2], 2'b00};
                mem_wdata = cur_wdata;
            end
            S_WB_REQ, S_FLUSH_WB: begin
                mem_req   = 1'b1;
                mem_we    = 1'b1;
                mem_be    = 4'hF;
                mem_addr  = {wb_tag, wb_set, beat[WORD_W-1:0], 2'b00};
                mem_wdata = data_mem[cur_way][wb_set][beat[WORD_W-1:0]];
            end
            S_FILL_REQ: begin
                mem_req   = 1'b1;
                mem_we    = 1'b0;
                mem_be    = 4'hF;
                mem_addr  = {cur_tag, cur_set, beat[WORD_W-1:0], 2'b00};
                mem_wdata = 32'd0;
            end
            default: ;
        endcase
    end

    assign maint_busy = (state == S_FLUSH_SCN) || (state == S_FLUSH_WB);

    // MMIO readback
    always_comb begin
        case (reg_addr[7:2])
            6'h00:   reg_rdata = {30'd0, force_wt, slc_enable};
            6'h01:   reg_rdata = {16'(SLC_KB), 8'(WAYS), 8'(LINE_BYTES)};
            6'h02:   reg_rdata = {31'd0, maint_busy};
            6'h04:   reg_rdata = perf_hits;
            6'h05:   reg_rdata = perf_misses;
            6'h06:   reg_rdata = perf_evictions;
            6'h07:   reg_rdata = perf_snoops;
            default: reg_rdata = 32'd0;
        endcase
    end

    // Sequential FSM
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_IDLE;
            slc_enable     <= 1'b1;
            force_wt       <= 1'b0;
            rr_ptr         <= '0;
            cur_m          <= '0;
            cur_we         <= 1'b0;
            cur_be         <= 4'd0;
            cur_addr       <= 32'd0;
            cur_wdata      <= 32'd0;
            cur_way        <= '0;
            wb_tag         <= '0;
            wb_set         <= '0;
            beat           <= '0;
            bypass_sent    <= 1'b0;
            flush_set      <= '0;
            flush_way      <= '0;
            m_rvalid       <= '0;
            m_rdata        <= '0;
            snoop_valid    <= '0;
            snoop_paddr    <= '0;
            perf_hits      <= 32'd0;
            perf_misses    <= 32'd0;
            perf_evictions <= 32'd0;
            perf_snoops    <= 32'd0;
            for (int w = 0; w < WAYS; w++) begin
                way_valid[w] <= '0;
                way_dirty[w] <= '0;
            end
        end else begin
            m_rvalid    <= '0;
            snoop_valid <= '0;

            // MMIO writes
            if (reg_we) begin
                case (reg_addr[7:2])
                    6'h00: begin
                        slc_enable <= reg_wdata[0];
                        force_wt   <= reg_wdata[1];
                    end
                    6'h02: begin
                        if (reg_wdata[1] && state == S_IDLE) begin
                            flush_set <= '0;
                            flush_way <= '0;
                            state     <= S_FLUSH_SCN;
                        end else if (reg_wdata[0] && state == S_IDLE) begin
                            for (int w = 0; w < WAYS; w++) begin
                                way_valid[w] <= '0;
                                way_dirty[w] <= '0;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            case (state)
                S_IDLE: begin
                    if (arb_valid && !(reg_we && reg_addr[7:2] == 6'h02 && (reg_wdata[0] || reg_wdata[1]))) begin
                        rr_ptr    <= M_W'((int'(arb_idx) + 1) % NUM_MASTERS);
                        cur_m     <= arb_idx;
                        cur_we    <= m_we[arb_idx];
                        cur_be    <= m_be[arb_idx];
                        cur_addr  <= sel_addr;
                        cur_wdata <= m_wdata[arb_idx];

                        if (!sel_cacheable) begin
                            bypass_sent <= 1'b0;
                            state       <= S_BYPASS;
                        end else if (hit_found) begin
                            perf_hits <= perf_hits + 32'd1;
                            if (m_we[arb_idx]) begin
                                data_mem[hit_way][sel_set][sel_word] <=
                                    apply_be(data_mem[hit_way][sel_set][sel_word], m_wdata[arb_idx], m_be[arb_idx]);
                                // Peer snoop invalidation broadcast
                                if (NUM_MASTERS > 1) begin
                                    for (int p = 0; p < NUM_MASTERS; p++)
                                        snoop_valid[p] <= (M_W'(p) != arb_idx);
                                    snoop_paddr <= sel_addr[31:2];
                                    perf_snoops <= perf_snoops + 32'd1;
                                end
                                if (force_wt) begin
                                    state <= S_WT_WRITE;
                                end else begin
                                    way_dirty[hit_way][sel_set] <= 1'b1;
                                    m_rvalid[arb_idx]           <= 1'b1;
                                    m_rdata[arb_idx]            <= 32'd0;
                                end
                            end else begin
                                m_rvalid[arb_idx] <= 1'b1;
                                m_rdata[arb_idx]  <= data_mem[hit_way][sel_set][sel_word];
                            end
                        end else begin
                            perf_misses        <= perf_misses + 32'd1;
                            cur_way            <= vic_way;
                            repl_ptr[sel_set]  <= WAY_W'((int'(vic_way) + 1) % WAYS);
                            beat               <= '0;
                            if (way_valid[vic_way][sel_set] && way_dirty[vic_way][sel_set]) begin
                                wb_tag         <= tag_mem[vic_way][sel_set];
                                wb_set         <= sel_set;
                                perf_evictions <= perf_evictions + 32'd1;
                                state          <= S_WB_REQ;
                            end else begin
                                state <= S_FILL_REQ;
                            end
                        end
                    end
                end

                S_BYPASS: begin
                    if (!bypass_sent && mem_ready) begin
                        if (cur_we) begin
                            m_rvalid[cur_m] <= 1'b1;
                            m_rdata[cur_m]  <= 32'd0;
                            state           <= S_IDLE;
                        end else begin
                            bypass_sent <= 1'b1;
                        end
                    end else if (bypass_sent && mem_rvalid) begin
                        m_rvalid[cur_m] <= 1'b1;
                        m_rdata[cur_m]  <= mem_rdata;
                        state           <= S_IDLE;
                    end
                end

                S_WT_WRITE: begin
                    if (mem_ready) begin
                        m_rvalid[cur_m] <= 1'b1;
                        m_rdata[cur_m]  <= 32'd0;
                        state           <= S_IDLE;
                    end
                end

                S_WB_REQ: begin
                    if (mem_ready) begin
                        if (int'(beat) == LINE_WORDS - 1) begin
                            way_dirty[cur_way][wb_set] <= 1'b0;
                            beat  <= '0;
                            state <= S_FILL_REQ;
                        end else begin
                            beat <= beat + (WORD_W+1)'(1);
                        end
                    end
                end

                S_FILL_REQ: begin
                    if (mem_ready) begin
                        state <= S_FILL_WAIT;
                    end
                end

                S_FILL_WAIT: begin
                    if (mem_rvalid) begin
                        line_buf[beat[WORD_W-1:0]] <= mem_rdata;
                        if (int'(beat) == LINE_WORDS - 1) begin
                            // Install filled line into victim way
                            for (int i = 0; i < LINE_WORDS; i++) begin
                                logic [31:0] wval;
                                wval = (i == LINE_WORDS - 1) ? mem_rdata : line_buf[i];
                                if (cur_we && (WORD_W'(i) == cur_word))
                                    data_mem[cur_way][cur_set][i] <= apply_be(wval, cur_wdata, cur_be);
                                else
                                    data_mem[cur_way][cur_set][i] <= wval;
                            end
                            tag_mem[cur_way][cur_set]   <= cur_tag;
                            way_valid[cur_way][cur_set] <= 1'b1;
                            way_dirty[cur_way][cur_set] <= cur_we && !force_wt;
                            if (cur_we) begin
                                if (NUM_MASTERS > 1) begin
                                    for (int p = 0; p < NUM_MASTERS; p++)
                                        snoop_valid[p] <= (M_W'(p) != cur_m);
                                    snoop_paddr <= cur_addr[31:2];
                                    perf_snoops <= perf_snoops + 32'd1;
                                end
                                if (force_wt) begin
                                    state <= S_WT_WRITE;
                                end else begin
                                    m_rvalid[cur_m] <= 1'b1;
                                    m_rdata[cur_m]  <= 32'd0;
                                    state           <= S_IDLE;
                                end
                            end else begin
                                m_rvalid[cur_m] <= 1'b1;
                                m_rdata[cur_m]  <= (int'(cur_word) == LINE_WORDS - 1) ? mem_rdata : line_buf[cur_word];
                                state           <= S_IDLE;
                            end
                        end else begin
                            beat  <= beat + (WORD_W+1)'(1);
                            state <= S_FILL_REQ;
                        end
                    end
                end

                S_FLUSH_SCN: begin
                    if (way_valid[flush_way][flush_set] && way_dirty[flush_way][flush_set]) begin
                        cur_way        <= flush_way;
                        wb_tag         <= tag_mem[flush_way][flush_set];
                        wb_set         <= flush_set;
                        beat           <= '0;
                        perf_evictions <= perf_evictions + 32'd1;
                        state          <= S_FLUSH_WB;
                    end else begin
                        way_valid[flush_way][flush_set] <= 1'b0;
                        way_dirty[flush_way][flush_set] <= 1'b0;
                        if (int'(flush_way) == WAYS - 1) begin
                            flush_way <= '0;
                            if (int'(flush_set) == SETS - 1)
                                state <= S_IDLE;
                            else
                                flush_set <= flush_set + SET_W'(1);
                        end else begin
                            flush_way <= flush_way + WAY_W'(1);
                        end
                    end
                end

                S_FLUSH_WB: begin
                    if (mem_ready) begin
                        if (int'(beat) == LINE_WORDS - 1) begin
                            way_valid[cur_way][wb_set] <= 1'b0;
                            way_dirty[cur_way][wb_set] <= 1'b0;
                            if (int'(flush_way) == WAYS - 1) begin
                                flush_way <= '0;
                                if (int'(flush_set) == SETS - 1)
                                    state <= S_IDLE;
                                else begin
                                    flush_set <= flush_set + SET_W'(1);
                                    state     <= S_FLUSH_SCN;
                                end
                            end else begin
                                flush_way <= flush_way + WAY_W'(1);
                                state     <= S_FLUSH_SCN;
                            end
                        end else begin
                            beat <= beat + (WORD_W+1)'(1);
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
