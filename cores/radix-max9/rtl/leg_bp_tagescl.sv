`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg Radix Processor Family
// Module:  leg_bp_tagescl (with package leg_bp_pkg)
// Clean-Room Modular TAGE-SC-L + RAS Branch Predictor:
//   - 192-bit global/path history across 5 geometric tagged TAGE banks
//     (lengths: 4, 12, 36, 96, 192; 128 entries x 10-bit tag per bank)
//   - Constant-trip-count Loop Predictor (L) overriding TAGE on loop exit
//   - 4-table GEHL Statistical Corrector (SC) with adaptive flip threshold
//   - Speculative + Architectural Return Address Stack (RAS) with 1-cycle
//     mispredict/exception recovery (stores both target PC and ARM/Thumb T-bit)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

package leg_bp_pkg;
    localparam int BP_HIST_W = 192;
    localparam int BP_BANKS  = 5;

    typedef struct packed {
        logic [BP_BANKS-1:0][6:0] idx;
        logic [BP_BANKS-1:0][9:0] tags;
        logic [2:0]               provider_id; // 0 = base, 1..5 = tagged banks
        logic [6:0]               base_idx;
        logic                     primary;
        logic                     alternate;
        logic                     weak_ctr;
        logic                     strong_ctr;
        logic                     tage_pred;
        logic                     loop_hit;
        logic                     loop_pred;
        logic                     loop_override;
        logic [4:0]               loop_idx;
        logic [3:0][6:0]          sc_idx;
        logic signed [8:0]        sc_sum;
        logic                     sc_override;
        logic                     prediction;
    } bp_lookup_t;
endpackage

module leg_bp_tagescl
    import leg_bp_pkg::*;
#(
    parameter bit ULTRA        = 1'b0,
    parameter int LOOP_ENTRIES = ULTRA ? 32 : 16,
    parameter int RAS_DEPTH    = ULTRA ? 16 : 8
)(
    input  logic        clk,
    input  logic        rst_n,

    // Dual-slot combinational prediction lookup
    input  logic [31:0] pc0,
    input  logic [31:0] pc1,
    output bp_lookup_t  pred0,
    output bp_lookup_t  pred1,

    // Dual-slot commit training
    input  logic        upd0_valid,
    input  bp_lookup_t  upd0_key,
    input  logic [31:0] upd0_pc,
    input  logic        upd0_taken,
    input  logic        upd1_valid,
    input  bp_lookup_t  upd1_key,
    input  logic [31:0] upd1_pc,
    input  logic        upd1_taken,

    // Speculative RAS dispatch updates & flush recovery
    input  logic        ras_push0,
    input  logic [31:0] ras_push0_pc,
    input  logic        ras_push0_t,
    input  logic        ras_push1,
    input  logic [31:0] ras_push1_pc,
    input  logic        ras_push1_t,
    input  logic        ras_pop0,
    input  logic        ras_pop1,
    input  logic        ras_flush,

    // Architectural RAS commit updates
    input  logic        arch_ras_push0,
    input  logic [31:0] arch_ras_push0_pc,
    input  logic        arch_ras_push0_t,
    input  logic        arch_ras_pop0,
    input  logic        arch_ras_push1,
    input  logic [31:0] arch_ras_push1_pc,
    input  logic        arch_ras_push1_t,

    // Speculative RAS top-of-stack prediction
    output logic        ras_valid,
    output logic [31:0] ras_top_pc,
    output logic        ras_top_t,

    // Hardware telemetry
    output logic [31:0] perf_loop_overrides,
    output logic [31:0] perf_sc_overrides,
    output logic [31:0] perf_ras_pushes,
    output logic [31:0] perf_ras_pops
);
    localparam int LOOP_W = $clog2(LOOP_ENTRIES);
    localparam int RAS_W  = $clog2(RAS_DEPTH);

    typedef struct packed {
        logic       valid;
        logic [9:0] tag_bits;
        logic [2:0] ctr;
        logic [1:0] useful;
    } direction_t;

    typedef struct packed {
        logic       valid;
        logic [9:0] tag;
        logic       dir;
        logic [9:0] past_iter;
        logic [9:0] cur_iter;
        logic [2:0] conf;
        logic [2:0] age;
    } loop_entry_t;

    // 1. 192-bit TAGE tables (5 geometric banks: 4, 12, 36, 96, 192)
    direction_t        dir_table [0:BP_BANKS-1][0:127];
    logic [1:0]        base_ctr  [0:127];
    logic [3:0]        use_alt   [0:15];
    logic [BP_HIST_W-1:0] path_hist;

    // 2. Loop predictor table
    loop_entry_t       loop_tab  [0:LOOP_ENTRIES-1];

    // 3. Statistical corrector (4 GEHL tables of 128 signed 6-bit counters)
    logic signed [5:0] sc_tab    [0:3][0:127];
    logic signed [8:0] sc_thresh;

    // 4. Speculative & Architectural RAS
    logic [31:0]       spec_ras_pc  [0:RAS_DEPTH-1];
    logic              spec_ras_t   [0:RAS_DEPTH-1];
    logic [RAS_W-1:0]  spec_ras_sp;
    logic [RAS_W:0]    spec_ras_cnt;

    logic [31:0]       arch_ras_pc  [0:RAS_DEPTH-1];
    logic              arch_ras_t   [0:RAS_DEPTH-1];
    logic [RAS_W-1:0]  arch_ras_sp;
    logic [RAS_W:0]    arch_ras_cnt;

    assign ras_valid  = ras_flush ? (arch_ras_push0 || (arch_ras_cnt != '0))
                                  : (ras_push0 || ras_push1 || (spec_ras_cnt != '0));
    assign ras_top_pc = ras_flush ? (arch_ras_push0 ? arch_ras_push0_pc : arch_ras_pc[arch_ras_sp - RAS_W'(1)])
                                  : (ras_push1 ? ras_push1_pc : ras_push0 ? ras_push0_pc : spec_ras_pc[spec_ras_sp - RAS_W'(1)]);
    assign ras_top_t  = ras_flush ? (arch_ras_push0 ? arch_ras_push0_t  : arch_ras_t[arch_ras_sp - RAS_W'(1)])
                                  : (ras_push1 ? ras_push1_t  : ras_push0 ? ras_push0_t  : spec_ras_t[spec_ras_sp - RAS_W'(1)]);

    // Shallow XOR history folding helpers (no deep unrolled loops for Verilator 5.006)
    function automatic logic [6:0] fold7(input logic [BP_HIST_W-1:0] h, input int bank);
        logic [6:0] r;
        r = 7'd0;
        case (bank)
            0: r = {3'd0, h[3:0]};
            1: r = h[6:0] ^ {2'd0, h[11:7]};
            2: r = h[6:0] ^ h[13:7] ^ h[20:14] ^ h[27:21] ^ h[34:28] ^ {6'd0, h[35]};
            3: begin
                r = h[6:0] ^ h[13:7] ^ h[20:14] ^ h[27:21] ^ h[34:28] ^ h[41:35] ^
                    h[48:42] ^ h[55:49] ^ h[62:56] ^ h[69:63] ^ h[76:70] ^ h[83:77] ^
                    h[90:84] ^ {2'd0, h[95:91]};
            end
            default: begin
                r = h[6:0] ^ h[13:7] ^ h[20:14] ^ h[27:21] ^ h[34:28] ^ h[41:35] ^
                    h[48:42] ^ h[55:49] ^ h[62:56] ^ h[69:63] ^ h[76:70] ^ h[83:77] ^
                    h[90:84] ^ h[97:91] ^ h[104:98] ^ h[111:105] ^ h[118:112] ^ h[125:119] ^
                    h[132:126] ^ h[139:133] ^ h[146:140] ^ h[153:147] ^ h[160:154] ^ h[167:161] ^
                    h[174:168] ^ h[181:175] ^ h[188:182] ^ {4'd0, h[191:189]};
            end
        endcase
        return r;
    endfunction

    function automatic logic [9:0] fold10(input logic [BP_HIST_W-1:0] h, input int bank);
        logic [9:0] r;
        r = 10'd0;
        case (bank)
            0: r = {6'd0, h[3:0]} ^ {5'd0, h[3:0], 1'b0};
            1: r = h[9:0] ^ {8'd0, h[11:10]} ^ {h[8:0], 1'b0} ^ {7'd0, h[11:9]};
            2: r = h[9:0] ^ h[19:10] ^ h[29:20] ^ {4'd0, h[35:30]} ^
                   {h[8:0], 1'b0} ^ {h[17:9], 1'b0} ^ {h[26:18], 1'b0} ^ {h[35:27], 1'b0};
            3: r = h[9:0] ^ h[19:10] ^ h[29:20] ^ h[39:30] ^ h[49:40] ^ h[59:50] ^
                   h[69:60] ^ h[79:70] ^ h[89:80] ^ {4'd0, h[95:90]} ^
                   {h[8:0] ^ h[17:9] ^ h[26:18] ^ h[35:27] ^ h[44:36] ^ h[53:45] ^
                    h[62:54] ^ h[71:63] ^ h[80:72] ^ h[89:81] ^ {3'd0, h[95:90]}, 1'b0};
            default: r = h[9:0] ^ h[19:10] ^ h[29:20] ^ h[39:30] ^ h[49:40] ^ h[59:50] ^
                         h[69:60] ^ h[79:70] ^ h[89:80] ^ h[99:90] ^ h[109:100] ^ h[119:110] ^
                         h[129:120] ^ h[139:130] ^ h[149:140] ^ h[159:150] ^ h[169:160] ^
                         h[179:170] ^ h[189:180] ^ {8'd0, h[191:190]} ^
                         {h[8:0] ^ h[17:9] ^ h[26:18] ^ h[35:27] ^ h[44:36] ^ h[53:45] ^
                          h[62:54] ^ h[71:63] ^ h[80:72] ^ h[89:81] ^ h[98:90] ^ h[107:99] ^
                          h[116:108] ^ h[125:117] ^ h[134:126] ^ h[143:135] ^ h[152:144] ^
                          h[161:153] ^ h[170:162] ^ h[179:171] ^ h[188:180] ^ {6'd0, h[191:189]}, 1'b0};
        endcase
        return r;
    endfunction

    function automatic logic signed [8:0] abs9(input logic signed [8:0] v);
        return v[8] ? -v : v;
    endfunction

    function automatic logic signed [5:0] sat6_inc(input logic signed [5:0] v, input logic inc);
        if (inc) return (v == 6'sd31)  ? 6'sd31  : (v + 6'sd1);
        else     return (v == -6'sd32) ? -6'sd32 : (v - 6'sd1);
    endfunction

    // Combinational lookup for one PC
    function automatic bp_lookup_t lookup_pc(input logic [31:0] pc);
        bp_lookup_t info;
        loop_entry_t le;
        logic signed [8:0] sum;
        logic [LOOP_W-1:0] lidx;
        logic [9:0] ltag;
        info = '0;
        info.base_idx  = pc[8:2];
        info.alternate = base_ctr[pc[8:2]][1];
        info.primary   = info.alternate;

        // 5-bank TAGE lookup
        for (int b = 0; b < BP_BANKS; b++) begin
            direction_t ent;
            info.idx[b]  = pc[8:2] ^ pc[15:9] ^ fold7(path_hist, b);
            info.tags[b] = pc[18:9] ^ pc[11:2] ^ fold10(path_hist, b);
            ent          = dir_table[b][info.idx[b]];
            if (ent.valid && ent.tag_bits == info.tags[b]) begin
                info.provider_id = 3'(b + 1);
                info.primary     = ent.ctr[2];
                info.weak_ctr    = (ent.ctr == 3'd3 || ent.ctr == 3'd4);
                info.strong_ctr  = (ent.ctr == 3'd0 || ent.ctr == 3'd7);
            end
        end
        info.tage_pred = (info.weak_ctr && use_alt[pc[5:2]][3]) ? info.alternate : info.primary;

        // Loop Predictor lookup (overrides TAGE on confident exit iteration of >=8-trip loops)
        lidx = pc[LOOP_W+1:2];
        ltag = pc[LOOP_W+11:LOOP_W+2];
        le   = loop_tab[lidx];
        info.loop_idx = 5'(lidx);
        if (le.valid && le.tag == ltag) begin
            info.loop_hit = 1'b1;
            if (le.conf >= 3'd4 && le.past_iter >= 10'd8 && le.cur_iter == le.past_iter) begin
                info.loop_override = 1'b1;
                info.loop_pred     = !le.dir;
            end
        end

        // Statistical Corrector lookup (4 x 128-entry GEHL tables, confidence-scaled threshold)
        info.sc_idx[0] = pc[8:2];
        info.sc_idx[1] = pc[8:2] ^ path_hist[6:0];
        info.sc_idx[2] = pc[8:2] ^ path_hist[13:7] ^ path_hist[20:14];
        info.sc_idx[3] = pc[8:2] ^ path_hist[27:21] ^ {info.provider_id, info.tage_pred, 3'b000};
        sum = 9'sd4
            + ($signed({{3{sc_tab[0][info.sc_idx[0]][5]}}, sc_tab[0][info.sc_idx[0]]}) <<< 1)
            + ($signed({{3{sc_tab[1][info.sc_idx[1]][5]}}, sc_tab[1][info.sc_idx[1]]}) <<< 1)
            + ($signed({{3{sc_tab[2][info.sc_idx[2]][5]}}, sc_tab[2][info.sc_idx[2]]}) <<< 1)
            + ($signed({{3{sc_tab[3][info.sc_idx[3]][5]}}, sc_tab[3][info.sc_idx[3]]}) <<< 1);
        info.sc_sum = sum;

        if (info.loop_override) begin
            info.prediction = info.loop_pred;
        end else if (((!sum[8]) != info.tage_pred) &&
                     (abs9(sum) > (info.strong_ctr ? (sc_thresh + 9'sd32) : sc_thresh))) begin
            info.sc_override = 1'b1;
            info.prediction  = !sum[8];
        end else begin
            info.prediction = info.tage_pred;
        end
        return info;
    endfunction

    always_comb begin
        pred0 = lookup_pc(pc0);
        pred1 = lookup_pc(pc1);
    end

    // Unified commit training task (also callable directly from tb_tage)
    task automatic train(input bp_lookup_t key, input logic [31:0] pc, input logic taken);
        logic        allocated;
        logic [1:0]  base;
        logic [3:0]  alt;
        logic [LOOP_W-1:0] lidx;
        logic [9:0]  ltag;
        loop_entry_t le;
        logic        sc_pred;

        // 1. Base & use_alt update
        base = base_ctr[key.base_idx];
        if (taken && base != 2'd3)  base_ctr[key.base_idx] <= base + 2'd1;
        if (!taken && base != 2'd0) base_ctr[key.base_idx] <= base - 2'd1;

        alt = use_alt[key.base_idx[3:0]];
        if (key.weak_ctr && key.primary != key.alternate) begin
            if (key.alternate == taken && alt != 4'd15) use_alt[key.base_idx[3:0]] <= alt + 4'd1;
            if (key.primary   == taken && alt != 4'd0)  use_alt[key.base_idx[3:0]] <= alt - 4'd1;
        end

        // 2. TAGE 5-bank update & allocation
        allocated = 1'b0;
        for (int b = 0; b < BP_BANKS; b++) begin
            direction_t ent;
            ent = dir_table[b][key.idx[b]];
            if (int'(key.provider_id) == (b + 1) && ent.valid && ent.tag_bits == key.tags[b]) begin
                if (taken && ent.ctr != 3'd7)  ent.ctr = ent.ctr + 3'd1;
                if (!taken && ent.ctr != 3'd0) ent.ctr = ent.ctr - 3'd1;
                if (key.primary != key.alternate) begin
                    if (key.primary == taken && ent.useful != 2'd3) ent.useful = ent.useful + 2'd1;
                    if (key.primary != taken && ent.useful != 2'd0) ent.useful = ent.useful - 2'd1;
                end
                dir_table[b][key.idx[b]] <= ent;
            end else if (!allocated && key.tage_pred != taken && b >= int'(key.provider_id)) begin
                if (!ent.valid || ent.useful == 2'd0) begin
                    ent       = {1'b1, key.tags[b], taken, ~taken, ~taken, 2'b00};
                    allocated = 1'b1;
                end else begin
                    ent.useful = ent.useful - 2'd1;
                end
                dir_table[b][key.idx[b]] <= ent;
            end
        end

        // 3. Loop predictor update
        lidx = pc[LOOP_W+1:2];
        ltag = pc[LOOP_W+11:LOOP_W+2];
        le   = loop_tab[lidx];
        if (le.valid && le.tag == ltag) begin
            if (taken == le.dir) begin
                if (le.cur_iter != 10'h3FF) le.cur_iter = le.cur_iter + 10'd1;
                else begin
                    // Exceeded 10-bit trip count -> not a small constant loop
                    le.conf     = 3'd0;
                    le.cur_iter = 10'd0;
                end
            end else begin
                // Loop exited (or polarity wrong if cur_iter == 0)
                if (le.cur_iter == 10'd0) begin
                    le.dir       = taken;
                    le.cur_iter  = 10'd1;
                    le.past_iter = 10'd0;
                    le.conf      = 3'd0;
                end else if (le.cur_iter == le.past_iter && le.cur_iter >= 10'd2) begin
                    if (le.conf != 3'd7) le.conf = le.conf + 3'd1;
                    le.age      = 3'd7;
                    le.cur_iter = 10'd0;
                end else begin
                    le.past_iter = le.cur_iter;
                    le.conf      = 3'd0;
                    if (le.age != 3'd0) le.age = le.age - 3'd1;
                    le.cur_iter  = 10'd0;
                end
            end
            loop_tab[lidx] <= le;
        end else if (key.tage_pred != taken) begin
            // Allocate on TAGE mispredict if slot free or aged out
            if (!le.valid || le.age == 3'd0) begin
                loop_tab[lidx] <= '{
                    valid:     1'b1,
                    tag:       ltag,
                    dir:       !taken,
                    past_iter: 10'd0,
                    cur_iter:  10'd0,
                    conf:      3'd0,
                    age:       3'd3
                };
            end else begin
                le.age = le.age - 3'd1;
                loop_tab[lidx] <= le;
            end
        end

        // 4. Statistical Corrector update
        sc_pred = !key.sc_sum[8];
        if ((sc_pred != taken) || (abs9(key.sc_sum) < (sc_thresh + 9'sd12))) begin
            for (int t = 0; t < 4; t++)
                sc_tab[t][key.sc_idx[t]] <= sat6_inc(sc_tab[t][key.sc_idx[t]], taken);
        end
        if (sc_pred != key.tage_pred) begin
            if (sc_pred == taken) begin
                if (sc_thresh > 9'sd32) sc_thresh <= sc_thresh - 9'sd1;
            end else begin
                if (sc_thresh < 9'sd112) sc_thresh <= sc_thresh + 9'sd2;
            end
        end

        if (key.loop_override) perf_loop_overrides <= perf_loop_overrides + 32'd1;
        if (key.sc_override)   perf_sc_overrides   <= perf_sc_overrides + 32'd1;
    endtask

    // Sequential state update (training, 192-bit path history, and RAS)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            path_hist           <= '0;
            sc_thresh           <= 9'sd48;
            spec_ras_sp         <= '0;
            spec_ras_cnt        <= '0;
            arch_ras_sp         <= '0;
            arch_ras_cnt        <= '0;
            perf_loop_overrides <= 32'd0;
            perf_sc_overrides   <= 32'd0;
            perf_ras_pushes     <= 32'd0;
            perf_ras_pops       <= 32'd0;
            for (int i = 0; i < 128; i++) begin
                base_ctr[i] <= 2'b01;
                for (int b = 0; b < BP_BANKS; b++) dir_table[b][i] <= '0;
            end
            for (int i = 0; i < 16; i++) use_alt[i] <= 4'd7;
            for (int i = 0; i < LOOP_ENTRIES; i++) loop_tab[i] <= '0;
            for (int t = 0; t < 4; t++)
                for (int i = 0; i < 128; i++) sc_tab[t][i] <= 6'sd0;
            for (int i = 0; i < RAS_DEPTH; i++) begin
                spec_ras_pc[i] <= 32'd0; spec_ras_t[i] <= 1'b0;
                arch_ras_pc[i] <= 32'd0; arch_ras_t[i] <= 1'b0;
            end
        end else begin
            // 1. Commit training & 192-bit global history shift
            if (upd0_valid && upd1_valid) begin
                train(upd0_key, upd0_pc, upd0_taken);
                train(upd1_key, upd1_pc, upd1_taken);
                path_hist <= {path_hist[BP_HIST_W-3:0], upd0_taken, upd1_taken};
            end else if (upd0_valid) begin
                train(upd0_key, upd0_pc, upd0_taken);
                path_hist <= {path_hist[BP_HIST_W-2:0], upd0_taken};
            end else if (upd1_valid) begin
                train(upd1_key, upd1_pc, upd1_taken);
                path_hist <= {path_hist[BP_HIST_W-2:0], upd1_taken};
            end

            // 2. Architectural RAS commit update (compute next architectural state for flush recovery)
            begin
                logic [RAS_W-1:0] na_sp;
                logic [RAS_W:0]   na_cnt;
                logic [31:0]      na_pc [0:RAS_DEPTH-1];
                logic             na_t  [0:RAS_DEPTH-1];
                na_sp  = arch_ras_sp;
                na_cnt = arch_ras_cnt;
                for (int i = 0; i < RAS_DEPTH; i++) begin
                    na_pc[i] = arch_ras_pc[i];
                    na_t[i]  = arch_ras_t[i];
                end
                if (arch_ras_push0) begin
                    na_pc[na_sp] = arch_ras_push0_pc;
                    na_t[na_sp]  = arch_ras_push0_t;
                    na_sp        = na_sp + RAS_W'(1);
                    if (int'(na_cnt) < RAS_DEPTH) na_cnt = na_cnt + (RAS_W+1)'(1);
                end else if (arch_ras_pop0 && na_cnt != '0) begin
                    na_sp  = na_sp - RAS_W'(1);
                    na_cnt = na_cnt - (RAS_W+1)'(1);
                end
                if (arch_ras_push1) begin
                    na_pc[na_sp] = arch_ras_push1_pc;
                    na_t[na_sp]  = arch_ras_push1_t;
                    na_sp        = na_sp + RAS_W'(1);
                    if (int'(na_cnt) < RAS_DEPTH) na_cnt = na_cnt + (RAS_W+1)'(1);
                end

                arch_ras_sp  <= na_sp;
                arch_ras_cnt <= na_cnt;
                for (int i = 0; i < RAS_DEPTH; i++) begin
                    arch_ras_pc[i] <= na_pc[i];
                    arch_ras_t[i]  <= na_t[i];
                end

                // 3. Speculative RAS update (starts from architectural RAS when ras_flush is active)
                begin
                    logic [RAS_W-1:0] ns_sp;
                    logic [RAS_W:0]   ns_cnt;
                    if (ras_flush) begin
                        ns_sp  = na_sp;
                        ns_cnt = na_cnt;
                        for (int i = 0; i < RAS_DEPTH; i++) begin
                            spec_ras_pc[i] <= na_pc[i];
                            spec_ras_t[i]  <= na_t[i];
                        end
                    end else begin
                        ns_sp  = spec_ras_sp;
                        ns_cnt = spec_ras_cnt;
                    end
                    if (ras_push0) begin
                        spec_ras_pc[ns_sp] <= ras_push0_pc;
                        spec_ras_t[ns_sp]  <= ras_push0_t;
                        ns_sp              = ns_sp + RAS_W'(1);
                        if (int'(ns_cnt) < RAS_DEPTH) ns_cnt = ns_cnt + (RAS_W+1)'(1);
                        perf_ras_pushes    <= perf_ras_pushes + 32'd1;
                    end else if (ras_pop0 && ns_cnt != '0) begin
                        ns_sp         = ns_sp - RAS_W'(1);
                        ns_cnt        = ns_cnt - (RAS_W+1)'(1);
                        perf_ras_pops <= perf_ras_pops + 32'd1;
                    end
                    if (ras_push1) begin
                        spec_ras_pc[ns_sp] <= ras_push1_pc;
                        spec_ras_t[ns_sp]  <= ras_push1_t;
                        ns_sp              = ns_sp + RAS_W'(1);
                        if (int'(ns_cnt) < RAS_DEPTH) ns_cnt = ns_cnt + (RAS_W+1)'(1);
                        perf_ras_pushes    <= perf_ras_pushes + 32'd1 + 32'(ras_push0);
                    end else if (ras_pop1 && ns_cnt != '0) begin
                        ns_sp         = ns_sp - RAS_W'(1);
                        ns_cnt        = ns_cnt - (RAS_W+1)'(1);
                        perf_ras_pops <= perf_ras_pops + 32'd1 + 32'(ras_pop0);
                    end
                    spec_ras_sp  <= ns_sp;
                    spec_ras_cnt <= ns_cnt;
                end
            end
        end
    end
endmodule
