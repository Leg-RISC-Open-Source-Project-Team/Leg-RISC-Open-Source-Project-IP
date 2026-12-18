`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0 (ARM11 MPCore-Class) (Leg v6 / Legv6SMP)
// Module:  leg11_core
// Clean-Room ARM11 MPCore-Class Symmetric Multiprocessor CPU Core, engineered
// on the backward-compatible Leg v7 clean-room microarchitectural foundation.
//
// Architectural Highlights:
// - Full A32 + T16/T32 Interworking ISA (-mcpu=arm11mpcore & Leg v7 compatible)
// - 7 Banked Processor Modes (USR, FIQ R8-R14, IRQ, SVC, ABT, UND, SYS)
// - Authentic ARM11 MPCore + v7 CP15 System Control:
//     * MIDR  (c0,c0,0) = 0x4C0F_B024 ('L', Radix-Max0 (ARM11 MPCore-Class) r0p4)
//     * MPIDR (c0,c0,5) = {1'b1, 21'd0, 2'(NUM_CORES-1), 6'd0, 2'(CORE_ID)}
//     * CBAR  (opc1=4, c15,c0,0) = PERIPHBASE (default 0x1F00_0000)
//     * SCTLR (M, C, I, V), ACTLR (SMP bit[6]), TTBR0, DACR, DFSR/DFAR, VBAR
//     * ARM11 CP15 c7 Barriers (DMB/DSB/ISB/WFI) & Cache/TLB Maintenance (c7/c8)
// - 2-Level Hardware VMSAv6/v7 MMU (1MB Sections + 4KB Small Pages, 8-Entry TLB)
// - 64-Line Write-Through Coherent L1 Data Cache with LegSCU Snoop-Invalidate!
// - Integrated VFP11/VFPv3-compatible IEEE-754 Single-Precision FPU (S0..S31)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_core
    import legv7_pkg::*;
#(
    parameter int          CORE_ID      = 0,
    parameter int          NUM_CORES    = 4,
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000,
    parameter logic [31:0] PERIPHBASE   = 32'h1F00_0000,
    parameter bit          ENABLE_VFP   = 1'b1,
    parameter bit          ALLOW_HW_DIV = 1'b1
)(
    input  logic        clk,
    input  logic        rst_n,

    // 64-bit Physical Instruction Fetch Bus (supports unaligned T16/T32 & A32)
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,

    // Coherent Cluster Data & Page-Table-Walker Bus
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_ren,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
    input  logic [31:0] dbus_rdata,
    input  logic        dbus_ready    = 1'b1,

    // Global Coherent Exclusive Monitor Hooks (LegSCU)
    output logic [1:0]  excl_op,
    output logic [31:2] excl_paddr,
    input  logic        excl_strex_ok = 1'b1,

    // LegSCU Hardware L1 D-Cache Coherency Snoop Port
    output logic        smp_coherent_en, // ACTLR.SMP && SCTLR.C
    input  logic        snoop_valid,
    input  logic [31:2] snoop_paddr,
    input  logic        scu_inv_all,

    // Interrupts (driven by LegDIC Banked CPU Interface) & SMP Event Bus
    input  logic        ext_irq,
    input  logic        ext_fiq      = 1'b0,
    input  logic        event_in     = 1'b0,
    output logic        sev_out,

    // Hardware Telemetry & Performance Counters
    output logic [31:0] dbg_pc,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dcache_hits,
    output logic [31:0] perf_snoop_inv,
    output logic [31:0] perf_tlb_walks
);

    // -------------------------------------------------------------------------
    // 1. 7-Mode Banked Register File, CPSR/SPSR & 32-Reg VFP Bank
    // -------------------------------------------------------------------------
    logic [31:0] usr_r [0:14];
    logic [31:0] fiq_r [8:14];
    logic [31:0] svc_sp, svc_lr;
    logic [31:0] irq_sp, irq_lr;
    logic [31:0] abt_sp, abt_lr;
    logic [31:0] und_sp, und_lr;
    logic [31:0] mon_sp, mon_lr;
    logic [31:0] pc;

    logic [3:0]  cpsr_nzcv;
    logic        cpsr_q;
    logic [7:0]  cpsr_it;
    logic        cpsr_i, cpsr_f, cpsr_t;
    arm_mode_e   cpsr_mode;
    logic [31:0] spsr_fiq, spsr_irq, spsr_svc, spsr_abt, spsr_und, spsr_mon;

    logic [31:0] vfp_s [0:31];
    logic [3:0]  fpscr_nzcv;

    logic        excl_armed;
    logic [3:0] excl_access;
    logic [31:2] excl_addr_local;
    logic        event_reg;

    // CP15 System Control Registers
    logic [31:0] cp15_sctlr;      // [0]=M, [2]=C, [12]=I, [13]=V
    logic [31:0] cp15_actlr;      // [6]=SMP, [0]=FW
    logic [31:0] cp15_ttbr0;
    logic [31:0] cp15_dacr;
    logic [31:0] cp15_dfsr, cp15_ifsr;
    logic [31:0] cp15_dfar, cp15_ifar;
    logic [31:0] cp15_vbar;
    logic [31:0] cp15_contextidr;

    assign smp_coherent_en = cp15_sctlr[2] & cp15_actlr[6];

    function automatic logic [31:0] pack_cpsr();
        return {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 2'b00, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
    endfunction

    function automatic logic [31:0] read_spsr(input arm_mode_e m);
        case (m)
            MODE_FIQ: return spsr_fiq;
            MODE_IRQ: return spsr_irq;
            MODE_SVC: return spsr_svc;
            MODE_ABT: return spsr_abt;
            MODE_UND: return spsr_und;
            MODE_MON: return spsr_mon;
            default:  return pack_cpsr();
        endcase
    endfunction

    function automatic logic [31:0] read_gpr(input logic [3:0] idx);
        if (idx == 4'd15) return pc + (cpsr_t ? 32'd4 : 32'd8);
        if (cpsr_mode == MODE_FIQ && idx >= 4'd8) return fiq_r[idx];
        if (idx == 4'd13) begin
            case (cpsr_mode)
                MODE_SVC: return svc_sp;
                MODE_IRQ: return irq_sp;
                MODE_ABT: return abt_sp;
                MODE_UND: return und_sp;
                MODE_MON: return mon_sp;
                default:  return usr_r[13];
            endcase
        end
        if (idx == 4'd14) begin
            case (cpsr_mode)
                MODE_SVC: return svc_lr;
                MODE_IRQ: return irq_lr;
                MODE_ABT: return abt_lr;
                MODE_UND: return und_lr;
                MODE_MON: return mon_lr;
                default:  return usr_r[14];
            endcase
        end
        return usr_r[idx];
    endfunction

    task automatic write_banked_gpr(input logic [3:0] idx, input logic [31:0] val);
        if (cpsr_mode == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) begin
            fiq_r[idx] <= val;
        end else if (idx == 4'd13) begin
            case (cpsr_mode)
                MODE_SVC: svc_sp <= val;
                MODE_IRQ: irq_sp <= val;
                MODE_ABT: abt_sp <= val;
                MODE_UND: und_sp <= val;
                MODE_MON: mon_sp <= val;
                default:  usr_r[13] <= val;
            endcase
        end else if (idx == 4'd14) begin
            case (cpsr_mode)
                MODE_SVC: svc_lr <= val;
                MODE_IRQ: irq_lr <= val;
                MODE_ABT: abt_lr <= val;
                MODE_UND: und_lr <= val;
                MODE_MON: mon_lr <= val;
                default:  usr_r[14] <= val;
            endcase
        end else if (idx < 4'd13) begin
            usr_r[idx] <= val;
        end
    endtask

    task automatic restore_cpsr_from_spsr();
        logic [31:0] sp_v;
        sp_v      = read_spsr(cpsr_mode);
        cpsr_nzcv <= sp_v[31:28];
        cpsr_q    <= sp_v[27];
        cpsr_it   <= {sp_v[15:10], sp_v[26:25]};
        cpsr_i    <= sp_v[7];
        cpsr_f    <= sp_v[6];
        cpsr_t    <= sp_v[5];
        cpsr_mode <= arm_mode_e'(sp_v[4:0]);
    endtask

    // -------------------------------------------------------------------------
    // 2. 8-Entry Unified VMSAv6/v7 TLB & 64-Line Coherent Write-Through L1 D$
    // -------------------------------------------------------------------------
    localparam int TLB_ENTRIES  = 8;
    localparam int DCACHE_LINES = 64;

    logic        tlb_valid   [0:TLB_ENTRIES-1];
    logic        tlb_is_sec  [0:TLB_ENTRIES-1]; // 1 = 1MB Section, 0 = 4KB Small Page
    logic [19:0] tlb_vpn     [0:TLB_ENTRIES-1];
    logic [19:0] tlb_ppn     [0:TLB_ENTRIES-1];
    logic [2:0]  tlb_ap      [0:TLB_ENTRIES-1]; // {AP2, AP[1:0]}
    logic        tlb_c_bit   [0:TLB_ENTRIES-1];
    logic [7:0]  tlb_asid    [0:TLB_ENTRIES-1];
    logic [2:0]  tlb_repl_ptr;

    logic        dcache_valid [0:DCACHE_LINES-1];
    logic [23:0] dcache_tag   [0:DCACHE_LINES-1]; // paddr[31:8] (word-indexed 64 lines: paddr[7:2])
    logic [31:0] dcache_data  [0:DCACHE_LINES-1];

    function automatic void mmu_lookup(
        input  logic [31:0] vaddr,
        input  logic        is_write,
        output logic        hit,
        output logic        perm_fault,
        output logic [31:0] paddr,
        output logic        cacheable
    );
        logic is_user;
        is_user = (cpsr_mode == MODE_USR);
        if (!cp15_sctlr[0]) begin
            hit        = 1'b1;
            perm_fault = 1'b0;
            paddr      = vaddr;
            cacheable  = cp15_sctlr[2] && (vaddr[31:28] == 4'h2);
        end else begin
            hit        = 1'b0;
            perm_fault = 1'b0;
            paddr      = vaddr;
            cacheable  = 1'b0;
            for (int i = 0; i < TLB_ENTRIES; i++) begin
                if (tlb_valid[i] && (tlb_asid[i] == cp15_contextidr[7:0])) begin
                    logic match;
                    match = tlb_is_sec[i] ? (tlb_vpn[i][19:8] == vaddr[31:20])
                                          : (tlb_vpn[i]       == vaddr[31:12]);
                    if (match) begin
                        hit       = 1'b1;
                        paddr     = tlb_is_sec[i] ? {tlb_ppn[i][19:8], vaddr[19:0]}
                                                  : {tlb_ppn[i],       vaddr[11:0]};
                        cacheable = cp15_sctlr[2] & tlb_c_bit[i];
                        case (tlb_ap[i])
                            3'b000: perm_fault = 1'b1;
                            3'b001: perm_fault = is_user;
                            3'b010: perm_fault = is_user & is_write;
                            3'b011: perm_fault = 1'b0;
                            3'b101: perm_fault = is_user | is_write;
                            3'b110,
                            3'b111: perm_fault = is_write;
                            default: perm_fault = 1'b1;
                        endcase
                    end
                end
            end
        end
    endfunction

    // Instruction MMU Translation
    logic        immu_hit, immu_fault, immu_cache;
    logic [31:0] immu_paddr;
    always_comb begin
        mmu_lookup(pc, 1'b0, immu_hit, immu_fault, immu_paddr, immu_cache);
    end
    assign ibus_paddr = {immu_paddr[31:2], 2'b00};

    // Dual A32 / T32 Fetch & Decode
    logic [15:0] fetch_hw0, fetch_hw1;
    always_comb begin
        if (pc[1] == 1'b0) begin
            fetch_hw0 = ibus_rdata0[15:0];
            fetch_hw1 = ibus_rdata0[31:16];
        end else begin
            fetch_hw0 = ibus_rdata0[31:16];
            fetch_hw1 = ibus_rdata1[15:0];
        end
    end

    leg_uop_t a32_uop, t32_uop, dec_uop;
    radix_max0_a32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ENABLE_VFP)
    ) u_a32_dec (
        .instr (ibus_rdata0),
        .pc    (pc),
        .cin   (cpsr_nzcv[1]),
        .uop   (a32_uop)
    );

    legv7_t32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ENABLE_VFP)
    ) u_t32_dec (
        .hw0      (fetch_hw0),
        .hw1      (fetch_hw1),
        .pc       (pc),
        .it_state (cpsr_it),
        .cin      (cpsr_nzcv[1]),
        .uop      (t32_uop)
    );

    assign dec_uop = cpsr_t ? t32_uop : a32_uop;

    // Integer ALU / Shifter & Hardware VFP Unit
    logic [31:0] alu_rn, alu_rm, alu_ra, alu_res, alu_res_hi;
    logic [3:0]  alu_nzcv;
    logic        alu_q;
    always_comb begin
        alu_rn = read_gpr(dec_uop.rn);
        if (cpsr_t && dec_uop.rn == 4'd15 && (dec_uop.uclass == UOP_LOAD || (dec_uop.uclass == UOP_ALU && (dec_uop.alu_op == ALU_ADD || dec_uop.alu_op == ALU_SUB))))
            alu_rn = (pc + 32'd4) & 32'hFFFF_FFFC;
        alu_rm = read_gpr(dec_uop.rm);
        alu_ra = read_gpr(dec_uop.ra);
    end

    legv7_alu_shifter #(.ENABLE_MUL(1'b1), .ENABLE_DIV(ALLOW_HW_DIV)) u_alu (
        .uop        (dec_uop),
        .rn_val     (alu_rn),
        .rm_val     (alu_rm),
        .ra_val     (alu_ra),
        .nzcv_in    (cpsr_nzcv),
        .q_in       (cpsr_q),
        .res_out    (alu_res),
        .res_hi_out (alu_res_hi),
        .nzcv_out   (alu_nzcv),
        .q_out      (alu_q)
    );

    logic [31:0] vfp_res;
    logic [3:0]  vfp_nzcv_out;
    generate
        if (ENABLE_VFP) begin : gen_vfp
            legv7_vfp_unit u_vfp (
                .op             (dec_uop.vfp_op),
                .vd_in          (vfp_s[dec_uop.vfp_vd]),
                .vn_in          (vfp_s[dec_uop.vfp_vn]),
                .vm_in          (vfp_s[dec_uop.vfp_vm]),
                .fpscr_nzcv_in  (fpscr_nzcv),
                .res_f32        (vfp_res),
                .fpscr_nzcv_out (vfp_nzcv_out)
            );
        end else begin : gen_no_vfp
            assign vfp_res       = 32'd0;
            assign vfp_nzcv_out  = fpscr_nzcv;
        end
    endgenerate

    // Effective Virtual Address & Data MMU Lookup
    logic [31:0] ls_offset, ls_eff_va, ls_wb_va;
    always_comb begin
        if (dec_uop.uclass == UOP_VFP) begin
            ls_offset = dec_uop.imm32;
            ls_wb_va  = dec_uop.mem_add ? (alu_rn + ls_offset) : (alu_rn - ls_offset);
            ls_eff_va = ls_wb_va;
        end else begin
            logic [31:0] sh_rm;
            case (dec_uop.sh_type)
                2'b00: sh_rm = alu_rm << dec_uop.sh_amt;
                2'b01: sh_rm = (dec_uop.sh_amt == 5'd0) ? 32'd0 : (alu_rm >> dec_uop.sh_amt);
                2'b10: sh_rm = (dec_uop.sh_amt == 5'd0) ? {32{alu_rm[31]}} : ($signed(alu_rm) >>> dec_uop.sh_amt);
                default: sh_rm = (dec_uop.sh_amt == 5'd0) ? {cpsr_nzcv[1], alu_rm[31:1]} : ((alu_rm >> dec_uop.sh_amt) | (alu_rm << (32 - dec_uop.sh_amt)));
            endcase
            ls_offset = dec_uop.use_imm ? dec_uop.imm32 : sh_rm;
            ls_wb_va  = dec_uop.mem_add ? (alu_rn + ls_offset) : (alu_rn - ls_offset);
            ls_eff_va = dec_uop.mem_pre ? ls_wb_va : alu_rn;
        end
    end

    logic is_mem_load, is_mem_store;
    assign is_mem_load  = (dec_uop.uclass == UOP_LOAD)  || (dec_uop.uclass == UOP_VFP && dec_uop.vfp_op == VFP_LDR_32);
    assign is_mem_store = (dec_uop.uclass == UOP_STORE) || (dec_uop.uclass == UOP_VFP && dec_uop.vfp_op == VFP_STR_32);

    logic [5:0]  multi_nregs_comb, fp_left;
    logic [4:0] fp_reg;
    logic multi_fp;
    logic [31:0] fpexc;
    logic [27:0] fpscr_low;
    logic [31:0] multi_start_va_comb, multi_wb_va_comb;
    always_comb begin
        multi_nregs_comb = dec_uop.sub_op[2] ? dec_uop.imm32[7:2] : {1'b0,popcount16(dec_uop.reglist)};
        if (dec_uop.mem_add) begin
            multi_start_va_comb = alu_rn + (dec_uop.mem_pre ? 32'd4 : 32'd0);
            multi_wb_va_comb    = alu_rn + ({24'd0, multi_nregs_comb, 2'b00});
        end else begin
            multi_start_va_comb = alu_rn - ({24'd0, multi_nregs_comb, 2'b00}) + (dec_uop.mem_pre ? 32'd0 : 32'd4);
            multi_wb_va_comb    = alu_rn - ({24'd0, multi_nregs_comb, 2'b00});
        end
    end

    logic        dmmu_hit, dmmu_fault, dmmu_cache;
    logic [31:0] dmmu_paddr;
    always_comb begin
        logic [31:0] check_va;
        logic        check_wr;
        if (dec_uop.uclass == UOP_MULTI_MEM) begin
            check_va = multi_start_va_comb;
            check_wr = ~dec_uop.sub_op[0];
        end else if (dec_uop.uclass == UOP_DUAL_MEM) begin
            check_va = dec_uop.mem_pre ? (dec_uop.mem_add ? (alu_rn + dec_uop.imm32) : (alu_rn - dec_uop.imm32)) : alu_rn;
            check_wr = ~dec_uop.sub_op[0];
        end else begin
            check_va = ls_eff_va;
            check_wr = is_mem_store;
        end
        mmu_lookup(check_va, check_wr, dmmu_hit, dmmu_fault, dmmu_paddr, dmmu_cache);
    end

    // Coherent L1 D-Cache Tag Lookup on dmmu_paddr
    logic [5:0]  dc_idx;
    logic [23:0] dc_tag;
    logic        dc_hit;
    assign dc_idx = dmmu_paddr[7:2];
    assign dc_tag = dmmu_paddr[31:8];
    assign dc_hit = dmmu_cache && dcache_valid[dc_idx] && (dcache_tag[dc_idx] == dc_tag);

    // Core Execution & Hardware PTW FSM
    typedef enum logic [2:0] {
        ST_RUN        = 3'd0,
        ST_MULTI_STEP = 3'd1,
        ST_MULTI_WAIT = 3'd2,
        ST_DUAL_STEP  = 3'd3,
        ST_DUAL_WAIT  = 3'd4,
        ST_PTW_L1     = 3'd5,
        ST_PTW_L2     = 3'd6
    } leg11_state_e;

    leg11_state_e state;

    logic [15:0] multi_mask;
    logic [31:0] multi_pa, multi_wb_val;
    logic [3:0]  multi_rn, multi_cur_reg;
    logic        multi_is_load, multi_do_wb, multi_s_bit;

    logic [31:0] dual_pa, dual_wd0, dual_wd1;
    logic [3:0]  dual_rt, dual_rt2;
    logic        dual_is_load, dual_step;

    logic [31:0] ptw_va, ptw_l1_desc;
    logic        ptw_is_ifetch, ptw_is_write;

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

    function automatic logic [31:0] exc_vec_base();
        return cp15_sctlr[13] ? 32'hFFFF_0000 : cp15_vbar;
    endfunction

    function automatic logic [31:0] int32_to_fp32(input logic [31:0] val, input logic is_sgn);
        logic        sgn;
        logic [31:0] mag;
        int          msb;
        logic [7:0]  exp8;
        logic [22:0] mant23;
        if (val == 32'd0) return 32'd0;
        sgn = is_sgn & val[31];
        mag = sgn ? (32'd0 - val) : val;
        msb = 0;
        for (int b = 0; b < 32; b++) begin
            if (mag[b]) msb = b;
        end
        exp8 = 8'd127 + 8'(msb);
        if (msb <= 23)
            mant23 = 23'((mag << (23 - msb)) & 32'h007F_FFFF);
        else
            mant23 = 23'((mag >> (msb - 23)) & 32'h007F_FFFF);
        return {sgn, exp8, mant23};
    endfunction

    // Combinational Read Address for Zero-Wait Coherent Cluster Bus
    assign dbus_rpaddr = (state == ST_RUN) ? {dmmu_paddr[31:2], 2'b00} : dbus_paddr;

    logic irq_pending_take, fiq_pending_take;
    assign fiq_pending_take = ext_fiq && !cpsr_f && !it_is_active(cpsr_it);
    assign irq_pending_take = ext_irq && !cpsr_i && !it_is_active(cpsr_it);

    logic cond_pass, need_dmmu, dmmu_ready_ok, pipe_fire;
    assign cond_pass     = eval_cond(dec_uop.cond, cpsr_nzcv);
    assign need_dmmu     = cond_pass && (is_mem_load || is_mem_store || dec_uop.uclass == UOP_MULTI_MEM || dec_uop.uclass == UOP_DUAL_MEM);
    assign dmmu_ready_ok = !need_dmmu || (dmmu_hit && !dmmu_fault);
    assign pipe_fire     = (state == ST_RUN) && !(dbus_req && !dbus_ready) &&
                           !fiq_pending_take && !irq_pending_take &&
                           immu_hit && !immu_fault &&
                           !dec_uop.illegal && !dec_uop.quarantined &&
                           dmmu_ready_ok && cond_pass;

    assign dbus_ren   = pipe_fire && is_mem_load && !dc_hit;
    assign excl_paddr = dmmu_paddr[31:2];
    assign sev_out    = pipe_fire && (dec_uop.uclass == UOP_BARRIER) &&
                        ((cpsr_t && dec_uop.sub_op == 4'd5) || (!cpsr_t && dec_uop.sub_op == 4'd10));

    always_comb begin
        excl_op = 2'b00;
        if ((state == ST_RUN) && !(dbus_req && !dbus_ready) && (fiq_pending_take || irq_pending_take))
            excl_op = 2'b11;
        else if (pipe_fire) begin
            if (dec_uop.uclass == UOP_LOAD && dec_uop.mem_excl)       excl_op = 2'b01;
            else if (dec_uop.uclass == UOP_STORE && dec_uop.mem_excl) excl_op = 2'b10;
            else if (dec_uop.uclass == UOP_SVC_SMC || (dec_uop.uclass == UOP_BARRIER && dec_uop.sub_op == 4'd1))
                excl_op = 2'b11;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 15; i++) usr_r[i] <= 32'd0;
            for (int i = 8; i < 15; i++) fiq_r[i] <= 32'd0;
            svc_sp <= 32'd0; svc_lr <= 32'd0;
            irq_sp <= 32'd0; irq_lr <= 32'd0;
            abt_sp <= 32'd0; abt_lr <= 32'd0;
            und_sp <= 32'd0; und_lr <= 32'd0;
            mon_sp <= 32'd0; mon_lr <= 32'd0;
            pc     <= RESET_PC;

            cpsr_nzcv <= 4'b0000;
            cpsr_q    <= 1'b0;
            cpsr_it   <= 8'h00;
            cpsr_i    <= 1'b1; // Masked at reset per ARMv6/v7 spec
            cpsr_f    <= 1'b1;
            cpsr_t    <= 1'b0; // Boot in A32 Supervisor mode
            cpsr_mode <= MODE_SVC;
            spsr_fiq <= 32'd0; spsr_irq <= 32'd0; spsr_svc <= 32'd0;
            spsr_abt <= 32'd0; spsr_und <= 32'd0; spsr_mon <= 32'd0;

            for (int i = 0; i < 32; i++) vfp_s[i] <= 32'd0;
            fpscr_nzcv <= 4'd0;
            fpscr_low <= 0;
            fpexc <= 32'h40000000;
            multi_fp <= 0;
            fp_left <= 0;
            fp_reg <= 0;

            excl_armed      <= 1'b0;
            excl_addr_local <= 30'd0;
            event_reg       <= 1'b0;

            cp15_sctlr      <= 32'h00C5_0078; // MMU=0, D$=0, I$=0 at reset
            cp15_actlr      <= 32'h0000_0000;
            cp15_ttbr0      <= 32'd0;
            cp15_dacr       <= 32'h5555_5555;
            cp15_dfsr       <= 32'd0;
            cp15_ifsr       <= 32'd0;
            cp15_dfar       <= 32'd0;
            cp15_ifar       <= 32'd0;
            cp15_vbar       <= 32'd0;
            cp15_contextidr <= 32'd0;

            for (int i = 0; i < TLB_ENTRIES; i++) begin
                tlb_valid[i]  <= 1'b0;
                tlb_is_sec[i] <= 1'b0;
                tlb_vpn[i]    <= 20'd0;
                tlb_ppn[i]    <= 20'd0;
                tlb_ap[i]     <= 3'd0;
                tlb_c_bit[i]  <= 1'b0;
                tlb_asid[i]   <= 8'd0;
            end
            tlb_repl_ptr <= 3'd0;

            for (int i = 0; i < DCACHE_LINES; i++) begin
                dcache_valid[i] <= 1'b0;
                dcache_tag[i]   <= 24'd0;
                dcache_data[i]  <= 32'd0;
            end

            dbus_req         <= 1'b0;
            dbus_we          <= 1'b0;
            dbus_be          <= 4'd0;
            dbus_paddr       <= 32'd0;
            dbus_wdata       <= 32'd0;
            perf_cycles      <= 32'd0;
            perf_instret     <= 32'd0;
            perf_dcache_hits <= 32'd0;
            perf_snoop_inv   <= 32'd0;
            perf_tlb_walks   <= 32'd0;
            state            <= ST_RUN;
        end else begin
            perf_cycles <= perf_cycles + 32'd1;
            if (event_in || ext_irq || ext_fiq) event_reg <= 1'b1;

            // -----------------------------------------------------------------
            // LegSCU Hardware L1 D-Cache Coherency Snoop Invalidation!
            // -----------------------------------------------------------------
            if (scu_inv_all) begin
                for (int i = 0; i < DCACHE_LINES; i++) dcache_valid[i] <= 1'b0;
            end else if (snoop_valid && smp_coherent_en) begin
                logic [5:0]  sn_idx;
                logic [23:0] sn_tag;
                sn_idx = snoop_paddr[7:2];
                sn_tag = snoop_paddr[31:8];
                if (dcache_valid[sn_idx] && dcache_tag[sn_idx] == sn_tag) begin
                    dcache_valid[sn_idx] <= 1'b0;
                    perf_snoop_inv       <= perf_snoop_inv + 32'd1;
                end
            end

            if (!(dbus_req && !dbus_ready)) begin
                dbus_req <= 1'b0;
                dbus_we  <= 1'b0;

                case (state)
                    ST_RUN: begin
                        // 1. Asynchronous FIQ / IRQ Entry
                        if (fiq_pending_take) begin
                            spsr_fiq  <= pack_cpsr();
                            fiq_r[14] <= pc + 32'd4;
                            cpsr_mode <= MODE_FIQ;
                            cpsr_i    <= 1'b1;
                            cpsr_f    <= 1'b1;
                            cpsr_t    <= 1'b0;
                            cpsr_it   <= 8'h00;
                            excl_armed<= 1'b0;
                            pc        <= exc_vec_base() + 32'h0000_001C;
                        end else if (irq_pending_take) begin
                            spsr_irq  <= pack_cpsr();
                            irq_lr    <= pc + 32'd4;
                            cpsr_mode <= MODE_IRQ;
                            cpsr_i    <= 1'b1;
                            cpsr_t    <= 1'b0;
                            cpsr_it   <= 8'h00;
                            excl_armed<= 1'b0;
                            pc        <= exc_vec_base() + 32'h0000_0018;
                        end
                        // 2. Instruction MMU Miss -> Hardware Page Table Walk
                        else if (!immu_hit) begin
                            ptw_va        <= pc;
                            ptw_is_ifetch <= 1'b1;
                            ptw_is_write  <= 1'b0;
                            dbus_req      <= 1'b1;
                            dbus_we       <= 1'b0;
                            dbus_paddr    <= {cp15_ttbr0[31:14], pc[31:20], 2'b00};
                            perf_tlb_walks<= perf_tlb_walks + 32'd1;
                            state         <= ST_PTW_L1;
                        end
                        // 3. Instruction MMU Permission Fault -> Prefetch Abort
                        else if (immu_fault) begin
                            cp15_ifar <= pc;
                            cp15_ifsr <= 32'h0000_000D;
                            spsr_abt  <= pack_cpsr();
                            abt_lr    <= pc + 32'd4;
                            cpsr_mode <= MODE_ABT;
                            cpsr_i    <= 1'b1;
                            cpsr_t    <= 1'b0;
                            cpsr_it   <= 8'h00;
                            pc        <= exc_vec_base() + 32'h0000_000C;
                        end
                        // 4. Undefined / Quarantined Instruction Trap
                        else if (dec_uop.illegal || dec_uop.quarantined) begin
                            spsr_und  <= pack_cpsr();
                            und_lr    <= pc + (cpsr_t ? 32'd2 : 32'd4);
                            cpsr_mode <= MODE_UND;
                            cpsr_i    <= 1'b1;
                            cpsr_t    <= 1'b0;
                            cpsr_it   <= 8'h00;
                            pc        <= exc_vec_base() + 32'h0000_0004;
                        end
                        // 5. Data MMU Miss -> Hardware Page Table Walk
                        else if (need_dmmu && !dmmu_hit) begin
                            logic [31:0] miss_va;
                            miss_va       = (dec_uop.uclass == UOP_MULTI_MEM) ? multi_start_va_comb : ls_eff_va;
                            ptw_va        <= miss_va;
                            ptw_is_ifetch <= 1'b0;
                            ptw_is_write  <= is_mem_store || (dec_uop.uclass == UOP_MULTI_MEM && !dec_uop.sub_op[0]);
                            dbus_req      <= 1'b1;
                            dbus_we       <= 1'b0;
                            dbus_paddr    <= {cp15_ttbr0[31:14], miss_va[31:20], 2'b00};
                            perf_tlb_walks<= perf_tlb_walks + 32'd1;
                            state         <= ST_PTW_L1;
                        end
                        // 6. Data MMU Permission Fault -> Precise Data Abort
                        else if (need_dmmu && dmmu_fault) begin
                            logic [31:0] fault_va;
                            logic        fault_wr;
                            fault_va  = (dec_uop.uclass == UOP_MULTI_MEM) ? multi_start_va_comb : ls_eff_va;
                            fault_wr  = is_mem_store || (dec_uop.uclass == UOP_MULTI_MEM && !dec_uop.sub_op[0]);
                            cp15_dfar <= fault_va;
                            cp15_dfsr <= {20'd0, fault_wr, 7'd0, 4'hD}; // Permission Fault
                            spsr_abt  <= pack_cpsr();
                            abt_lr    <= pc + 32'd8;
                            cpsr_mode <= MODE_ABT;
                            cpsr_i    <= 1'b1;
                            cpsr_t    <= 1'b0;
                            cpsr_it   <= 8'h00;
                            pc        <= exc_vec_base() + 32'h0000_0010;
                        end
                        // 7. Normal Instruction Retirement
                        else begin
                            pc           <= pc + (cpsr_t ? (dec_uop.is_32bit ? 32'd4 : 32'd2) : 32'd4);
                            perf_instret <= perf_instret + 32'd1;

                            if (cpsr_t && it_is_active(cpsr_it) && dec_uop.uclass != UOP_IT)
                                cpsr_it <= it_advance(cpsr_it);

                            if (cond_pass) begin
                                case (dec_uop.uclass)
                                    UOP_IT: cpsr_it <= dec_uop.sysm;

                                    UOP_ALU, UOP_MOVT, UOP_MUL, UOP_MULL, UOP_DIV, UOP_BITFIELD, UOP_MISC: begin
                                        if (dec_uop.uclass == UOP_MULL) begin
                                            logic [63:0] m64;
                                            m64 = {alu_res_hi, alu_res};
                                            if (dec_uop.sub_op[0]) m64 = m64 + {read_gpr(dec_uop.ra),read_gpr(dec_uop.rd)};
                                            if (dec_uop.set_flags) begin
                                                cpsr_nzcv[3] <= m64[63];
                                                cpsr_nzcv[2] <= (m64 == 64'd0);
                                            end
                                            write_banked_gpr(dec_uop.rd, m64[31:0]);
                                            write_banked_gpr(dec_uop.ra, m64[63:32]);
                                        end else begin
                                            if (dec_uop.set_flags && !(dec_uop.rd_write && dec_uop.rd == 4'd15))
                                                cpsr_nzcv <= alu_nzcv;
                                            cpsr_q <= alu_q;
                                            if (dec_uop.rd_write) begin
                                                if (dec_uop.rd == 4'd15) begin
                                                    if (dec_uop.set_flags && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                                        // A32 Exception Return (e.g. SUBS PC, LR, #4 / MOVS PC, LR)
                                                        logic [31:0] sp_v;
                                                        sp_v = read_spsr(cpsr_mode);
                                                        restore_cpsr_from_spsr();
                                                        pc <= sp_v[5] ? {alu_res[31:1], 1'b0} : {alu_res[31:2], 2'b00};
                                                    end else begin
                                                        pc      <= cpsr_t ? {alu_res[31:1], 1'b0} : {alu_res[31:2], 2'b00};
                                                        cpsr_it <= 8'h00;
                                                    end
                                                end else begin
                                                    write_banked_gpr(dec_uop.rd, alu_res);
                                                end
                                            end
                                        end
                                    end

                                    UOP_BRANCH: begin
                                        if (!dec_uop.cbz_check ||
                                            (!dec_uop.cbz_nz && alu_rn == 32'd0) ||
                                            (dec_uop.cbz_nz && alu_rn != 32'd0)) begin
                                            if (dec_uop.branch_link) begin
                                                if (cpsr_t)
                                                    write_banked_gpr(4'd14, (pc + (dec_uop.is_32bit ? 32'd4 : 32'd2)) | 32'd1);
                                                else
                                                    write_banked_gpr(4'd14, pc + 32'd4);
                                            end
                                            if (!cpsr_t && dec_uop.sub_op == 4'd1) begin
                                                // A32 BLX #imm -> switch to Thumb!
                                                cpsr_t <= 1'b1;
                                                pc     <= (pc + 32'd8 + dec_uop.imm32) & 32'hFFFF_FFFE;
                                            end else if (cpsr_t) begin
                                                pc     <= (pc + 32'd4 + dec_uop.imm32) & 32'hFFFF_FFFE;
                                            end else begin
                                                pc     <= (pc + 32'd8 + dec_uop.imm32) & 32'hFFFF_FFFC;
                                            end
                                            cpsr_it <= 8'h00;
                                        end
                                    end

                                    UOP_BX: begin
                                        if (dec_uop.branch_link) begin
                                            if (cpsr_t)
                                                write_banked_gpr(4'd14, (pc + (dec_uop.is_32bit ? 32'd4 : 32'd2)) | 32'd1);
                                            else
                                                write_banked_gpr(4'd14, pc + 32'd4);
                                        end
                                        cpsr_t  <= alu_rm[0];
                                        pc      <= alu_rm[0] ? {alu_rm[31:1], 1'b0} : {alu_rm[31:2], 2'b00};
                                        cpsr_it <= 8'h00;
                                    end

                                    UOP_SVC_SMC: begin
                                        spsr_svc  <= pack_cpsr();
                                        svc_lr    <= pc + (cpsr_t ? (dec_uop.is_32bit ? 32'd4 : 32'd2) : 32'd4);
                                        cpsr_mode <= MODE_SVC;
                                        cpsr_i    <= 1'b1;
                                        cpsr_t    <= 1'b0;
                                        cpsr_it   <= 8'h00;
                                        excl_armed<= 1'b0;
                                        pc        <= exc_vec_base() + 32'h0000_0008;
                                    end

                                    UOP_LOAD: begin
                                        logic [31:0] raw_w, rval;
                                        logic [7:0]  rb;
                                        logic [15:0] rh;
                                        if (dec_uop.mem_wb && dec_uop.rn != dec_uop.rd)
                                            write_banked_gpr(dec_uop.rn, ls_wb_va);
                                        if (dec_uop.mem_excl) begin
                                            excl_armed      <= 1'b1;
                                            excl_addr_local <= dmmu_paddr[31:2];
                                            excl_access <= {dmmu_paddr[1:0],dec_uop.mem_size};
                                        end

                                        if (dc_hit && !dec_uop.mem_excl) begin
                                            raw_w            = dcache_data[dc_idx];
                                            perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                        end else begin
                                            raw_w = dbus_rdata;
                                            if (dbus_req && dbus_we && dbus_paddr[31:2] == dmmu_paddr[31:2]) begin
                                                for (int b = 0; b < 4; b++)
                                                    if (dbus_be[b]) raw_w[8*b +: 8] = dbus_wdata[8*b +: 8];
                                            end
                                            // Allocate into local L1 D-Cache if cacheable (unless peer snoop hits same line this cycle)
                                            if (dmmu_cache && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                dcache_valid[dc_idx] <= 1'b1;
                                                dcache_tag[dc_idx]   <= dc_tag;
                                                dcache_data[dc_idx]  <= raw_w;
                                            end
                                        end

                                        rb = (raw_w >> (dmmu_paddr[1:0] * 8)) & 8'hFF;
                                        rh = dmmu_paddr[1] ? raw_w[31:16] : raw_w[15:0];
                                        case (dec_uop.mem_size)
                                            2'b00: rval = dec_uop.mem_signed ? {{24{rb[7]}}, rb} : {24'd0, rb};
                                            2'b01: rval = dec_uop.mem_signed ? {{16{rh[15]}}, rh} : {16'd0, rh};
                                            default: rval = raw_w;
                                        endcase

                                        if (dec_uop.rd == 4'd15) begin
                                            if (dec_uop.mem_size == 2'b10) begin
                                                cpsr_t  <= rval[0];
                                                pc      <= rval[0] ? {rval[31:1], 1'b0} : {rval[31:2], 2'b00};
                                                cpsr_it <= 8'h00;
                                            end
                                        end else begin
                                            write_banked_gpr(dec_uop.rd, rval);
                                        end
                                    end

                                    UOP_STORE: begin
                                        logic [3:0]  wbe;
                                        logic [31:0] wdat;
                                        if (dec_uop.mem_wb)
                                            write_banked_gpr(dec_uop.rn, ls_wb_va);
                                        case (dec_uop.mem_size)
                                            2'b00:   begin wbe = (4'b0001 << dmmu_paddr[1:0]); wdat = {4{alu_ra[7:0]}}; end
                                            2'b01:   begin wbe = dmmu_paddr[1] ? 4'b1100 : 4'b0011; wdat = {2{alu_ra[15:0]}}; end
                                            default: begin wbe = 4'b1111; wdat = alu_ra; end
                                        endcase

                                        if (dec_uop.mem_excl) begin
                                            excl_armed <= 0;
                                            if (excl_armed && excl_addr_local == dmmu_paddr[31:2] && excl_strex_ok &&
                                                excl_access == {dmmu_paddr[1:0],dec_uop.mem_size}) begin
                                                write_banked_gpr(dec_uop.rd, 32'd0);
                                                dbus_req   <= 1'b1;
                                                dbus_we    <= 1'b1;
                                                dbus_be    <= wbe;
                                                dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                                dbus_wdata <= wdat;
                                                dcache_valid[dc_idx] <= 0;
                                            end else begin
                                                write_banked_gpr(dec_uop.rd, 32'd1);
                                            end
                                        end else begin
                                            dbus_req   <= 1'b1;
                                            dbus_we    <= 1'b1;
                                            dbus_be    <= wbe;
                                            dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                            dbus_wdata <= wdat;
                                            if (dc_hit) begin
                                                for (int b = 0; b < 4; b++)
                                                    if (wbe[b]) dcache_data[dc_idx][8*b +: 8] <= wdat[8*b +: 8];
                                            end
                                        end
                                    end

                                    UOP_MULTI_MEM: begin
                                        multi_fp <= dec_uop.sub_op[2];
                                        fp_left <= dec_uop.imm32[7:2];
                                        fp_reg <= dec_uop.vfp_vd;
                                        multi_mask    <= dec_uop.reglist;
                                        multi_is_load <= dec_uop.sub_op[0];
                                        multi_s_bit   <= dec_uop.sub_op[1];
                                        multi_rn      <= dec_uop.rn;
                                        multi_do_wb   <= dec_uop.mem_wb;
                                        multi_wb_val  <= multi_wb_va_comb;
                                        multi_pa      <= dmmu_paddr;
                                        state         <= ST_MULTI_STEP;
                                    end

                                    UOP_DUAL_MEM: begin
                                        logic [31:0] d_off;
                                        d_off        = dec_uop.mem_add ? (alu_rn + (dec_uop.use_imm ? dec_uop.imm32 : alu_rm))
                                                                       : (alu_rn - (dec_uop.use_imm ? dec_uop.imm32 : alu_rm));
                                        dual_pa      <= dmmu_paddr;
                                        dual_rt      <= dec_uop.rd;
                                        dual_rt2     <= dec_uop.ra;
                                        dual_is_load <= dec_uop.sub_op[0];
                                        dual_step    <= 1'b0;
                                        dual_wd0     <= read_gpr(dec_uop.rd);
                                        dual_wd1     <= read_gpr(dec_uop.ra);
                                        if (dec_uop.mem_wb) write_banked_gpr(dec_uop.rn, d_off);
                                        state        <= ST_DUAL_STEP;
                                    end

                                    UOP_CP15: begin
                                        if (dec_uop.cp_read) begin
                                            logic [31:0] cp_v;
                                            cp_v = 32'd0;
                                            if (dec_uop.cp_opc1 == 3'd4 && dec_uop.cp_crn == 4'd15) begin
                                                // MRC p15, 4, Rd, c15, c0, 0 -> ARM11 MPCore CBAR / PERIPHBASE!
                                                cp_v = PERIPHBASE;
                                            end else begin
                                                case ({dec_uop.cp_crn, dec_uop.cp_crm, dec_uop.cp_opc2})
                                                    {4'd0, 4'd0, 3'd0}: cp_v = 32'h4C0F_B024; // Radix-Max0 (ARM11 MPCore-Class) MIDR
                                                    {4'd0, 4'd0, 3'd1}: cp_v = 32'h8004_8004; // Cache Type
                                                    {4'd0, 4'd0, 3'd5}: cp_v = {1'b1, 21'd0, 2'(NUM_CORES-1), 6'd0, 2'(CORE_ID)}; // MPIDR
                                                    {4'd1, 4'd0, 3'd0}: cp_v = cp15_sctlr;
                                                    {4'd1, 4'd0, 3'd1}: cp_v = cp15_actlr;
                                                    {4'd2, 4'd0, 3'd0}: cp_v = cp15_ttbr0;
                                                    {4'd3, 4'd0, 3'd0}: cp_v = cp15_dacr;
                                                    {4'd5, 4'd0, 3'd0}: cp_v = cp15_dfsr;
                                                    {4'd5, 4'd0, 3'd1}: cp_v = cp15_ifsr;
                                                    {4'd6, 4'd0, 3'd0}: cp_v = cp15_dfar;
                                                    {4'd6, 4'd0, 3'd2}: cp_v = cp15_ifar;
                                                    {4'd12,4'd0, 3'd0}: cp_v = cp15_vbar;
                                                    {4'd13,4'd0, 3'd1}: cp_v = cp15_contextidr;
                                                    {4'd15,4'd0, 3'd0}: cp_v = PERIPHBASE;
                                                    default:            cp_v = 32'd0;
                                                endcase
                                            end
                                            write_banked_gpr(dec_uop.rd, cp_v);
                                        end else begin
                                            case (dec_uop.cp_crn)
                                                4'd1: if (dec_uop.cp_opc2 == 3'd0) cp15_sctlr <= alu_rn;
                                                      else if (dec_uop.cp_opc2 == 3'd1) cp15_actlr <= alu_rn;
                                                4'd2: if (dec_uop.cp_opc2 == 3'd0) cp15_ttbr0 <= alu_rn;
                                                4'd3: cp15_dacr <= alu_rn;
                                                4'd5: if (dec_uop.cp_opc2 == 3'd0) cp15_dfsr <= alu_rn;
                                                      else cp15_ifsr <= alu_rn;
                                                4'd6: if (dec_uop.cp_opc2 == 3'd0) cp15_dfar <= alu_rn;
                                                      else cp15_ifar <= alu_rn;
                                                4'd7: begin
                                                    // Cache maintenance & ARM11 CP15 barriers (c7,c10,4=DSB, c7,c10,5=DMB, c7,c5,4=ISB, c7,c6/c14=D$ inv)
                                                    if (dec_uop.cp_crm == 4'd6 || dec_uop.cp_crm == 4'd14 || dec_uop.cp_crm == 4'd7) begin
                                                        for (int i = 0; i < DCACHE_LINES; i++) dcache_valid[i] <= 1'b0;
                                                    end
                                                end
                                                4'd8: begin
                                                    // TLBIALL / TLBIMVA
                                                    for (int i = 0; i < TLB_ENTRIES; i++) tlb_valid[i] <= 1'b0;
                                                end
                                                4'd12: cp15_vbar       <= {alu_rn[31:5], 5'd0};
                                                4'd13: cp15_contextidr <= alu_rn;
                                                default: ;
                                            endcase
                                        end
                                    end

                                    UOP_SYS_PSR: begin
                                        if (dec_uop.sub_op == 4'd4) begin
                                            // A32 CPS / CPSID / CPSIE
                                            if (cpsr_mode != MODE_USR) begin
                                                if (dec_uop.imm32[19]) begin
                                                    if (dec_uop.imm32[7]) cpsr_i <= dec_uop.imm32[18];
                                                    if (dec_uop.imm32[6]) cpsr_f <= dec_uop.imm32[18];
                                                end
                                                if (dec_uop.imm32[17]) cpsr_mode <= arm_mode_e'(dec_uop.imm32[4:0]);
                                            end
                                        end else if (dec_uop.sub_op == 4'd5) begin
                                            if (cpsr_mode != MODE_USR) begin
                                                if (dec_uop.imm32[1]) cpsr_i <= dec_uop.imm32[4];
                                                if (dec_uop.imm32[0]) cpsr_f <= dec_uop.imm32[4];
                                            end
                                        end else if (dec_uop.sub_op[0] == 1'b0) begin
                                            // MRS
                                            write_banked_gpr(dec_uop.rd, dec_uop.sub_op[1] ? read_spsr(cpsr_mode) : pack_cpsr());
                                        end else begin
                                            // MSR CPSR/SPSR
                                            logic [31:0] mval;
                                            mval = dec_uop.use_imm ? dec_uop.imm32 : alu_rn;
                                            if (dec_uop.sub_op[1]) begin
                                                case (cpsr_mode)
                                                    MODE_FIQ: spsr_fiq <= mval;
                                                    MODE_IRQ: spsr_irq <= mval;
                                                    MODE_SVC: spsr_svc <= mval;
                                                    MODE_ABT: spsr_abt <= mval;
                                                    MODE_UND: spsr_und <= mval;
                                                    MODE_MON: spsr_mon <= mval;
                                                    default: ;
                                                endcase
                                            end else begin
                                                if (dec_uop.sysm[3]) {cpsr_nzcv, cpsr_q} <= mval[31:27];
                                                if (dec_uop.sysm[0] && cpsr_mode != MODE_USR) begin
                                                    cpsr_i    <= mval[7];
                                                    cpsr_f    <= mval[6];
                                                    cpsr_mode <= arm_mode_e'(mval[4:0]);
                                                end
                                            end
                                        end
                                    end

                                    UOP_VFP: if (ENABLE_VFP) begin
                                        if (dec_uop.vfp_op==VFP_NOP && dec_uop.sub_op == 4'd1) begin
                                            vfp_s[dec_uop.vfp_vd] <= int32_to_fp32(vfp_s[dec_uop.vfp_vm], dec_uop.is_signed);
                                        end else case (dec_uop.vfp_op)
                                            VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32:
                                                vfp_s[dec_uop.vfp_vd] <= vfp_res;
                                            VFP_ABS: vfp_s[dec_uop.vfp_vd] <= {1'b0,vfp_s[dec_uop.vfp_vm][30:0]};
                                            VFP_MSR: begin
                                                if (dec_uop.sub_op==8) fpexc <= alu_rn & 32'h40000000;
                                                else {fpscr_nzcv,fpscr_low} <= alu_rn;
                                            end
                                            VFP_MOV_S2S:
                                                vfp_s[dec_uop.vfp_vd] <= vfp_s[dec_uop.vfp_vm];
                                            VFP_MOV_G2S:
                                                vfp_s[dec_uop.vfp_vd] <= alu_rn;
                                            VFP_MOV_S2G:
                                                write_banked_gpr(dec_uop.rd, vfp_s[dec_uop.vfp_vn]);
                                            VFP_CMP_F32, VFP_CMPZ_F32:
                                                fpscr_nzcv <= vfp_nzcv_out;
                                            VFP_MRS: begin
                                                if (dec_uop.set_flags) cpsr_nzcv <= fpscr_nzcv;
                                                else write_banked_gpr(dec_uop.rd, dec_uop.sub_op==8 ? fpexc : {fpscr_nzcv,fpscr_low});
                                            end
                                            VFP_LDR_32: begin
                                                if (dc_hit) begin
                                                    vfp_s[dec_uop.vfp_vd] <= dcache_data[dc_idx];
                                                    perf_dcache_hits      <= perf_dcache_hits + 32'd1;
                                                end else begin
                                                    vfp_s[dec_uop.vfp_vd] <= dbus_rdata;
                                                end
                                            end
                                            VFP_STR_32: begin
                                                dbus_req   <= 1'b1;
                                                dbus_we    <= 1'b1;
                                                dbus_be    <= 4'b1111;
                                                dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                                dbus_wdata <= vfp_s[dec_uop.vfp_vd];
                                                if (dc_hit) dcache_data[dc_idx] <= vfp_s[dec_uop.vfp_vd];
                                            end
                                            default: ;
                                        endcase
                                    end

                                    UOP_BARRIER: begin
                                        if (dec_uop.sub_op == 4'd1) excl_armed <= 1'b0;
                                        if (dec_uop.sub_op == 4'd8 || dec_uop.sub_op == 4'd4) event_reg <= 1'b0;
                                    end

                                    default: ;
                                endcase
                            end
                        end
                    end

                    ST_MULTI_STEP: begin
                        if (multi_fp ? fp_left==0 : multi_mask==0) begin
                            if (multi_do_wb) write_banked_gpr(multi_rn, multi_wb_val);
                            state <= ST_RUN;
                        end else begin
                            logic [3:0] r;
                            r = lowest_bit16(multi_mask);
                            if (multi_fp) fp_left <= fp_left-1;
                            multi_mask <= multi_mask & ~(16'd1 << r);
                            multi_pa   <= multi_pa + 32'd4;
                            if (multi_is_load) begin
                                if (!multi_fp && multi_do_wb && (multi_mask == (16'd1 << r))) begin
                                    if (multi_rn != r) write_banked_gpr(multi_rn, multi_wb_val);
                                    multi_do_wb <= 1'b0;
                                end
                                multi_cur_reg <= r;
                                dbus_req      <= 1'b1;
                                dbus_we       <= 1'b0;
                                dbus_paddr    <= {multi_pa[31:2], 2'b00};
                                state         <= ST_MULTI_WAIT;
                            end else begin
                                logic [5:0] midx;
                                midx       = multi_pa[7:2];
                                dbus_req   <= 1'b1;
                                dbus_we    <= 1'b1;
                                dbus_be    <= 4'b1111;
                                dbus_paddr <= {multi_pa[31:2], 2'b00};
                                if (multi_fp) fp_reg <= fp_reg+1;
                                dbus_wdata <= multi_fp ? vfp_s[fp_reg] : read_gpr(r);
                                if (dcache_valid[midx] && dcache_tag[midx] == multi_pa[31:8])
                                    dcache_data[midx] <= multi_fp ? vfp_s[fp_reg] : read_gpr(r);
                            end
                        end
                    end

                    ST_MULTI_WAIT: begin
                        if (multi_fp) begin
                            vfp_s[fp_reg] <= dbus_rdata;
                            fp_reg <= fp_reg+1;
                            state <= ST_MULTI_STEP;
                        end else if (multi_cur_reg == 4'd15) begin
                            if (multi_s_bit && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                logic [31:0] sp_v;
                                sp_v = read_spsr(cpsr_mode);
                                restore_cpsr_from_spsr();
                                pc <= sp_v[5] ? {dbus_rdata[31:1], 1'b0} : {dbus_rdata[31:2], 2'b00};
                            end else begin
                                cpsr_t  <= dbus_rdata[0];
                                pc      <= dbus_rdata[0] ? {dbus_rdata[31:1], 1'b0} : {dbus_rdata[31:2], 2'b00};
                                cpsr_it <= 8'h00;
                            end
                            state <= ST_RUN;
                        end else begin
                            write_banked_gpr(multi_cur_reg, dbus_rdata);
                            state <= ST_MULTI_STEP;
                        end
                    end

                    ST_DUAL_STEP: begin
                        dbus_req   <= 1'b1;
                        dbus_paddr <= {dual_pa[31:2], 2'b00} + (dual_step ? 32'd4 : 32'd0);
                        if (dual_is_load) begin
                            dbus_we <= 1'b0;
                            state   <= ST_DUAL_WAIT;
                        end else begin
                            logic [31:0] cur_pa, cur_wd;
                            cur_pa     = {dual_pa[31:2], 2'b00} + (dual_step ? 32'd4 : 32'd0);
                            cur_wd     = dual_step ? dual_wd1 : dual_wd0;
                            dbus_we    <= 1'b1;
                            dbus_be    <= 4'b1111;
                            dbus_wdata <= cur_wd;
                            if (dcache_valid[cur_pa[7:2]] && dcache_tag[cur_pa[7:2]] == cur_pa[31:8])
                                dcache_data[cur_pa[7:2]] <= cur_wd;
                            dual_step  <= 1'b1;
                            if (dual_step) state <= ST_RUN;
                        end
                    end

                    ST_DUAL_WAIT: begin
                        write_banked_gpr(dual_step ? dual_rt2 : dual_rt, dbus_rdata);
                        dual_step <= 1'b1;
                        state     <= dual_step ? ST_RUN : ST_DUAL_STEP;
                    end

                    // Hardware 2-Level VMSAv6/v7 Page-Table Walker
                    ST_PTW_L1: begin
                        ptw_l1_desc <= dbus_rdata;
                        if (dbus_rdata[1:0] == 2'b10) begin
                            // 1MB Section Descriptor!
                            tlb_valid[tlb_repl_ptr]  <= 1'b1;
                            tlb_is_sec[tlb_repl_ptr] <= 1'b1;
                            tlb_vpn[tlb_repl_ptr]    <= {ptw_va[31:20], 8'd0};
                            tlb_ppn[tlb_repl_ptr]    <= {dbus_rdata[31:20], 8'd0};
                            tlb_ap[tlb_repl_ptr]     <= {dbus_rdata[15], dbus_rdata[11:10]};
                            tlb_c_bit[tlb_repl_ptr]  <= dbus_rdata[3];
                            tlb_asid[tlb_repl_ptr]   <= cp15_contextidr[7:0];
                            tlb_repl_ptr             <= tlb_repl_ptr + 3'd1;
                            state                    <= ST_RUN;
                        end else if (dbus_rdata[1:0] == 2'b01) begin
                            // L1 Coarse Page Table Pointer -> Walk L2 4KB Page Entry!
                            dbus_req   <= 1'b1;
                            dbus_we    <= 1'b0;
                            dbus_paddr <= {dbus_rdata[31:10], ptw_va[19:12], 2'b00};
                            state      <= ST_PTW_L2;
                        end else begin
                            // L1 Translation Fault
                            if (ptw_is_ifetch) begin
                                cp15_ifar <= ptw_va;
                                cp15_ifsr <= 32'h0000_0005;
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= pc + 32'd4;
                                cpsr_mode <= MODE_ABT; cpsr_i <= 1'b1; cpsr_t <= 1'b0;
                                pc        <= exc_vec_base() + 32'h0000_000C;
                            end else begin
                                cp15_dfar <= ptw_va;
                                cp15_dfsr <= {20'd0, ptw_is_write, 7'd0, 4'h5};
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= pc + 32'd8;
                                cpsr_mode <= MODE_ABT; cpsr_i <= 1'b1; cpsr_t <= 1'b0;
                                pc        <= exc_vec_base() + 32'h0000_0010;
                            end
                            state <= ST_RUN;
                        end
                    end

                    ST_PTW_L2: begin
                        if (dbus_rdata[1]) begin
                            // L2 4KB Small Page Descriptor!
                            tlb_valid[tlb_repl_ptr]  <= 1'b1;
                            tlb_is_sec[tlb_repl_ptr] <= 1'b0;
                            tlb_vpn[tlb_repl_ptr]    <= ptw_va[31:12];
                            tlb_ppn[tlb_repl_ptr]    <= dbus_rdata[31:12];
                            tlb_ap[tlb_repl_ptr]     <= {dbus_rdata[9], dbus_rdata[5:4]};
                            tlb_c_bit[tlb_repl_ptr]  <= dbus_rdata[3];
                            tlb_asid[tlb_repl_ptr]   <= cp15_contextidr[7:0];
                            tlb_repl_ptr             <= tlb_repl_ptr + 3'd1;
                            state                    <= ST_RUN;
                        end else begin
                            // L2 Page Translation Fault
                            cp15_dfar <= ptw_va;
                            cp15_dfsr <= {20'd0, ptw_is_write, 7'd0, 4'h7};
                            spsr_abt  <= pack_cpsr();
                            abt_lr    <= pc + 32'd8;
                            cpsr_mode <= MODE_ABT; cpsr_i <= 1'b1; cpsr_t <= 1'b0;
                            pc        <= exc_vec_base() + 32'h0000_0010;
                            state     <= ST_RUN;
                        end
                    end

                    default: state <= ST_RUN;
                endcase
            end
        end
    end

    assign dbg_pc = pc;

endmodule
