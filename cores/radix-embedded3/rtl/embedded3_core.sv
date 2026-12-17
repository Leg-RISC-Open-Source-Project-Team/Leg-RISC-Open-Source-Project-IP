`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// embedded3_core.sv
// Clean-Room Legv7Embedded Processor Core ("Leg Radix-Embedded3")
//
// Architectural Features (2026-12-16 Patent-Clear Baseline):
// - Pure T16/T32 mixed 16/32-bit ISA with IT[7:0] predication (US7178011B2 exp 2024)
// - Hardware integer divide (SDIV/UDIV), Bitfields, TBB/TBH, LDREX/STREX
// - 3-Stage Harvard Pipeline (IF -> ID -> EX/MEM) + Micro-Op Cracker for
//   LDM/STM/PUSH/POP and clean-room 8-word AAPCS Exception Entry/Return
// - Banked MSP / PSP stack pointers, Handler vs Thread mode, PRIMASK/CONTROL
// - Integrated LegVIC (SysTick @ 0xE000E010, NVIC ISER @ 0xE000E100,
//   SCB VTOR @ 0xE000ED08, EXC_RETURN 0xFFFFFFF1 / F9 / FD)
// - Clean-room micro-sequenced AAPCS stacking (zero overlap tail-chaining or bit-band logic).
////////////////////////////////////////////////////////////////////////////////

module embedded3_core
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter logic [31:0] INIT_VTOR = 32'h0000_0000,
    parameter bit ALLOW_HW_DIV = 1'b1
)(
    input  logic        clk,
    input  logic        rst_n,

    // Harvard Instruction Bus (64-bit / 2-word aligned or 32-bit unaligned halfword fetch)
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata_lo, // word at {imem_addr[31:2], 2'b00}
    input  logic [31:0] imem_rdata_hi, // word at {imem_addr[31:2], 2'b00} + 4

    // Data Bus (Combinational read address for zero-wait single-cycle Harvard SRAM LDR!)
    output logic [31:0] dmem_raddr,
    output logic        dmem_req,
    output logic        dmem_we,
    output logic [3:0]  dmem_be,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    input  logic [31:0] dmem_rdata,
    output logic        dmem_ren,
    input  logic        dmem_ready     = 1'b1,
    output logic [1:0]  excl_op,
    output logic [31:2] excl_paddr,
    input  logic        excl_strex_ok  = 1'b1,

    // External IRQ lines
    input  logic [7:0]  ext_irq,

    // Hardware Telemetry & Debug Readback
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_xpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_msp,
    output logic [31:0] dbg_psp,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_irqs
);

    // Architectural Registers
    logic [31:0] gpr [0:12];
    logic [31:0] msp, psp, lr, pc;
    logic [3:0]  apsr_nzcv;
    logic        apsr_q;
    logic [7:0]  epsr_it;
    logic [8:0]  ipsr;
    logic        handler_mode; // 1 = Handler, 0 = Thread
    logic        primask;
    logic [1:0]  control_reg;  // [1]=SPSEL (0=MSP, 1=PSP in Thread), [0]=nPRIV

    // Local Exclusive Monitor
    logic        excl_armed;
    logic [31:2] excl_addr;

    // Integrated Clean-Room LegVIC + SysTick Registers (0xE000_E000 space)
    logic [31:0] scb_vtor;
    logic [23:0] syst_rvr, syst_cvr;
    logic [2:0]  syst_csr; // [2]=CLKSOURCE, [1]=TICKINT, [0]=ENABLE
    logic        syst_countflag;
    logic        systick_pending;
    logic [7:0]  nvic_iser;
    logic [7:0]  nvic_ipend;
    logic [7:0]  ext_irq_prev;

    // Priority-based exception model (FreeRTOS-ready): 4 implemented priority bits
    localparam logic [7:0] PRIO_MASK = 8'hF0;
    logic [7:0]  nvic_ipr [0:7];   // NVIC_IPR0..1 byte priorities for IRQ0..7
    logic [7:0]  shpr_svc;         // SHPR2[31:24] SVCall (#11)
    logic [7:0]  shpr_pendsv;      // SHPR3[23:16] PendSV (#14)
    logic [7:0]  shpr_systick;     // SHPR3[31:24] SysTick (#15)
    logic [7:0]  basepri;
    logic        faultmask;
    logic        pendsv_pending;
    logic [31:0] exc_active;       // per-exception active bits (#0..#31)
    logic [2:0]  aircr_prigroup;

    // LDRD / STRD dual-word micro-sequencer
    logic [31:0] dual_addr, dual_wd0, dual_wd1;
    logic [3:0]  dual_rt, dual_rt2;
    logic        dual_is_load, dual_step;

    // Active Stack Pointer helper
    logic use_psp;
    assign use_psp = (~handler_mode) & control_reg[1];

    function automatic logic [31:0] read_reg(input logic [3:0] idx, input logic [31:0] cur_pc);
        if (idx < 4'd13)      return gpr[idx];
        else if (idx == 4'd13) return use_psp ? psp : msp;
        else if (idx == 4'd14) return lr;
        else                   return cur_pc + 32'd4; // T32 PC reads as instr_addr + 4
    endfunction

    // Extract hw0, hw1 at arbitrary halfword-aligned PC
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

    // Pipeline State & Micro-Sequencer FSM (3-stage pipeline + burst cracker)
    typedef enum logic [3:0] {
        ST_RESET_VEC0 = 4'd0, // Fetch Initial MSP from VTOR+0
        ST_RESET_VEC1 = 4'd1, // Fetch Reset Vector from VTOR+4
        ST_PIPE_RUN   = 4'd2, // Normal pipelined IF/ID/EX execution
        ST_MEM_WAIT   = 4'd3, // Load data capture & writeback
        ST_MULTI_STEP = 4'd4, // Cracked LDM/STM/PUSH/POP micro-op sequence
        ST_TBB_WAIT   = 4'd5, // Table branch offset read
        ST_EXC_PUSH    = 4'd6, // Clean-room 8-word AAPCS exception stacking
        ST_EXC_VEC     = 4'd7, // Vector table target fetch
        ST_EXC_POP     = 4'd8, // Clean-room 8-word AAPCS exception unstacking
        ST_MULTI_LWAIT = 4'd9, // Multi-register LDM/POP word capture
        ST_DUAL_STEP   = 4'd10, // LDRD/STRD word issue
        ST_DUAL_LWAIT  = 4'd11  // LDRD word capture
    } core_state_e;

    core_state_e state;

    // IF -> EX Pipeline Latch (3-stage: Fetch -> Decode/Issue -> Execute/Commit)
    logic        id_valid;
    logic [31:0] id_pc;
    logic [15:0] id_hw0, id_hw1;

    leg_uop_t    dec_uop;
    legv7_t32_decoder #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .ALLOW_HW_DIV(ALLOW_HW_DIV),
        .ALLOW_VFP   (1'b0),
        .ALLOW_CP    (1'b0)
    ) u_t32_dec (
        .hw0      (id_hw0),
        .hw1      (id_hw1),
        .pc       (id_pc),
        .it_state (epsr_it),
        .cin      (apsr_nzcv[1]),
        .uop      (dec_uop)
    );

    // ALU & Barrel Shifter instance
    logic [31:0] alu_rn, alu_rm, alu_ra;
    logic [31:0] alu_res, alu_res_hi;
    logic [3:0]  alu_nzcv;
    logic        alu_q;

    always_comb begin
        alu_rn = read_reg(dec_uop.rn, id_pc);
        if (dec_uop.rn == 4'd15 && (dec_uop.uclass == UOP_LOAD || (dec_uop.uclass == UOP_ALU && (dec_uop.alu_op == ALU_ADD || dec_uop.alu_op == ALU_SUB))))
            alu_rn = (id_pc + 32'd4) & 32'hFFFF_FFFC; // Align(PC, 4) for ADR / LDR literal
        alu_rm = read_reg(dec_uop.rm, id_pc);
        alu_ra = read_reg(dec_uop.ra, id_pc);
    end

    legv7_alu_shifter #(.ENABLE_MUL(1'b1), .ENABLE_DIV(ALLOW_HW_DIV), .ENABLE_QALU(1'b0)) u_alu (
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

    // Multi-word & Exception Micro-Sequencer Trackers
    logic [15:0] multi_mask;
    logic [31:0] multi_addr, multi_wb_val;
    logic [3:0]  multi_rn, multi_cur_reg;
    logic        multi_is_load, multi_do_wb;
    logic [3:0]  mem_pending_rd;
    logic [1:0]  mem_pending_size;
    logic        mem_pending_signed;
    logic [1:0]  mem_pending_byte_off;
    logic        tbb_is_half;
    logic [31:0] tbb_base_pc;

    // Exception Stacking Trackers
    logic [3:0]  exc_idx;
    logic [8:0]  exc_num_latched;
    logic [31:0] exc_sp_base;
    logic        exc_use_psp;
    logic [31:0] exc_ret_pc;
    logic [31:0] exc_saved_xpsr;

    // Priority Arbitrator: configurable priority p -> (p & 0xF0) + 1, HardFault = 0, Thread = 0x1FF
    function automatic logic [8:0] pri9(input logic [7:0] p);
        return {1'b0, (p & PRIO_MASK)} + 9'd1;
    endfunction

    logic        irq_take;
    logic [8:0]  irq_vec_num;
    logic [8:0]  best_pri, act_pri, exec_pri;
    always_comb begin
        // Current execution priority from active exceptions + BASEPRI / PRIMASK / FAULTMASK
        act_pri = 9'h1FF;
        if (exc_active[3])  act_pri = 9'd0;
        if (exc_active[11] && pri9(shpr_svc)     < act_pri) act_pri = pri9(shpr_svc);
        if (exc_active[14] && pri9(shpr_pendsv)  < act_pri) act_pri = pri9(shpr_pendsv);
        if (exc_active[15] && pri9(shpr_systick) < act_pri) act_pri = pri9(shpr_systick);
        for (int i = 0; i < 8; i++)
            if (exc_active[16+i] && pri9(nvic_ipr[i]) < act_pri) act_pri = pri9(nvic_ipr[i]);
        exec_pri = act_pri;
        if ((basepri & PRIO_MASK) != 8'd0 && pri9(basepri) < exec_pri) exec_pri = pri9(basepri);
        if (primask && exec_pri > 9'd1) exec_pri = 9'd1;
        if (faultmask) exec_pri = 9'd0;

        // Highest-priority pending exception (ties -> lowest exception number)
        best_pri    = 9'h1FF;
        irq_vec_num = 9'd0;
        if (pendsv_pending  && pri9(shpr_pendsv)  < best_pri) begin best_pri = pri9(shpr_pendsv);  irq_vec_num = 9'd14; end
        if (systick_pending && pri9(shpr_systick) < best_pri) begin best_pri = pri9(shpr_systick); irq_vec_num = 9'd15; end
        for (int i = 0; i < 8; i++)
            if (nvic_ipend[i] && nvic_iser[i] && pri9(nvic_ipr[i]) < best_pri) begin
                best_pri    = pri9(nvic_ipr[i]);
                irq_vec_num = 9'd16 + i[8:0];
            end
        irq_take = (best_pri < exec_pri);
    end

    // Exception entry frame (CCR.STKALIGN = 1: 8-byte aligned frame, xPSR[9] records the adjust)
    logic [31:0] cur_sp, entry_frame;
    logic        entry_align;
    assign cur_sp      = use_psp ? psp : msp;
    assign entry_align = cur_sp[2];
    assign entry_frame = (cur_sp - 32'd32) & 32'hFFFF_FFF8;

    // Find lowest set bit in multi_mask
    function automatic logic [3:0] lowest_bit16(input logic [15:0] m);
        for (int i = 0; i < 16; i++) begin
            if (m[i]) return i[3:0];
        end
        return 4'd0;
    endfunction

    function automatic logic [4:0] popcount16(input logic [15:0] m);
        logic [4:0] cnt;
        cnt = 5'd0;
        for (int i = 0; i < 16; i++) cnt = cnt + {4'd0, m[i]};
        return cnt;
    endfunction

    // Effective memory address calculation for single load/store
    logic [31:0] ls_offset, ls_eff_addr, ls_wb_addr;
    always_comb begin
        ls_offset   = dec_uop.use_imm ? dec_uop.imm32 : (alu_rm << dec_uop.sh_amt);
        ls_wb_addr  = dec_uop.mem_add ? (alu_rn + ls_offset) : (alu_rn - ls_offset);
        ls_eff_addr = dec_uop.mem_pre ? ls_wb_addr : alu_rn;
    end

    // PPB (0xE000_E000) Internal Peripheral Read Mux
    function automatic logic [31:0] ppb_read(input logic [31:0] addr);
        case (addr)
            32'hE000_E010: return {15'd0, syst_countflag, 13'd0, syst_csr};
            32'hE000_E014: return {8'd0, syst_rvr};
            32'hE000_E018: return {8'd0, syst_cvr};
            32'hE000_E100, 32'hE000_E180: return {24'd0, nvic_iser};
            32'hE000_E200, 32'hE000_E280: return {24'd0, nvic_ipend};
            32'hE000_E300: return {24'd0, exc_active[23:16]};
            32'hE000_E400: return {nvic_ipr[3], nvic_ipr[2], nvic_ipr[1], nvic_ipr[0]};
            32'hE000_E404: return {nvic_ipr[7], nvic_ipr[6], nvic_ipr[5], nvic_ipr[4]};
            32'hE000_ED00: return 32'h4C07_C230; // Clean-room Legv7 Embedded3 CPUID
            32'hE000_ED04: return {3'd0, pendsv_pending, 1'b0, systick_pending, 3'd0,
                                   |(nvic_ipend & nvic_iser),
                                   1'b0, ((best_pri == 9'h1FF) ? 9'd0 : irq_vec_num),
                                   ((exc_active != 32'd0) && ((exc_active & (exc_active - 32'd1)) == 32'd0)),
                                   2'd0, ipsr};
            32'hE000_ED08: return scb_vtor;
            32'hE000_ED0C: return {16'hFA05, 5'd0, aircr_prigroup, 8'd0};
            32'hE000_ED14: return 32'h0000_0200; // CCR.STKALIGN = 1
            32'hE000_ED1C: return {shpr_svc, 24'd0};
            32'hE000_ED20: return {shpr_systick, shpr_pendsv, 16'd0};
            32'hE000_ED24: return {20'd0, exc_active[15], exc_active[14], 2'd0, exc_active[11], 7'd0};
            default:       return 32'd0;
        endcase
    endfunction

    logic is_ppb_access;
    logic [31:0] mem_rdata_mux;
    logic        latched_is_ppb;
    logic [31:0] latched_ppb_val;

    assign mem_rdata_mux = latched_is_ppb ? latched_ppb_val : dmem_rdata;

    // Combinational Harvard SRAM Read Address Mux (enables 0-wait single-cycle LDR in ST_PIPE_RUN!)
    assign dmem_raddr = (state == ST_PIPE_RUN) ? {ls_eff_addr[31:2], 2'b00} : dmem_addr;

    // Multi-Core LegFabric-MC Combinational Strobes
    logic pipe_exec_fire;
    assign pipe_exec_fire = (state == ST_PIPE_RUN) && !(dmem_req && !dmem_ready) &&
                            !(irq_take && id_valid && !it_is_active(epsr_it)) &&
                            id_valid && !dec_uop.illegal && !dec_uop.quarantined &&
                            eval_cond(dec_uop.cond, apsr_nzcv);

    assign dmem_ren   = pipe_exec_fire && (dec_uop.uclass == UOP_LOAD) && (ls_eff_addr[31:12] != 20'hE000E);
    assign excl_paddr = ls_eff_addr[31:2];
    always_comb begin
        excl_op = 2'b00;
        if ((state == ST_PIPE_RUN) && !(dmem_req && !dmem_ready) && irq_take && id_valid && !it_is_active(epsr_it))
            excl_op = 2'b11;
        else if (pipe_exec_fire) begin
            if (dec_uop.uclass == UOP_LOAD && dec_uop.mem_excl)
                excl_op = 2'b01; // LDREX
            else if (dec_uop.uclass == UOP_STORE && dec_uop.mem_excl)
                excl_op = 2'b10; // STREX
            else if (dec_uop.uclass == UOP_SVC_SMC ||
                    (dec_uop.uclass == UOP_BARRIER && (dec_uop.sub_op == 4'd1 || dec_uop.sub_op == 4'd2)))
                excl_op = 2'b11; // CLREX / SVC
        end
    end

    // Main Sequential Pipeline & Micro-Sequencer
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
            excl_armed      <= 1'b0;
            excl_addr       <= 30'd0;
            scb_vtor        <= INIT_VTOR;
            syst_rvr        <= 24'd0;
            syst_cvr        <= 24'd0;
            syst_csr        <= 3'b100;
            syst_countflag  <= 1'b0;
            systick_pending <= 1'b0;
            nvic_iser       <= 8'h00;
            nvic_ipend      <= 8'h00;
            ext_irq_prev    <= 8'h00;
            for (int i = 0; i < 8; i++) nvic_ipr[i] <= 8'h00;
            shpr_svc        <= 8'h00;
            shpr_pendsv     <= 8'h00;
            shpr_systick    <= 8'h00;
            basepri         <= 8'h00;
            faultmask       <= 1'b0;
            pendsv_pending  <= 1'b0;
            exc_active      <= 32'd0;
            aircr_prigroup  <= 3'd0;
            dual_addr       <= 32'd0;
            dual_wd0        <= 32'd0;
            dual_wd1        <= 32'd0;
            dual_rt         <= 4'd0;
            dual_rt2        <= 4'd0;
            dual_is_load    <= 1'b0;
            dual_step       <= 1'b0;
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
            perf_cycles <= perf_cycles + 32'd1;

            // Latch external IRQ pulses and active-outside-service level IRQs
            ext_irq_prev <= ext_irq;
            for (int i = 0; i < 8; i++) begin
                logic in_svc;
                in_svc = exc_active[16+i] ||
                         ((state == ST_EXC_PUSH || state == ST_EXC_VEC) && (exc_num_latched == (9'd16 + 9'(i))));
                if ((ext_irq[i] && !ext_irq_prev[i]) || (ext_irq[i] && !in_svc))
                    nvic_ipend[i] <= 1'b1;
            end

            // SysTick 24-bit Down-Counter
            if (syst_csr[0]) begin
                if (syst_cvr == 24'd0) begin
                    syst_cvr <= syst_rvr;
                end else if (syst_cvr == 24'd1) begin
                    syst_cvr       <= 24'd0;
                    syst_countflag <= 1'b1;
                    if (syst_csr[1])
                        systick_pending <= 1'b1;
                end else begin
                    syst_cvr <= syst_cvr - 24'd1;
                end
            end

            if (!(dmem_req && !dmem_ready)) begin
            dmem_req    <= 1'b0;
            dmem_we     <= 1'b0;

            case (state)
                // Boot vector sequence: load initial MSP from [VTOR+0], PC from [VTOR+4]
                ST_RESET_VEC0: begin
                    msp      <= imem_rdata_lo;
                    pc       <= {imem_rdata_hi[31:1], 1'b0};
                    id_valid <= 1'b0;
                    state    <= ST_RESET_VEC1;
                end

                ST_RESET_VEC1: begin
                    // Prime IF -> ID pipeline latch
                    id_valid <= 1'b1;
                    id_pc    <= pc;
                    id_hw0   <= fetch_hw0;
                    id_hw1   <= fetch_hw1;
                    pc       <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                    state    <= ST_PIPE_RUN;
                end

                ST_PIPE_RUN: begin
                    // Check asynchronous interrupt preemption between instructions (outside IT block)
                    if (irq_take && id_valid && !it_is_active(epsr_it)) begin
                        exc_num_latched <= irq_vec_num;
                        exc_use_psp     <= use_psp;
                        exc_sp_base     <= entry_frame;
                        exc_ret_pc      <= id_pc;
                        exc_saved_xpsr  <= {apsr_nzcv, apsr_q, epsr_it[1:0], 1'b1, 8'd0, epsr_it[7:2], entry_align, ipsr};
                        exc_idx         <= 4'd0;
                        if (irq_vec_num == 9'd14)
                            pendsv_pending  <= 1'b0;
                        else if (irq_vec_num == 9'd15)
                            systick_pending <= 1'b0;
                        else if (irq_vec_num >= 9'd16)
                            nvic_ipend[irq_vec_num - 9'd16] <= 1'b0;
                        id_valid        <= 1'b0;
                        perf_irqs       <= perf_irqs + 32'd1;
                        state           <= ST_EXC_PUSH;
                    end
                    else if (!id_valid) begin
                        id_valid <= 1'b1;
                        id_pc    <= pc;
                        id_hw0   <= fetch_hw0;
                        id_hw1   <= fetch_hw1;
                        pc       <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                    end
                    else begin
                        // Default: advance IF -> ID stage for sequential instruction
                        id_valid     <= 1'b1;
                        id_pc        <= pc;
                        id_hw0       <= fetch_hw0;
                        id_hw1       <= fetch_hw1;
                        pc           <= pc + ((fetch_hw0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) ? 32'd4 : 32'd2);
                        perf_instret <= perf_instret + 32'd1;

                        // Advance IT state if currently inside an IT block
                        if (it_is_active(epsr_it) && dec_uop.uclass != UOP_IT)
                            epsr_it <= it_advance(epsr_it);

                        // Trap illegal / active-patent quarantined instructions to HardFault (#3)
                        if (dec_uop.illegal || dec_uop.quarantined) begin
                            exc_num_latched <= 9'd3;
                            exc_use_psp     <= use_psp;
                            exc_sp_base     <= entry_frame;
                            exc_ret_pc      <= id_pc;
                            exc_saved_xpsr  <= {apsr_nzcv, apsr_q, 2'b00, 1'b1, 14'd0, entry_align, ipsr};
                            exc_idx         <= 4'd0;
                            id_valid        <= 1'b0;
                            state           <= ST_EXC_PUSH;
                        end
                        // Conditionally execute predicated instruction
                        else if (eval_cond(dec_uop.cond, apsr_nzcv)) begin
                            case (dec_uop.uclass)
                                UOP_IT: begin
                                    epsr_it <= dec_uop.sysm;
                                end

                                UOP_ALU, UOP_MOVT, UOP_MUL, UOP_MULL, UOP_DIV, UOP_BITFIELD, UOP_MISC: begin
                                    if (dec_uop.set_flags) begin
                                        apsr_nzcv <= alu_nzcv;
                                    end
                                    apsr_q <= alu_q;
                                    if (dec_uop.uclass == UOP_MULL) begin
                                        logic [63:0] m64;
                                        m64 = {alu_res_hi, alu_res} + (dec_uop.sub_op[0] ? {alu_ra, read_reg(dec_uop.rd, id_pc)} : 64'd0);
                                        if (dec_uop.rd < 4'd13) gpr[dec_uop.rd] <= m64[31:0];
                                        if (dec_uop.ra < 4'd13) gpr[dec_uop.ra] <= m64[63:32];
                                    end else if (dec_uop.rd_write) begin
                                        if (dec_uop.rd < 4'd13) begin
                                            gpr[dec_uop.rd] <= alu_res;
                                        end else if (dec_uop.rd == 4'd13) begin
                                            if (use_psp) psp <= {alu_res[31:2], 2'b00};
                                            else         msp <= {alu_res[31:2], 2'b00};
                                        end else if (dec_uop.rd == 4'd14) begin
                                            lr <= alu_res;
                                        end else begin
                                            // Write to PC flushes pipeline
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
                                    // Check EXC_RETURN magic values (0xFFFFFFF1 / F9 / FD)
                                    if (handler_mode && alu_rm[31:4] == 28'hFFFFFFF) begin
                                        exc_active[ipsr[4:0]] <= 1'b0;
                                        exc_use_psp <= (alu_rm[3:0] == 4'hD);
                                        exc_sp_base <= (alu_rm[3:0] == 4'hD) ? psp : msp;
                                        handler_mode <= (alu_rm[3:0] == 4'h1);
                                        control_reg[1] <= (alu_rm[3:0] == 4'hD);
                                        exc_idx     <= 4'd0;
                                        id_valid    <= 1'b0;
                                        dmem_req    <= 1'b1;
                                        dmem_we     <= 1'b0;
                                        dmem_addr   <= (alu_rm[3:0] == 4'hD) ? psp : msp;
                                        state       <= ST_EXC_POP;
                                    end else begin
                                        pc       <= {alu_rm[31:1], 1'b0};
                                        id_valid <= 1'b0;
                                        epsr_it  <= 8'h00;
                                    end
                                end

                                UOP_SVC_SMC: begin
                                    exc_num_latched <= 9'd11; // SVCall #11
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
                                        if (dec_uop.rn < 4'd13)      gpr[dec_uop.rn] <= ls_wb_addr;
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
                                        if (ls_eff_addr == 32'hE000_E010)
                                            syst_countflag <= 1'b0;
                                    end else begin
                                        fast_raw = dmem_rdata; // Valid immediately via combinational dmem_raddr!
                                        // Store-to-load forwarding: the previous instruction's STR is still in
                                        // the registered write port this cycle (memory updates at cycle end).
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

                                    // Zero-wait-state single-cycle Harvard load commit (1.00 IPC)!
                                    if (dec_uop.rd < 4'd13) begin
                                        gpr[dec_uop.rd] <= fast_rval;
                                    end else if (dec_uop.rd == 4'd13) begin
                                        if (use_psp) psp <= {fast_rval[31:2], 2'b00};
                                        else         msp <= {fast_rval[31:2], 2'b00};
                                    end else if (dec_uop.rd == 4'd14) begin
                                        lr <= fast_rval;
                                    end else begin
                                        if (dec_uop.mem_size != 2'b10) begin
                                            // PLD / PLI hint (Rt == 15 with byte/halfword load encoding): architectural NOP
                                        end else if (handler_mode && fast_rval[31:4] == 28'hFFFFFFF) begin
                                            logic [31:0] sp_after_ldr;
                                            sp_after_ldr   = (dec_uop.mem_wb && dec_uop.rn == 4'd13) ? ls_wb_addr : msp;
                                            exc_active[ipsr[4:0]] <= 1'b0;
                                            exc_use_psp    <= (fast_rval[3:0] == 4'hD);
                                            exc_sp_base    <= (fast_rval[3:0] == 4'hD) ? psp : sp_after_ldr;
                                            handler_mode   <= (fast_rval[3:0] == 4'h1);
                                            control_reg[1] <= (fast_rval[3:0] == 4'hD);
                                            exc_idx        <= 4'd0;
                                            id_valid       <= 1'b0;
                                            dmem_req       <= 1'b1;
                                            dmem_we        <= 1'b0;
                                            dmem_addr      <= (fast_rval[3:0] == 4'hD) ? psp : sp_after_ldr;
                                            state          <= ST_EXC_POP;
                                        end else begin
                                            pc       <= {fast_rval[31:1], 1'b0};
                                            id_valid <= 1'b0;
                                            epsr_it  <= 8'h00;
                                        end
                                    end
                                end

                                UOP_STORE: begin
                                    if (dec_uop.mem_wb) begin
                                        if (dec_uop.rn < 4'd13)      gpr[dec_uop.rn] <= ls_wb_addr;
                                        else if (dec_uop.rn == 4'd13) begin
                                            if (use_psp) psp <= ls_wb_addr; else msp <= ls_wb_addr;
                                        end else if (dec_uop.rn == 4'd14) lr <= ls_wb_addr;
                                    end

                                    if (dec_uop.mem_excl) begin
                                        if (excl_armed && excl_addr == ls_eff_addr[31:2] && excl_strex_ok) begin
                                            gpr[dec_uop.rd] <= 32'd0; // STREX succeeded
                                            excl_armed      <= 1'b0;
                                            dmem_req        <= 1'b1;
                                            dmem_we         <= 1'b1;
                                            dmem_be         <= 4'b1111;
                                            dmem_addr       <= {ls_eff_addr[31:2], 2'b00};
                                            dmem_wdata      <= alu_ra;
                                        end else begin
                                            gpr[dec_uop.rd] <= 32'd1; // STREX failed
                                        end
                                    end else if (ls_eff_addr[31:12] == 20'hE000E) begin
                                        // PPB Register Write (byte-lane aware: NVIC_IPR / SHPR are byte-accessible)
                                        logic [3:0]  pbe;
                                        logic [31:0] pwd;
                                        case (dec_uop.mem_size)
                                            2'b00:   begin pbe = 4'b0001 << ls_eff_addr[1:0]; pwd = {4{alu_ra[7:0]}}; end
                                            2'b01:   begin pbe = ls_eff_addr[1] ? 4'b1100 : 4'b0011; pwd = {2{alu_ra[15:0]}}; end
                                            default: begin pbe = 4'b1111; pwd = alu_ra; end
                                        endcase
                                        case ({ls_eff_addr[31:2], 2'b00})
                                            32'hE000_E010: syst_csr  <= pwd[2:0];
                                            32'hE000_E014: syst_rvr  <= pwd[23:0];
                                            32'hE000_E018: begin syst_cvr <= 24'd0; syst_countflag <= 1'b0; end
                                            32'hE000_E100: nvic_iser <= nvic_iser | pwd[7:0];
                                            32'hE000_E180: nvic_iser <= nvic_iser & ~pwd[7:0];
                                            32'hE000_E200: nvic_ipend<= nvic_ipend | pwd[7:0];
                                            32'hE000_E280: nvic_ipend<= nvic_ipend & ~pwd[7:0];
                                            32'hE000_E400: for (int b = 0; b < 4; b++) if (pbe[b]) nvic_ipr[b]   <= pwd[8*b +: 8] & PRIO_MASK;
                                            32'hE000_E404: for (int b = 0; b < 4; b++) if (pbe[b]) nvic_ipr[4+b] <= pwd[8*b +: 8] & PRIO_MASK;
                                            32'hE000_ED04: if (pbe[3]) begin
                                                if (pwd[28]) pendsv_pending  <= 1'b1;
                                                if (pwd[27]) pendsv_pending  <= 1'b0;
                                                if (pwd[26]) systick_pending <= 1'b1;
                                                if (pwd[25]) systick_pending <= 1'b0;
                                            end
                                            32'hE000_ED08: scb_vtor  <= {pwd[31:7], 7'd0};
                                            32'hE000_ED0C: if (pwd[31:16] == 16'h05FA) aircr_prigroup <= pwd[10:8];
                                            32'hE000_ED1C: if (pbe[3]) shpr_svc <= pwd[31:24] & PRIO_MASK;
                                            32'hE000_ED20: begin
                                                if (pbe[2]) shpr_pendsv  <= pwd[23:16] & PRIO_MASK;
                                                if (pbe[3]) shpr_systick <= pwd[31:24] & PRIO_MASK;
                                            end
                                            default: ;
                                        endcase
                                    end else begin
                                        dmem_req  <= 1'b1;
                                        dmem_we   <= 1'b1;
                                        dmem_addr <= {ls_eff_addr[31:2], 2'b00};
                                        case (dec_uop.mem_size)
                                            2'b00: begin
                                                dmem_be    <= (4'b0001 << ls_eff_addr[1:0]);
                                                dmem_wdata <= {4{alu_ra[7:0]}};
                                            end
                                            2'b01: begin
                                                dmem_be    <= ls_eff_addr[1] ? 4'b1100 : 4'b0011;
                                                dmem_wdata <= {2{alu_ra[15:0]}};
                                            end
                                            default: begin
                                                dmem_be    <= 4'b1111;
                                                dmem_wdata <= alu_ra;
                                            end
                                        endcase
                                    end
                                end

                                UOP_MULTI_MEM: begin
                                    // Crack PUSH/POP/LDM/STM into clean single-word micro-steps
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

                                UOP_TBB: begin
                                    logic [31:0] taddr;
                                    tbb_is_half          <= dec_uop.sub_op[0];
                                    tbb_base_pc          <= id_pc + 32'd4;
                                    taddr                = ((dec_uop.rn == 4'd15) ? (id_pc + 32'd4) : alu_rn) +
                                                           (dec_uop.sub_op[0] ? {alu_rm[30:0], 1'b0} : alu_rm);
                                    mem_pending_byte_off <= taddr[1:0];
                                    dmem_req             <= 1'b1;
                                    dmem_we              <= 1'b0;
                                    dmem_addr            <= {taddr[31:2], 2'b00};
                                    id_valid             <= 1'b0;
                                    state                <= ST_TBB_WAIT;
                                end

                                UOP_SYS_PSR: begin
                                    if (dec_uop.sub_op == 4'd5) begin
                                        // CPSID / CPSIE (i -> PRIMASK, f -> FAULTMASK)
                                        if (dec_uop.imm32[1])
                                            primask <= dec_uop.imm32[4];
                                        if (dec_uop.imm32[0])
                                            faultmask <= dec_uop.imm32[4];
                                    end else if (dec_uop.sub_op == 4'd0) begin
                                        // MRS Rd, SYSm
                                        logic [31:0] s_val;
                                        case (dec_uop.sysm)
                                            8'd0, 8'd2: s_val = {apsr_nzcv, apsr_q, 27'd0};
                                            8'd1, 8'd3: s_val = {apsr_nzcv, apsr_q, 18'd0, ipsr};
                                            8'd5:  s_val = {23'd0, ipsr};
                                            8'd8:  s_val = msp;
                                            8'd9:  s_val = psp;
                                            8'd16: s_val = {31'd0, primask};
                                            8'd17, 8'd18: s_val = {24'd0, basepri};
                                            8'd19: s_val = {31'd0, faultmask};
                                            8'd20: s_val = {30'd0, control_reg};
                                            default: s_val = 32'd0;
                                        endcase
                                        if (dec_uop.rd < 4'd13) gpr[dec_uop.rd] <= s_val;
                                    end else if (dec_uop.sub_op == 4'd1) begin
                                        // MSR SYSm, Rn
                                        case (dec_uop.sysm)
                                            8'd0, 8'd3: {apsr_nzcv, apsr_q} <= alu_rn[31:27];
                                            8'd8:  msp         <= {alu_rn[31:2], 2'b00};
                                            8'd9:  psp         <= {alu_rn[31:2], 2'b00};
                                            8'd16: primask     <= alu_rn[0];
                                            8'd17: basepri     <= alu_rn[7:0] & PRIO_MASK;
                                            8'd18: if ((alu_rn[7:0] & PRIO_MASK) != 8'd0 &&
                                                       (basepri == 8'd0 || (alu_rn[7:0] & PRIO_MASK) < basepri))
                                                       basepri <= alu_rn[7:0] & PRIO_MASK;
                                            8'd19: faultmask   <= alu_rn[0];
                                            8'd20: control_reg <= alu_rn[1:0];
                                            default: ;
                                        endcase
                                    end
                                end

                                UOP_BARRIER: begin
                                    if (dec_uop.sub_op == 4'd2 || dec_uop.sub_op == 4'd1)
                                        excl_armed <= 1'b0; // CLREX
                                end

                                UOP_DUAL_MEM: begin
                                    // LDRD / STRD Rt, Rt2, [Rn, #+/-imm]{!} / [Rn], #+/-imm / literal
                                    logic [31:0] d_base, d_off;
                                    d_base = (dec_uop.rn == 4'd15) ? ((id_pc + 32'd4) & 32'hFFFF_FFFC) : alu_rn;
                                    d_off  = dec_uop.mem_add ? (d_base + dec_uop.imm32) : (d_base - dec_uop.imm32);
                                    dual_addr    <= dec_uop.mem_pre ? d_off : d_base;
                                    dual_rt      <= dec_uop.rd;
                                    dual_rt2     <= dec_uop.ra;
                                    dual_is_load <= dec_uop.sub_op[0];
                                    dual_step    <= 1'b0;
                                    dual_wd0     <= read_reg(dec_uop.rd, id_pc);
                                    dual_wd1     <= read_reg(dec_uop.ra, id_pc);
                                    if (dec_uop.mem_wb) begin
                                        if (dec_uop.rn < 4'd13)       gpr[dec_uop.rn] <= d_off;
                                        else if (dec_uop.rn == 4'd13) begin
                                            if (use_psp) psp <= d_off; else msp <= d_off;
                                        end else if (dec_uop.rn == 4'd14) lr <= d_off;
                                    end
                                    pc       <= id_pc + 32'd4;
                                    id_valid <= 1'b0;
                                    state    <= ST_DUAL_STEP;
                                end

                                default: ;
                            endcase
                        end
                    end
                end

                ST_MEM_WAIT: begin
                    logic [31:0] rval;
                    logic [7:0]  rb;
                    logic [15:0] rh;
                    rb = (mem_rdata_mux >> (mem_pending_byte_off * 8)) & 8'hFF;
                    rh = mem_pending_byte_off[1] ? mem_rdata_mux[31:16] : mem_rdata_mux[15:0];
                    case (mem_pending_size)
                        2'b00: rval = mem_pending_signed ? {{24{rb[7]}}, rb} : {24'd0, rb};
                        2'b01: rval = mem_pending_signed ? {{16{rh[15]}}, rh} : {16'd0, rh};
                        default: rval = mem_rdata_mux;
                    endcase

                    if (mem_pending_rd < 4'd13) begin
                        gpr[mem_pending_rd] <= rval;
                        state               <= ST_PIPE_RUN;
                    end else if (mem_pending_rd == 4'd13) begin
                        if (use_psp) psp <= {rval[31:2], 2'b00};
                        else         msp <= {rval[31:2], 2'b00};
                        state <= ST_PIPE_RUN;
                    end else if (mem_pending_rd == 4'd14) begin
                        lr    <= rval;
                        state <= ST_PIPE_RUN;
                    end else begin
                        if (handler_mode && rval[31:4] == 28'hFFFFFFF) begin
                            exc_active[ipsr[4:0]] <= 1'b0;
                            exc_use_psp    <= (rval[3:0] == 4'hD);
                            exc_sp_base    <= (rval[3:0] == 4'hD) ? psp : msp;
                            handler_mode   <= (rval[3:0] == 4'h1);
                            control_reg[1] <= (rval[3:0] == 4'hD);
                            exc_idx        <= 4'd0;
                            dmem_req       <= 1'b1;
                            dmem_we        <= 1'b0;
                            dmem_addr      <= (rval[3:0] == 4'hD) ? psp : msp;
                            state          <= ST_EXC_POP;
                        end else begin
                            pc      <= {rval[31:1], 1'b0};
                            epsr_it <= 8'h00;
                            state   <= ST_PIPE_RUN;
                        end
                    end
                end

                ST_MULTI_STEP: begin
                    if (multi_mask == 16'd0) begin
                        if (multi_do_wb) begin
                            if (multi_rn < 4'd13) gpr[multi_rn] <= multi_wb_val;
                            else if (multi_rn == 4'd13) begin
                                if (use_psp) psp <= multi_wb_val;
                                else         msp <= multi_wb_val;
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
                                    if (use_psp) psp <= multi_wb_val;
                                    else         msp <= multi_wb_val;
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
                        if (use_psp) psp <= {dmem_rdata[31:2], 2'b00};
                        else         msp <= {dmem_rdata[31:2], 2'b00};
                        state <= ST_MULTI_STEP;
                    end else if (multi_cur_reg == 4'd14) begin
                        lr    <= dmem_rdata;
                        state <= ST_MULTI_STEP;
                    end else begin
                        if (handler_mode && dmem_rdata[31:4] == 28'hFFFFFFF) begin
                            exc_active[ipsr[4:0]] <= 1'b0;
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

                ST_DUAL_STEP: begin
                    dmem_req  <= 1'b1;
                    dmem_addr <= {dual_addr[31:2], 2'b00} + (dual_step ? 32'd4 : 32'd0);
                    if (dual_is_load) begin
                        dmem_we <= 1'b0;
                        state   <= ST_DUAL_LWAIT;
                    end else begin
                        dmem_we    <= 1'b1;
                        dmem_be    <= 4'b1111;
                        dmem_wdata <= dual_step ? dual_wd1 : dual_wd0;
                        dual_step  <= 1'b1;
                        if (dual_step) state <= ST_PIPE_RUN;
                    end
                end

                ST_DUAL_LWAIT: begin
                    logic [3:0] tr;
                    tr = dual_step ? dual_rt2 : dual_rt;
                    if (tr < 4'd13)       gpr[tr] <= dmem_rdata;
                    else if (tr == 4'd13) begin
                        if (use_psp) psp <= {dmem_rdata[31:2], 2'b00}; else msp <= {dmem_rdata[31:2], 2'b00};
                    end else if (tr == 4'd14) lr <= dmem_rdata;
                    dual_step <= 1'b1;
                    state     <= dual_step ? ST_PIPE_RUN : ST_DUAL_STEP;
                end

                ST_TBB_WAIT: begin
                    logic [15:0] off_val;
                    if (tbb_is_half)
                        off_val = mem_pending_byte_off[1] ? dmem_rdata[31:16] : dmem_rdata[15:0];
                    else
                        off_val = {8'd0, (dmem_rdata >> (mem_pending_byte_off * 8)) & 8'hFF};
                    pc      <= (tbb_base_pc + {15'd0, off_val, 1'b0}) & 32'hFFFF_FFFE;
                    epsr_it <= 8'h00;
                    state   <= ST_PIPE_RUN;
                end

                // Clean-Room Micro-Sequenced 8-Word AAPCS Exception Frame Push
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
                        if (exc_use_psp) psp <= exc_sp_base;
                        else             msp <= exc_sp_base;
                        lr           <= exc_use_psp ? 32'hFFFF_FFFD : (handler_mode ? 32'hFFFF_FFF1 : 32'hFFFF_FFF9);
                        exc_active[exc_num_latched[4:0]] <= 1'b1;
                        control_reg[1] <= 1'b0; // CONTROL.SPSEL cleared on exception entry
                        handler_mode <= 1'b1;
                        ipsr         <= exc_num_latched;
                        epsr_it      <= 8'h00;
                        state        <= ST_EXC_VEC;
                        exc_idx      <= 4'd0;
                    end else begin
                        exc_idx <= exc_idx + 4'd1;
                    end
                end

                ST_EXC_VEC: begin
                    if (exc_idx == 4'd0) begin
                        // Read vector from IMEM by setting pc to VTOR + exc_num*4
                        pc      <= scb_vtor + {21'd0, exc_num_latched, 2'b00};
                        exc_idx <= 4'd1;
                    end else begin
                        pc       <= {imem_rdata_lo[31:1], 1'b0};
                        id_valid <= 1'b0;
                        state    <= ST_PIPE_RUN;
                    end
                end

                // Clean-Room Micro-Sequenced 8-Word AAPCS Exception Frame Pop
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
                        // Undo STKALIGN padding recorded in stacked xPSR[9]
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
            end // !(dmem_req && !dmem_ready)
        end
    end


    assign dbg_pc   = pc;
    assign dbg_xpsr = {apsr_nzcv, apsr_q, epsr_it[1:0], 1'b1, 8'd0, epsr_it[7:2], 1'b0, ipsr};
    assign dbg_r0   = gpr[0];
    assign dbg_r1   = gpr[1];
    assign dbg_r2   = gpr[2];
    assign dbg_r3   = gpr[3];
    assign dbg_msp  = msp;
    assign dbg_psp  = psp;

endmodule
