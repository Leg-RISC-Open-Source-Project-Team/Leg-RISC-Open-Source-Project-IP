`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg v6 / Legv6Embedded Profile
// Module:  radix_embedded0_core
// Clean-Room Legv6Embedded M0-Class Processor Core ("Leg Radix-Embedded0")
// Designed on the backward-compatible Leg v7 clean-room micro-op foundation.
//
// Key Architectural Features:
// - Full -mcpu=cortex-m0 Thumb ISA (T16 + 32-bit BL, MRS, MSR, DSB, DMB, ISB)
//   with optional v7 upward-compatibility mode (STRICT_V6M_ISA = 0 default)
// - Compact 3-Stage In-Order Pipeline (IF -> ID -> EX) with zero-wait loads
// - CPUID = 0x4C06_C200 ('L', Legv6Embedded, M0 Part 0xC20)
// - 2-bit Priority LegVIC (PRIO_MASK = 8'hC0, 4 levels) supporting up to 32
//   External IRQs (IRQ0..IRQ31), SVCall (#11), PendSV (#14), SysTick (#15)
// - Banked MSP / PSP, PRIMASK, CONTROL, WFI / WFE / SEV event interface
// - Native LegFabric-MC multi-core interconnect hooks
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded0_core
    import legv7_pkg::*;
#(
    parameter int          PATENT_EPOCH   = 2026,
    parameter logic [31:0] INIT_VTOR      = 32'h0000_0000,
    parameter bit          STRICT_V6M_ISA = 1'b0 // 0 = v7 backward-compatible superset; 1 = strict v6-M subset
)(
    input  logic        clk,
    input  logic        rst_n,

    // Harvard Instruction Fetch Bus
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata_lo,
    input  logic [31:0] imem_rdata_hi,

    // Zero-Wait Data Bus + LegFabric-MC Multi-Core Hooks
    output logic [31:0] dmem_raddr,
    output logic        dmem_ren,
    output logic        dmem_req,
    output logic        dmem_we,
    output logic [3:0]  dmem_be,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    input  logic [31:0] dmem_rdata,
    input  logic        dmem_ready    = 1'b1,
    output logic [1:0]  excl_op,
    output logic [31:2] excl_paddr,
    input  logic        excl_strex_ok = 1'b1,

    // Up to 32 External Interrupts + Multi-Core Event Bus
    input  logic [31:0] ext_irq,
    input  logic        event_in      = 1'b0,
    output logic        sev_out,

    // Hardware Telemetry & Debug
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_xpsr,
    output logic [31:0] dbg_msp,
    output logic [31:0] dbg_psp,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_irqs
);

    localparam logic [7:0] PRIO_MASK = 8'hC0; // Architectural 2-bit M0 priority (4 levels)

    logic [31:0] gpr [0:12];
    logic [31:0] msp, psp, lr, pc;
    logic [3:0]  apsr_nzcv;
    logic        apsr_q;
    logic [7:0]  epsr_it;
    logic [8:0]  ipsr;
    logic        handler_mode;
    logic        primask;
    logic [1:0]  control_reg;
    logic        event_reg;
    logic        excl_armed;
    logic [31:2] excl_addr;

    // LegVIC (32 External IRQs + SysTick + PendSV + SVCall)
    logic [23:0] syst_rvr, syst_cvr;
    logic [2:0]  syst_csr;
    logic        syst_countflag;
    logic        systick_pending;
    logic        pendsv_pending;
    logic [31:0] nvic_iser;
    logic [31:0] nvic_ipend;
    logic [31:0] ext_irq_prev;
    logic [7:0]  nvic_ipr [0:31];
    logic [7:0]  shpr_svc, shpr_pendsv, shpr_systick;
    logic [47:0] exc_active;

    logic use_psp;
    assign use_psp = (~handler_mode) & control_reg[1];

    function automatic logic [31:0] read_reg(input logic [3:0] idx, input logic [31:0] cur_pc);
        if (idx < 4'd13)       return gpr[idx];
        else if (idx == 4'd13) return use_psp ? psp : msp;
        else if (idx == 4'd14) return lr;
        else                   return cur_pc + 32'd4;
    endfunction

    logic [15:0] fetch_hw0, fetch_hw1;
    assign imem_addr = {pc[31:2], 2'b00};
    always_comb begin
        if (pc[1] == 1'b0) begin
            fetch_hw0 = imem_rdata_lo[15:0];
            fetch_hw1 = imem_rdata_lo[31:16];
        end else begin
            fetch_hw0 = imem_rdata_lo[31:16];
            fetch_hw1 = imem_rdata_hi[15:0];
        end
    end

    typedef enum logic [3:0] {
        ST_RESET_VEC0  = 4'd0,
        ST_RESET_VEC1  = 4'd1,
        ST_PIPE_RUN    = 4'd2,
        ST_MULTI_STEP  = 4'd3,
        ST_MULTI_LWAIT = 4'd4,
        ST_EXC_PUSH    = 4'd5,
        ST_EXC_VEC     = 4'd6,
        ST_EXC_POP     = 4'd7
    } m0_state_e;

    m0_state_e   state;
    logic        id_valid;
    logic [31:0] id_pc;
    logic [15:0] id_hw0, id_hw1;

    leg_uop_t dec_uop;
    legv7_t32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (1'b0),
        .ALLOW_VFP    (1'b0),
        .ALLOW_CP     (1'b0)
    ) u_dec (
        .hw0      (id_hw0),
        .hw1      (id_hw1),
        .pc       (id_pc),
        .it_state (epsr_it),
        .cin      (apsr_nzcv[1]),
        .uop      (dec_uop)
    );

    // Optional strict v6-M instruction filter (when STRICT_V6M_ISA=1, only v6-M 32-bit BL/MRS/MSR/DSB/DMB/ISB allowed)
    logic v6m_illegal;
    always_comb begin
        v6m_illegal = 1'b0;
        if (STRICT_V6M_ISA) begin
            if (dec_uop.is_32bit) begin
                if (!(dec_uop.uclass == UOP_BRANCH && dec_uop.branch_link) &&
                    !(dec_uop.uclass == UOP_SYS_PSR) &&
                    !(dec_uop.uclass == UOP_BARRIER))
                    v6m_illegal = 1'b1;
            end else if (dec_uop.uclass == UOP_IT || dec_uop.cbz_check) begin
                v6m_illegal = 1'b1;
            end
        end
    end

    logic [31:0] alu_rn, alu_rm, alu_ra, alu_res, alu_res_hi;
    logic [3:0]  alu_nzcv;
    logic        alu_q;
    always_comb begin
        alu_rn = read_reg(dec_uop.rn, id_pc);
        if (dec_uop.rn == 4'd15 && (dec_uop.uclass == UOP_LOAD || (dec_uop.uclass == UOP_ALU && (dec_uop.alu_op == ALU_ADD || dec_uop.alu_op == ALU_SUB))))
            alu_rn = (id_pc + 32'd4) & 32'hFFFF_FFFC;
        alu_rm = read_reg(dec_uop.rm, id_pc);
        alu_ra = read_reg(dec_uop.ra, id_pc);
    end

    legv7_alu_shifter #(.ENABLE_MUL(1'b1), .ENABLE_DIV(1'b0), .ENABLE_QALU(1'b0)) u_alu (
        .uop        (dec_uop),
        .rn_val     (alu_rn),
        .rm_val     (alu_rm),
        .ra_val     (alu_ra),
        .nzcv_in    (apsr_nzcv),
        .q_in       (apsr_q),
        .res_out    (alu_res),
        .res_hi_out (alu_res_hi),
        .nzcv_out   (alu_nzcv),
        .q_out      (alu_q)
    );

    // 2-bit Priority Arbitration across SVCall, PendSV, SysTick, and IRQ0..IRQ31
    function automatic logic [8:0] pri9(input logic [7:0] p);
        return {1'b0, (p & PRIO_MASK)} + 9'd1;
    endfunction

    logic       irq_take;
    logic [8:0] irq_vec_num;
    logic [8:0] best_pri, act_pri, exec_pri;
    always_comb begin
        act_pri = 9'h1FF;
        if (exc_active[3])  act_pri = 9'd0;
        if (exc_active[11] && pri9(shpr_svc)     < act_pri) act_pri = pri9(shpr_svc);
        if (exc_active[14] && pri9(shpr_pendsv)  < act_pri) act_pri = pri9(shpr_pendsv);
        if (exc_active[15] && pri9(shpr_systick) < act_pri) act_pri = pri9(shpr_systick);
        for (int i = 0; i < 32; i++)
            if (exc_active[16+i] && pri9(nvic_ipr[i]) < act_pri) act_pri = pri9(nvic_ipr[i]);
        exec_pri = act_pri;
        if (primask && exec_pri > 9'd1) exec_pri = 9'd1;

        best_pri    = 9'h1FF;
        irq_vec_num = 9'd0;
        if (pendsv_pending  && pri9(shpr_pendsv)  < best_pri) begin best_pri = pri9(shpr_pendsv);  irq_vec_num = 9'd14; end
        if (systick_pending && pri9(shpr_systick) < best_pri) begin best_pri = pri9(shpr_systick); irq_vec_num = 9'd15; end
        for (int i = 0; i < 32; i++) begin
            if (nvic_ipend[i] && nvic_iser[i] && pri9(nvic_ipr[i]) < best_pri) begin
                best_pri    = pri9(nvic_ipr[i]);
                irq_vec_num = 9'd16 + i[8:0];
            end
        end
        irq_take = (best_pri < exec_pri);
    end

    logic [31:0] cur_sp, entry_frame;
    logic        entry_align;
    assign cur_sp      = use_psp ? psp : msp;
    assign entry_align = cur_sp[2];
    assign entry_frame = (cur_sp - 32'd32) & 32'hFFFF_FFF8;

    function automatic logic [3:0] lowest_bit16(input logic [15:0] m);
        for (int i = 0; i < 16; i++) if (m[i]) return i[3:0];
        return 4'd0;
    endfunction

    function automatic logic [4:0] popcount16(input logic [15:0] m);
        logic [4:0] cnt;
        cnt = 5'd0;
        for (int i = 0; i < 16; i++) cnt = cnt + {4'd0, m[i]};
        return cnt;
    endfunction

    logic [15:0] multi_mask;
    logic [31:0] multi_addr, multi_wb_val;
    logic [3:0]  multi_rn, multi_cur_reg;
    logic        multi_is_load, multi_do_wb;

    logic [3:0]  exc_idx;
    logic [8:0]  exc_num_latched;
    logic [31:0] exc_sp_base, exc_ret_pc, exc_saved_xpsr;
    logic        exc_use_psp;

    logic [31:0] ls_offset, ls_eff_addr, ls_wb_addr;
    always_comb begin
        ls_offset   = dec_uop.use_imm ? dec_uop.imm32 : (alu_rm << dec_uop.sh_amt);
        ls_wb_addr  = dec_uop.mem_add ? (alu_rn + ls_offset) : (alu_rn - ls_offset);
        ls_eff_addr = dec_uop.mem_pre ? ls_wb_addr : alu_rn;
    end

    function automatic logic [31:0] ppb_read(input logic [31:0] addr);
        if (addr >= 32'hE000_E400 && addr <= 32'hE000_E41C) begin
            int base_i;
            base_i = int'(addr[4:2]) * 4;
            return {nvic_ipr[base_i+3], nvic_ipr[base_i+2], nvic_ipr[base_i+1], nvic_ipr[base_i]};
        end
        case (addr)
            32'hE000_E010: return {15'd0, syst_countflag, 13'd0, syst_csr};
            32'hE000_E014: return {8'd0, syst_rvr};
            32'hE000_E018: return {8'd0, syst_cvr};
            32'hE000_E100, 32'hE000_E180: return nvic_iser;
            32'hE000_E200, 32'hE000_E280: return nvic_ipend;
            32'hE000_ED00: return 32'h4C06_C200; // Leg Radix-Embedded0 (M0) CPUID
            32'hE000_ED04: return {3'd0, pendsv_pending, 1'b0, systick_pending, 3'd0,
                                   |(nvic_ipend & nvic_iser),
                                   1'b0, ((best_pri == 9'h1FF) ? 9'd0 : irq_vec_num),
                                   1'b0, 2'd0, ipsr};
            32'hE000_ED08: return INIT_VTOR;
            32'hE000_ED0C: return 32'hFA05_0000;
            32'hE000_ED14: return 32'h0000_0208; // CCR.STKALIGN=1, UNALIGN_TRP=1
            32'hE000_ED1C: return {shpr_svc, 24'd0};
            32'hE000_ED20: return {shpr_systick, shpr_pendsv, 16'd0};
            default:       return 32'd0;
        endcase
    endfunction

    assign dmem_raddr = (state == ST_PIPE_RUN) ? {ls_eff_addr[31:2], 2'b00} : dmem_addr;

    logic pipe_exec_fire;
    assign pipe_exec_fire = (state == ST_PIPE_RUN) && !(dmem_req && !dmem_ready) &&
                            !(irq_take && id_valid && !it_is_active(epsr_it)) &&
                            id_valid && !dec_uop.illegal && !dec_uop.quarantined && !v6m_illegal &&
                            eval_cond(dec_uop.cond, apsr_nzcv);

    assign dmem_ren   = pipe_exec_fire && (dec_uop.uclass == UOP_LOAD) && (ls_eff_addr[31:12] != 20'hE000E);
    assign excl_paddr = ls_eff_addr[31:2];
    assign sev_out    = pipe_exec_fire && (dec_uop.uclass == UOP_BARRIER) && (dec_uop.sub_op == 4'd5);

    always_comb begin
        excl_op = 2'b00;
        if ((state == ST_PIPE_RUN) && !(dmem_req && !dmem_ready) && irq_take && id_valid && !it_is_active(epsr_it))
            excl_op = 2'b11;
        else if (pipe_exec_fire) begin
            if (dec_uop.uclass == UOP_LOAD && dec_uop.mem_excl)         excl_op = 2'b01;
            else if (dec_uop.uclass == UOP_STORE && dec_uop.mem_excl)   excl_op = 2'b10;
            else if (dec_uop.uclass == UOP_SVC_SMC)                     excl_op = 2'b11;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 13; i++) gpr[i] <= 32'd0;
            msp             <= 32'h0000_1000;
            psp             <= 32'h0000_0800;
            lr              <= 32'hFFFF_FFFF;
            pc              <= INIT_VTOR;
            apsr_nzcv       <= 4'b0000;
            apsr_q          <= 1'b0;
            epsr_it         <= 8'h00;
            ipsr            <= 9'd0;
            handler_mode    <= 1'b0;
            primask         <= 1'b0;
            control_reg     <= 2'b00;
            event_reg       <= 1'b0;
            excl_armed      <= 1'b0;
            excl_addr       <= 30'd0;
            syst_rvr        <= 24'd0;
            syst_cvr        <= 24'd0;
            syst_csr        <= 3'b100;
            syst_countflag  <= 1'b0;
            systick_pending <= 1'b0;
            pendsv_pending  <= 1'b0;
            nvic_iser       <= 32'd0;
            nvic_ipend      <= 32'd0;
            ext_irq_prev    <= 32'd0;
            for (int i = 0; i < 32; i++) nvic_ipr[i] <= 8'h00;
            shpr_svc        <= 8'h00;
            shpr_pendsv     <= 8'h00;
            shpr_systick    <= 8'h00;
            exc_active      <= 48'd0;
            id_valid        <= 1'b0;
            id_pc           <= 32'd0;
            id_hw0          <= 16'hBF00;
            id_hw1          <= 16'hBF00;
            dmem_req        <= 1'b0;
            dmem_we         <= 1'b0;
            dmem_be         <= 4'b0000;
            dmem_addr       <= 32'd0;
            dmem_wdata      <= 32'd0;
            perf_cycles     <= 32'd0;
            perf_instret    <= 32'd0;
            perf_irqs       <= 32'd0;
            state           <= ST_RESET_VEC0;
        end else begin
            perf_cycles  <= perf_cycles + 32'd1;
            ext_irq_prev <= ext_irq;
            for (int i = 0; i < 32; i++) begin
                logic in_svc;
                in_svc = exc_active[16+i] ||
                         ((state == ST_EXC_PUSH || state == ST_EXC_VEC) && (exc_num_latched == (9'd16 + 9'(i))));
                if ((ext_irq[i] && !ext_irq_prev[i]) || (ext_irq[i] && !in_svc))
                    nvic_ipend[i] <= 1'b1;
            end
            if (event_in || |(ext_irq)) event_reg <= 1'b1;

            if (syst_csr[0]) begin
                if (syst_cvr == 24'd0) begin
                    syst_cvr <= syst_rvr;
                end else if (syst_cvr == 24'd1) begin
                    syst_cvr       <= 24'd0;
                    syst_countflag <= 1'b1;
                    if (syst_csr[1]) systick_pending <= 1'b1;
                end else begin
                    syst_cvr <= syst_cvr - 24'd1;
                end
            end

            if (!(dmem_req && !dmem_ready)) begin
                dmem_req <= 1'b0;
                dmem_we  <= 1'b0;

                case (state)
                    ST_RESET_VEC0: begin
                        msp      <= imem_rdata_lo;
                        pc       <= {imem_rdata_hi[31:1], 1'b0};
                        id_valid <= 1'b0;
                        state    <= ST_RESET_VEC1;
                    end

                    ST_RESET_VEC1: begin
                        id_valid <= 1'b1;
                        id_pc    <= pc;
                        id_hw0   <= fetch_hw0;
                        id_hw1   <= fetch_hw1;
                        pc       <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                        state    <= ST_PIPE_RUN;
                    end

                    ST_PIPE_RUN: begin
                        if (irq_take && id_valid && !it_is_active(epsr_it)) begin
                            exc_num_latched <= irq_vec_num;
                            exc_use_psp     <= use_psp;
                            exc_sp_base     <= entry_frame;
                            exc_ret_pc      <= id_pc;
                            exc_saved_xpsr  <= {apsr_nzcv, apsr_q, epsr_it[1:0], 1'b1, 8'd0, epsr_it[7:2], entry_align, ipsr};
                            exc_idx         <= 4'd0;
                            if (irq_vec_num == 9'd14)      pendsv_pending  <= 1'b0;
                            else if (irq_vec_num == 9'd15) systick_pending <= 1'b0;
                            else if (irq_vec_num >= 9'd16) nvic_ipend[irq_vec_num - 9'd16] <= 1'b0;
                            id_valid        <= 1'b0;
                            perf_irqs       <= perf_irqs + 32'd1;
                            state           <= ST_EXC_PUSH;
                        end else if (!id_valid) begin
                            id_valid <= 1'b1;
                            id_pc    <= pc;
                            id_hw0   <= fetch_hw0;
                            id_hw1   <= fetch_hw1;
                            pc       <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                        end else begin
                            id_valid     <= 1'b1;
                            id_pc        <= pc;
                            id_hw0       <= fetch_hw0;
                            id_hw1       <= fetch_hw1;
                            pc           <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                            perf_instret <= perf_instret + 32'd1;

                            if (it_is_active(epsr_it) && dec_uop.uclass != UOP_IT)
                                epsr_it <= it_advance(epsr_it);

                            if (dec_uop.illegal || dec_uop.quarantined || v6m_illegal) begin
                                exc_num_latched <= 9'd3;
                                exc_use_psp     <= use_psp;
                                exc_sp_base     <= entry_frame;
                                exc_ret_pc      <= id_pc;
                                exc_saved_xpsr  <= {apsr_nzcv, apsr_q, 2'b00, 1'b1, 14'd0, entry_align, ipsr};
                                exc_idx         <= 4'd0;
                                id_valid        <= 1'b0;
                                state           <= ST_EXC_PUSH;
                            end else if (eval_cond(dec_uop.cond, apsr_nzcv)) begin
                                case (dec_uop.uclass)
                                    UOP_IT: epsr_it <= dec_uop.sysm;

                                    UOP_ALU, UOP_MOVT, UOP_MUL, UOP_MULL, UOP_BITFIELD, UOP_MISC: begin
                                        if (dec_uop.set_flags) apsr_nzcv <= alu_nzcv;
                                        apsr_q <= alu_q;
                                        if (dec_uop.rd_write) begin
                                            if (dec_uop.rd < 4'd13)       gpr[dec_uop.rd] <= alu_res;
                                            else if (dec_uop.rd == 4'd13) begin
                                                if (use_psp) psp <= {alu_res[31:2], 2'b00}; else msp <= {alu_res[31:2], 2'b00};
                                            end else if (dec_uop.rd == 4'd14) lr <= alu_res;
                                            else begin
                                                pc       <= {alu_res[31:1], 1'b0};
                                                id_valid <= 1'b0;
                                                epsr_it  <= 8'h00;
                                            end
                                        end
                                    end

                                    UOP_BRANCH: begin
                                        if (!dec_uop.cbz_check ||
                                            (!dec_uop.cbz_nz && alu_rn == 32'd0) ||
                                            (dec_uop.cbz_nz && alu_rn != 32'd0)) begin
                                            if (dec_uop.branch_link)
                                                lr <= (id_pc + (dec_uop.is_32bit ? 32'd4 : 32'd2)) | 32'd1;
                                            pc       <= (id_pc + 32'd4 + dec_uop.imm32) & 32'hFFFF_FFFE;
                                            id_valid <= 1'b0;
                                            epsr_it  <= 8'h00;
                                        end
                                    end

                                    UOP_BX: begin
                                        if (dec_uop.branch_link)
                                            lr <= (id_pc + (dec_uop.is_32bit ? 32'd4 : 32'd2)) | 32'd1;
                                        if (handler_mode && alu_rm[31:4] == 28'hFFFFFFF) begin
                                            exc_active[ipsr[5:0]] <= 1'b0;
                                            exc_use_psp    <= (alu_rm[3:0] == 4'hD);
                                            exc_sp_base    <= (alu_rm[3:0] == 4'hD) ? psp : msp;
                                            handler_mode   <= (alu_rm[3:0] == 4'h1);
                                            control_reg[1] <= (alu_rm[3:0] == 4'hD);
                                            exc_idx        <= 4'd0;
                                            id_valid       <= 1'b0;
                                            dmem_req       <= 1'b1;
                                            dmem_we        <= 1'b0;
                                            dmem_addr      <= (alu_rm[3:0] == 4'hD) ? psp : msp;
                                            state          <= ST_EXC_POP;
                                        end else begin
                                            pc       <= {alu_rm[31:1], 1'b0};
                                            id_valid <= 1'b0;
                                            epsr_it  <= 8'h00;
                                        end
                                    end

                                    UOP_SVC_SMC: begin
                                        exc_num_latched <= 9'd11;
                                        exc_use_psp     <= use_psp;
                                        exc_sp_base     <= entry_frame;
                                        exc_ret_pc      <= id_pc + (dec_uop.is_32bit ? 32'd4 : 32'd2);
                                        exc_saved_xpsr  <= {apsr_nzcv, apsr_q, 2'b00, 1'b1, 14'd0, entry_align, ipsr};
                                        exc_idx         <= 4'd0;
                                        id_valid        <= 1'b0;
                                        perf_irqs       <= perf_irqs + 32'd1;
                                        state           <= ST_EXC_PUSH;
                                    end

                                    UOP_LOAD: begin
                                        logic [31:0] fast_raw, fast_rval;
                                        logic [7:0]  fast_rb;
                                        logic [15:0] fast_rh;
                                        if (dec_uop.mem_wb && dec_uop.rn != dec_uop.rd) begin
                                            if (dec_uop.rn < 4'd13) gpr[dec_uop.rn] <= ls_wb_addr;
                                            else if (dec_uop.rn == 4'd13) begin
                                                if (use_psp) psp <= ls_wb_addr; else msp <= ls_wb_addr;
                                            end else if (dec_uop.rn == 4'd14) lr <= ls_wb_addr;
                                        end
                                        if (dec_uop.mem_excl) begin
                                            excl_armed <= 1'b1;
                                            excl_addr  <= ls_eff_addr[31:2];
                                        end
                                        if (ls_eff_addr[31:12] == 20'hE000E) begin
                                            fast_raw = ppb_read({ls_eff_addr[31:2], 2'b00});
                                            if (ls_eff_addr == 32'hE000_E010) syst_countflag <= 1'b0;
                                        end else begin
                                            fast_raw = dmem_rdata;
                                            if (dmem_req && dmem_we && dmem_addr[31:2] == ls_eff_addr[31:2]) begin
                                                for (int b = 0; b < 4; b++)
                                                    if (dmem_be[b]) fast_raw[8*b +: 8] = dmem_wdata[8*b +: 8];
                                            end
                                        end
                                        fast_rb = (fast_raw >> (ls_eff_addr[1:0] * 8)) & 8'hFF;
                                        fast_rh = ls_eff_addr[1] ? fast_raw[31:16] : fast_raw[15:0];
                                        case (dec_uop.mem_size)
                                            2'b00: fast_rval = dec_uop.mem_signed ? {{24{fast_rb[7]}}, fast_rb} : {24'd0, fast_rb};
                                            2'b01: fast_rval = dec_uop.mem_signed ? {{16{fast_rh[15]}}, fast_rh} : {16'd0, fast_rh};
                                            default: fast_rval = fast_raw;
                                        endcase
                                        if (dec_uop.rd < 4'd13)       gpr[dec_uop.rd] <= fast_rval;
                                        else if (dec_uop.rd == 4'd13) begin
                                            if (use_psp) psp <= {fast_rval[31:2], 2'b00}; else msp <= {fast_rval[31:2], 2'b00};
                                        end else if (dec_uop.rd == 4'd14) lr <= fast_rval;
                                        else if (dec_uop.mem_size == 2'b10) begin
                                            pc       <= {fast_rval[31:1], 1'b0};
                                            id_valid <= 1'b0;
                                            epsr_it  <= 8'h00;
                                        end
                                    end

                                    UOP_STORE: begin
                                        if (dec_uop.mem_wb) begin
                                            if (dec_uop.rn < 4'd13) gpr[dec_uop.rn] <= ls_wb_addr;
                                            else if (dec_uop.rn == 4'd13) begin
                                                if (use_psp) psp <= ls_wb_addr; else msp <= ls_wb_addr;
                                            end else if (dec_uop.rn == 4'd14) lr <= ls_wb_addr;
                                        end
                                        if (dec_uop.mem_excl) begin
                                            if (excl_armed && excl_addr == ls_eff_addr[31:2] && excl_strex_ok) begin
                                                gpr[dec_uop.rd] <= 32'd0;
                                                excl_armed      <= 1'b0;
                                                dmem_req        <= 1'b1;
                                                dmem_we         <= 1'b1;
                                                dmem_be         <= 4'b1111;
                                                dmem_addr       <= {ls_eff_addr[31:2], 2'b00};
                                                dmem_wdata      <= alu_ra;
                                            end else begin
                                                gpr[dec_uop.rd] <= 32'd1;
                                            end
                                        end else if (ls_eff_addr[31:12] == 20'hE000E) begin
                                            logic [3:0]  pbe;
                                            logic [31:0] pwd, waddr;
                                            waddr = {ls_eff_addr[31:2], 2'b00};
                                            case (dec_uop.mem_size)
                                                2'b00:   begin pbe = 4'b0001 << ls_eff_addr[1:0]; pwd = {4{alu_ra[7:0]}}; end
                                                2'b01:   begin pbe = ls_eff_addr[1] ? 4'b1100 : 4'b0011; pwd = {2{alu_ra[15:0]}}; end
                                                default: begin pbe = 4'b1111; pwd = alu_ra; end
                                            endcase
                                            if (waddr >= 32'hE000_E400 && waddr <= 32'hE000_E41C) begin
                                                int bi;
                                                bi = int'(waddr[4:2]) * 4;
                                                for (int b = 0; b < 4; b++)
                                                    if (pbe[b]) nvic_ipr[bi+b] <= pwd[8*b +: 8] & PRIO_MASK;
                                            end else begin
                                                case (waddr)
                                                    32'hE000_E010: syst_csr   <= pwd[2:0];
                                                    32'hE000_E014: syst_rvr   <= pwd[23:0];
                                                    32'hE000_E018: begin syst_cvr <= 24'd0; syst_countflag <= 1'b0; end
                                                    32'hE000_E100: nvic_iser  <= nvic_iser  | pwd;
                                                    32'hE000_E180: nvic_iser  <= nvic_iser  & ~pwd;
                                                    32'hE000_E200: nvic_ipend <= nvic_ipend | pwd;
                                                    32'hE000_E280: nvic_ipend <= nvic_ipend & ~pwd;
                                                    32'hE000_ED04: if (pbe[3]) begin
                                                        if (pwd[28]) pendsv_pending  <= 1'b1;
                                                        if (pwd[27]) pendsv_pending  <= 1'b0;
                                                        if (pwd[26]) systick_pending <= 1'b1;
                                                        if (pwd[25]) systick_pending <= 1'b0;
                                                    end
                                                    32'hE000_ED1C: if (pbe[3]) shpr_svc <= pwd[31:24] & PRIO_MASK;
                                                    32'hE000_ED20: begin
                                                        if (pbe[2]) shpr_pendsv  <= pwd[23:16] & PRIO_MASK;
                                                        if (pbe[3]) shpr_systick <= pwd[31:24] & PRIO_MASK;
                                                    end
                                                    default: ;
                                                endcase
                                            end
                                        end else begin
                                            dmem_req  <= 1'b1;
                                            dmem_we   <= 1'b1;
                                            dmem_addr <= {ls_eff_addr[31:2], 2'b00};
                                            case (dec_uop.mem_size)
                                                2'b00:   begin dmem_be <= (4'b0001 << ls_eff_addr[1:0]); dmem_wdata <= {4{alu_ra[7:0]}}; end
                                                2'b01:   begin dmem_be <= ls_eff_addr[1] ? 4'b1100 : 4'b0011; dmem_wdata <= {2{alu_ra[15:0]}}; end
                                                default: begin dmem_be <= 4'b1111; dmem_wdata <= alu_ra; end
                                            endcase
                                        end
                                    end

                                    UOP_MULTI_MEM: begin
                                        logic [4:0] nregs;
                                        nregs         = popcount16(dec_uop.reglist);
                                        multi_mask    <= dec_uop.reglist;
                                        multi_is_load <= dec_uop.sub_op[0];
                                        multi_rn      <= dec_uop.rn;
                                        multi_do_wb   <= dec_uop.mem_wb;
                                        if (dec_uop.mem_add) begin
                                            multi_addr   <= alu_rn + (dec_uop.mem_pre ? 32'd4 : 32'd0);
                                            multi_wb_val <= alu_rn + ({25'd0, nregs, 2'b00});
                                        end else begin
                                            multi_addr   <= alu_rn - ({25'd0, nregs, 2'b00}) + (dec_uop.mem_pre ? 32'd0 : 32'd4);
                                            multi_wb_val <= alu_rn - ({25'd0, nregs, 2'b00});
                                        end
                                        pc       <= id_pc + (dec_uop.is_32bit ? 32'd4 : 32'd2);
                                        id_valid <= 1'b0;
                                        state    <= ST_MULTI_STEP;
                                    end

                                    UOP_SYS_PSR: begin
                                        if (dec_uop.sub_op == 4'd5) begin
                                            if (dec_uop.imm32[1]) primask <= dec_uop.imm32[4];
                                        end else if (dec_uop.sub_op == 4'd0) begin
                                            logic [31:0] s_val;
                                            case (dec_uop.sysm)
                                                8'd0, 8'd2: s_val = {apsr_nzcv, apsr_q, 27'd0};
                                                8'd1, 8'd3: s_val = {apsr_nzcv, apsr_q, 18'd0, ipsr};
                                                8'd5:       s_val = {23'd0, ipsr};
                                                8'd8:       s_val = msp;
                                                8'd9:       s_val = psp;
                                                8'd16:      s_val = {31'd0, primask};
                                                8'd20:      s_val = {30'd0, control_reg};
                                                default:    s_val = 32'd0;
                                            endcase
                                            if (dec_uop.rd < 4'd13) gpr[dec_uop.rd] <= s_val;
                                        end else if (dec_uop.sub_op == 4'd1) begin
                                            case (dec_uop.sysm)
                                                8'd0, 8'd3: {apsr_nzcv, apsr_q} <= alu_rn[31:27];
                                                8'd8:       msp         <= {alu_rn[31:2], 2'b00};
                                                8'd9:       psp         <= {alu_rn[31:2], 2'b00};
                                                8'd16:      primask     <= alu_rn[0];
                                                8'd20:      control_reg <= alu_rn[1:0];
                                                default: ;
                                            endcase
                                        end
                                    end

                                    UOP_BARRIER: begin
                                        if (dec_uop.sub_op == 4'd4) event_reg <= 1'b0; // WFE consumes event
                                        if (dec_uop.sub_op == 4'd5) event_reg <= 1'b1; // SEV
                                    end

                                    default: ;
                                endcase
                            end
                        end
                    end

                    ST_MULTI_STEP: begin
                        if (multi_mask == 16'd0) begin
                            if (multi_do_wb) begin
                                if (multi_rn < 4'd13) gpr[multi_rn] <= multi_wb_val;
                                else if (multi_rn == 4'd13) begin
                                    if (use_psp) psp <= multi_wb_val; else msp <= multi_wb_val;
                                end else if (multi_rn == 4'd14) lr <= multi_wb_val;
                            end
                            state <= ST_PIPE_RUN;
                        end else begin
                            logic [3:0] r;
                            r = lowest_bit16(multi_mask);
                            multi_mask <= multi_mask & ~(16'd1 << r);
                            multi_addr <= multi_addr + 32'd4;
                            if (multi_is_load) begin
                                if (multi_do_wb && (multi_mask == (16'd1 << r))) begin
                                    if (multi_rn < 4'd13 && multi_rn != r) gpr[multi_rn] <= multi_wb_val;
                                    else if (multi_rn == 4'd13) begin
                                        if (use_psp) psp <= multi_wb_val; else msp <= multi_wb_val;
                                    end
                                    multi_do_wb <= 1'b0;
                                end
                                multi_cur_reg <= r;
                                dmem_req      <= 1'b1;
                                dmem_we       <= 1'b0;
                                dmem_addr     <= {multi_addr[31:2], 2'b00};
                                state         <= ST_MULTI_LWAIT;
                            end else begin
                                dmem_req   <= 1'b1;
                                dmem_we    <= 1'b1;
                                dmem_be    <= 4'b1111;
                                dmem_addr  <= {multi_addr[31:2], 2'b00};
                                dmem_wdata <= read_reg(r, id_pc);
                            end
                        end
                    end

                    ST_MULTI_LWAIT: begin
                        if (multi_cur_reg < 4'd13) begin
                            gpr[multi_cur_reg] <= dmem_rdata;
                            state              <= ST_MULTI_STEP;
                        end else if (multi_cur_reg == 4'd13) begin
                            if (use_psp) psp <= {dmem_rdata[31:2], 2'b00}; else msp <= {dmem_rdata[31:2], 2'b00};
                            state <= ST_MULTI_STEP;
                        end else if (multi_cur_reg == 4'd14) begin
                            lr    <= dmem_rdata;
                            state <= ST_MULTI_STEP;
                        end else begin
                            if (handler_mode && dmem_rdata[31:4] == 28'hFFFFFFF) begin
                                exc_active[ipsr[5:0]] <= 1'b0;
                                exc_use_psp    <= (dmem_rdata[3:0] == 4'hD);
                                exc_sp_base    <= (dmem_rdata[3:0] == 4'hD) ? psp : msp;
                                handler_mode   <= (dmem_rdata[3:0] == 4'h1);
                                control_reg[1] <= (dmem_rdata[3:0] == 4'hD);
                                exc_idx        <= 4'd0;
                                dmem_req       <= 1'b1;
                                dmem_we        <= 1'b0;
                                dmem_addr      <= (dmem_rdata[3:0] == 4'hD) ? psp : msp;
                                state          <= ST_EXC_POP;
                            end else begin
                                pc      <= {dmem_rdata[31:1], 1'b0};
                                epsr_it <= 8'h00;
                                state   <= ST_PIPE_RUN;
                            end
                        end
                    end

                    ST_EXC_PUSH: begin
                        dmem_req  <= 1'b1;
                        dmem_we   <= 1'b1;
                        dmem_be   <= 4'b1111;
                        dmem_addr <= exc_sp_base + {26'd0, exc_idx, 2'b00};
                        case (exc_idx)
                            4'd0: dmem_wdata <= gpr[0];
                            4'd1: dmem_wdata <= gpr[1];
                            4'd2: dmem_wdata <= gpr[2];
                            4'd3: dmem_wdata <= gpr[3];
                            4'd4: dmem_wdata <= gpr[12];
                            4'd5: dmem_wdata <= lr;
                            4'd6: dmem_wdata <= exc_ret_pc;
                            4'd7: dmem_wdata <= exc_saved_xpsr;
                            default: dmem_wdata <= 32'd0;
                        endcase
                        if (exc_idx == 4'd7) begin
                            if (exc_use_psp) psp <= exc_sp_base; else msp <= exc_sp_base;
                            lr                    <= exc_use_psp ? 32'hFFFF_FFFD : (handler_mode ? 32'hFFFF_FFF1 : 32'hFFFF_FFF9);
                            exc_active[exc_num_latched[5:0]] <= 1'b1;
                            control_reg[1]        <= 1'b0;
                            handler_mode          <= 1'b1;
                            ipsr                  <= exc_num_latched;
                            epsr_it               <= 8'h00;
                            state                 <= ST_EXC_VEC;
                            exc_idx               <= 4'd0;
                        end else begin
                            exc_idx <= exc_idx + 4'd1;
                        end
                    end

                    ST_EXC_VEC: begin
                        if (exc_idx == 4'd0) begin
                            pc      <= INIT_VTOR + {21'd0, exc_num_latched, 2'b00};
                            exc_idx <= 4'd1;
                        end else begin
                            pc       <= {imem_rdata_lo[31:1], 1'b0};
                            id_valid <= 1'b0;
                            state    <= ST_PIPE_RUN;
                        end
                    end

                    ST_EXC_POP: begin
                        case (exc_idx)
                            4'd0: gpr[0]  <= dmem_rdata;
                            4'd1: gpr[1]  <= dmem_rdata;
                            4'd2: gpr[2]  <= dmem_rdata;
                            4'd3: gpr[3]  <= dmem_rdata;
                            4'd4: gpr[12] <= dmem_rdata;
                            4'd5: lr      <= dmem_rdata;
                            4'd6: pc      <= {dmem_rdata[31:1], 1'b0};
                            4'd7: begin
                                apsr_nzcv <= dmem_rdata[31:28];
                                apsr_q    <= dmem_rdata[27];
                                epsr_it   <= {dmem_rdata[15:10], dmem_rdata[26:25]};
                                ipsr      <= handler_mode ? dmem_rdata[8:0] : 9'd0;
                            end
                            default: ;
                        endcase
                        if (exc_idx == 4'd7) begin
                            if (exc_use_psp) psp <= exc_sp_base + 32'd32 + (dmem_rdata[9] ? 32'd4 : 32'd0);
                            else             msp <= exc_sp_base + 32'd32 + (dmem_rdata[9] ? 32'd4 : 32'd0);
                            id_valid <= 1'b0;
                            state    <= ST_PIPE_RUN;
                        end else begin
                            dmem_req  <= 1'b1;
                            dmem_we   <= 1'b0;
                            dmem_addr <= exc_sp_base + {26'd0, (exc_idx + 4'd1), 2'b00};
                            exc_idx   <= exc_idx + 4'd1;
                        end
                    end

                    default: state <= ST_PIPE_RUN;
                endcase
            end
        end
    end

    assign dbg_pc   = pc;
    assign dbg_xpsr = {apsr_nzcv, apsr_q, epsr_it[1:0], 1'b1, 8'd0, epsr_it[7:2], 1'b0, ipsr};
    assign dbg_msp  = msp;
    assign dbg_psp  = psp;

endmodule
