`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// max9_core.sv (Mainline ARMv7-A Linux-Capable Edition)
// Clean-Room Legv7Max 2-Wide Superscalar Out-of-Order Application Processor
//
// Full ARMv7-A Linux Kernel & User-Space Capabilities:
// - 2-Wide Superscalar Fetch/Decode/Tomasulo-Rename/8-Entry ROB/2-Wide Commit
// - Multi-Cycle Wait-State Handshake on I-Bus (ibus_req/ibus_ready) & D-Bus
//   (dbus_req/dbus_ready) for Zynq-7020 S_AXI_HP0 PS DDR3 + MMIO Peripherals
// - Complete VMSAv7 MMU + 8-Entry ASID-Tagged Unified TLB + 2-Level Hardware PTW:
//     * TTBR0 / TTBR1 split controlled by TTBCR.N (0..7) + PD0/PD1
//     * CONTEXTIDR 8-bit ASID + PTE nG (Non-Global) tag matching
//     * Precise Data Abort (DFSR/DFAR, WnR bit 11 for COW!) & Prefetch Abort (IFSR/IFAR)
// - Complete Linux CP15 System Control Register Set:
//     * MIDR, CTR, TCMTR, TLBTR, MPIDR, ID_PFR0/1, ID_MMFR0, CLIDR, CCSIDR, CSSELR
//     * SCTLR (M, A, C, Z, I, V high-vectors, TE), ACTLR, CPACR, SCR
//     * TTBR0, TTBR1, TTBCR, DACR, DFSR, IFSR, DFAR, IFAR
//     * VBAR (relocatable exception vectors), CONTEXTIDR, TPIDRURW, TPIDRURO, TPIDRPRW
//     * TLBIALL, TLBIMVA, TLBIASID, ICIALLU, ICIMVAU, DCCMVAC, DCCIMVAC, BPIALL
// - Complete A32 Exception & User-Return ISA:
//     * SRS (Store Return State to target mode SP), RFE (Return From Exception)
//     * LDM ^ / STM ^ (User-bank GPR save/restore & LDM {..,pc}^ exception return)
//     * CPS / CPSIE / CPSID, MRS / MSR, SVC / SMC, LDREX / STREX / CLREX
// - Lazy VFPv3-D16 Context Switching:
//     * CPACR[23:20] & FPEXC.EN[30] trap to MODE_UND + VMRS/VMSR + VLDM/VSTM
////////////////////////////////////////////////////////////////////////////////

module max9_core
    import legv7_pkg::*;
#(
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h1000_0000
)(
    input  logic        clk,
    input  logic        rst_n,

    // 64-bit Dual-Instruction Physical Fetch Bus (with wait-state handshake)
    output logic        ibus_req,
    output logic [31:0] ibus_paddr,
    input  logic        ibus_ready,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,

    // Physical Data & Hardware Page-Table Walker Bus (with wait-state handshake)
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
    input  logic        dbus_ready,
    input  logic [31:0] dbus_rdata,

    // External Interrupts
    input  logic        ext_irq,
    input  logic        ext_fiq,

    // Hardware Telemetry & Debug Readback
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_s0,
    output logic [31:0] dbg_s1,
    output logic [31:0] dbg_s2,
    output logic [31:0] dbg_dfsr,
    output logic [31:0] dbg_dfar,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_retires,
    output logic [31:0] perf_ooo_execs,
    output logic [31:0] perf_bp_hits,
    output logic [31:0] perf_tlb_walks
);

    // =========================================================================
    // 1. Committed Architectural State
    // =========================================================================
    logic [31:0] usr_r [0:14];
    logic [31:0] fiq_r8_14 [8:14];
    logic [31:0] svc_sp, svc_lr;
    logic [31:0] mon_sp, mon_lr;
    logic [31:0] irq_sp, irq_lr;
    logic [31:0] abt_sp, abt_lr;
    logic [31:0] und_sp, und_lr;
    logic [31:0] arch_pc;
    logic [31:0] fetch_pc;

    logic [3:0]  cpsr_nzcv;
    logic        cpsr_q;
    logic [7:0]  cpsr_it;
    logic        cpsr_a, cpsr_i, cpsr_f, cpsr_t;
    arm_mode_e   cpsr_mode;

    logic [31:0] spsr_fiq, spsr_irq, spsr_svc, spsr_mon, spsr_abt, spsr_und;

    // Full 32-Register VFPv3-D16 Single-Precision Bank (S0..S31 = D0..D15) + FPEXC
    logic [31:0] vfp_s [0:31];
    logic [3:0]  fpscr_nzcv;
    logic [27:0] fpscr_low;
    logic [31:0] vfp_fpexc; // Bit [30] = FPEXC.EN (Lazy VFP context switch enable!)

    logic        excl_armed;
    logic [31:2] excl_paddr;

    // Complete ARMv7-A Linux CP15 Registers
    logic [31:0] cp15_sctlr;
    logic [31:0] cp15_actlr;
    logic [31:0] cp15_cpacr;
    logic [31:0] cp15_scr;
    logic [31:0] cp15_csselr;
    logic [31:0] cp15_ttbr0;
    logic [31:0] cp15_ttbr1;
    logic [31:0] cp15_ttbcr;
    logic [31:0] cp15_dacr;
    logic [31:0] cp15_dfsr, cp15_ifsr;
    logic [31:0] cp15_dfar, cp15_ifar;
    logic [31:0] cp15_vbar;
    logic [31:0] cp15_contextidr;
    logic [31:0] cp15_tpidrurw;
    logic [31:0] cp15_tpidruro;
    logic [31:0] cp15_tpidrprw;

    function automatic logic [31:0] pack_cpsr();
        return {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 1'b0, cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
    endfunction

    function automatic logic [31:0] exc_vector(input logic [31:0] offset);
        logic [31:0] base;
        base = cp15_sctlr[13] ? 32'hFFFF_0000 : {cp15_vbar[31:5], 5'd0};
        return base + offset;
    endfunction

    function automatic logic is_mmio_pa(input logic [31:0] pa);
        return (pa[31:28] == 4'hF);
    endfunction

    function automatic logic vfp_cp10_allowed(input arm_mode_e m);
        case (cp15_cpacr[21:20])
            2'b00:   return 1'b0;
            2'b01:   return (m != MODE_USR);
            default: return 1'b1;
        endcase
    endfunction

    function automatic logic [31:0] read_spsr(input arm_mode_e m);
        case (m)
            MODE_FIQ: return spsr_fiq;
            MODE_IRQ: return spsr_irq;
            MODE_SVC: return spsr_svc;
            MODE_MON: return spsr_mon;
            MODE_ABT: return spsr_abt;
            MODE_UND: return spsr_und;
            default:  return pack_cpsr();
        endcase
    endfunction

    function automatic logic [31:0] read_banked_gpr(input logic [3:0] idx, input arm_mode_e m, input logic t_bit, input logic [31:0] cur_pc);
        if (idx == 4'd15)
            return cur_pc + (t_bit ? 32'd4 : 32'd8);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14)
            return fiq_r8_14[idx];
        if (idx == 4'd13) begin
            case (m)
                MODE_SVC: return svc_sp;
                MODE_MON: return mon_sp;
                MODE_IRQ: return irq_sp;
                MODE_ABT: return abt_sp;
                MODE_UND: return und_sp;
                default:  return usr_r[13];
            endcase
        end
        if (idx == 4'd14) begin
            case (m)
                MODE_SVC: return svc_lr;
                MODE_MON: return mon_lr;
                MODE_IRQ: return irq_lr;
                MODE_ABT: return abt_lr;
                MODE_UND: return und_lr;
                default:  return usr_r[14];
            endcase
        end
        return usr_r[idx];
    endfunction

    task automatic write_arch_gpr(input logic [3:0] idx, input arm_mode_e m, input logic [31:0] val);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) begin
            fiq_r8_14[idx] <= val;
        end else if (idx == 4'd13) begin
            case (m)
                MODE_SVC: svc_sp    <= val;
                MODE_MON: mon_sp    <= val;
                MODE_IRQ: irq_sp    <= val;
                MODE_ABT: abt_sp    <= val;
                MODE_UND: und_sp    <= val;
                default:  usr_r[13] <= val;
            endcase
        end else if (idx == 4'd14) begin
            case (m)
                MODE_SVC: svc_lr    <= val;
                MODE_MON: mon_lr    <= val;
                MODE_IRQ: irq_lr    <= val;
                MODE_ABT: abt_lr    <= val;
                MODE_UND: und_lr    <= val;
                default:  usr_r[14] <= val;
            endcase
        end else if (idx < 4'd15) begin
            usr_r[idx] <= val;
        end
    endtask

    task automatic apply_psr(input logic [31:0] rpsr);
        cpsr_nzcv <= rpsr[31:28];
        cpsr_q    <= rpsr[27];
        cpsr_it   <= {rpsr[15:10], rpsr[26:25]};
        cpsr_a    <= rpsr[8];
        cpsr_i    <= rpsr[7];
        cpsr_f    <= rpsr[6];
        cpsr_t    <= rpsr[5];
        cpsr_mode <= arm_mode_e'(rpsr[4:0]);
    endtask

    // =========================================================================
    // 2. Dual-Slot 1993 McFarling gshare Branch Predictor (32-Entry PHT + 8-Entry BTB)
    // =========================================================================
    logic [4:0]  bp_ghr;
    logic [1:0]  bp_pht [0:31];
    logic        bp_btb_valid  [0:7];
    logic [26:0] bp_btb_tag    [0:7];
    logic [31:0] bp_btb_target [0:7];

    // =========================================================================
    // 3. 8-Entry ASID-Tagged Unified TLB & Direct-Mapped 8-Line L1 I$ / D$
    // =========================================================================
    typedef struct packed {
        logic        valid;
        logic        is_section;
        logic        ng;         // Non-Global (1 = match ASID, 0 = Global kernel mapping)
        logic [7:0]  asid;
        logic [19:0] vpn;
        logic [19:0] ppn;
        logic [3:0]  domain;
        logic [2:0]  ap;
        logic        xn;
    } tlb_entry_t;

    tlb_entry_t  tlb [0:7];
    logic [2:0]  tlb_repl_ptr;

    logic        ic_valid [0:7];
    logic [26:0] ic_tag   [0:7];
    logic [31:0] ic_data0 [0:7];
    logic [31:0] ic_data1 [0:7];

    logic        dc_valid [0:7];
    logic [26:0] dc_tag   [0:7];
    logic [31:0] dc_data  [0:7];

    // VMSAv7 TTBR0 / TTBR1 Split Address Generator (ARMv7-A B3.5.4)
    function automatic logic ptw_uses_ttbr1(input logic [31:0] va);
        case (cp15_ttbcr[2:0])
            3'd0: return 1'b0;
            3'd1: return (va[31]    != 1'b0);
            3'd2: return (va[31:30] != 2'b00);
            3'd3: return (va[31:29] != 3'b000);
            3'd4: return (va[31:28] != 4'b0000);
            3'd5: return (va[31:27] != 5'b00000);
            3'd6: return (va[31:26] != 6'b000000);
            3'd7: return (va[31:25] != 7'b0000000);
        endcase
    endfunction

    function automatic logic [31:0] calc_l1_pte_pa(input logic [31:0] va);
        if (ptw_uses_ttbr1(va)) begin
            return {cp15_ttbr1[31:14], va[31:20], 2'b00};
        end else begin
            case (cp15_ttbcr[2:0])
                3'd0: return {cp15_ttbr0[31:14], va[31:20], 2'b00};
                3'd1: return {cp15_ttbr0[31:13], va[30:20], 2'b00};
                3'd2: return {cp15_ttbr0[31:12], va[29:20], 2'b00};
                3'd3: return {cp15_ttbr0[31:11], va[28:20], 2'b00};
                3'd4: return {cp15_ttbr0[31:10], va[27:20], 2'b00};
                3'd5: return {cp15_ttbr0[31:9],  va[26:20], 2'b00};
                3'd6: return {cp15_ttbr0[31:8],  va[25:20], 2'b00};
                3'd7: return {cp15_ttbr0[31:7],  va[24:20], 2'b00};
            endcase
        end
    endfunction

    function automatic logic ptw_pd_disabled(input logic [31:0] va);
        return ptw_uses_ttbr1(va) ? cp15_ttbcr[5] : cp15_ttbcr[4];
    endfunction

    // Combinational I-Fetch TLB Translation
    logic        if_tlb_hit, if_tlb_fault;
    logic [4:0]  if_fs;
    logic [3:0]  if_dom;
    logic [31:0] if_paddr;
    logic        if_ptw_fault;
    logic [4:0]  if_ptw_fs;

    always_comb begin
        logic [1:0] dom_ctrl;
        logic       perm_ok;
        logic       is_priv;
        is_priv      = (cpsr_mode != MODE_USR);
        if_tlb_hit   = 1'b0;
        if_tlb_fault = 1'b0;
        if_fs        = 5'd0;
        if_dom       = 4'd0;
        if_paddr     = fetch_pc;

        if (!cp15_sctlr[0]) begin
            if_tlb_hit = 1'b1;
            if_paddr   = fetch_pc;
        end else begin
            for (int i = 0; i < 8; i++) begin
                if (tlb[i].valid && (!tlb[i].ng || (tlb[i].asid == cp15_contextidr[7:0])) &&
                    ((tlb[i].is_section && tlb[i].vpn[19:8] == fetch_pc[31:20]) ||
                     (!tlb[i].is_section && tlb[i].vpn == fetch_pc[31:12]))) begin
                    if_tlb_hit = 1'b1;
                    if_dom     = tlb[i].domain;
                    if_paddr   = tlb[i].is_section ? {tlb[i].ppn[19:8], fetch_pc[19:0]} : {tlb[i].ppn, fetch_pc[11:0]};
                    dom_ctrl   = (cp15_dacr >> (tlb[i].domain * 2)) & 2'b11;
                    if (dom_ctrl == 2'b00 || dom_ctrl == 2'b10) begin
                        if_tlb_fault = 1'b1;
                        if_fs        = tlb[i].is_section ? 5'b01001 : 5'b01011;
                    end else if (dom_ctrl == 2'b01) begin
                        if (tlb[i].xn) begin
                            if_tlb_fault = 1'b1;
                            if_fs        = tlb[i].is_section ? 5'b01101 : 5'b01111;
                        end else begin
                            case (tlb[i].ap)
                                3'b000: perm_ok = 1'b0;
                                3'b001, 3'b101: perm_ok = is_priv;
                                default: perm_ok = 1'b1;
                            endcase
                            if (!perm_ok) begin
                                if_tlb_fault = 1'b1;
                                if_fs        = tlb[i].is_section ? 5'b01101 : 5'b01111;
                            end
                        end
                    end
                end
            end
        end
    end

    assign ibus_paddr = {if_paddr[31:2], 2'b00};

    logic        ic_hit, if_data_valid;
    logic [31:0] if_word0, if_word1;
    assign ic_hit        = cp15_sctlr[12] && !is_mmio_pa(if_paddr) &&
                           ic_valid[if_paddr[5:3]] && (ic_tag[if_paddr[5:3]] == {if_paddr[31:6], if_paddr[2]});
    assign if_data_valid = ic_hit || ibus_ready;
    assign if_word0      = ic_hit ? ic_data0[if_paddr[5:3]] : ibus_rdata0;
    assign if_word1      = ic_hit ? ic_data1[if_paddr[5:3]] : ibus_rdata1;

    // 2-Wide Frontend Instruction Alignment & Dual Decoders (Slot 0 & Slot 1)
    logic [15:0] t_hw0_s0, t_hw1_s0, t_hw0_s1, t_hw1_s1;
    always_comb begin
        if (!fetch_pc[1]) begin
            t_hw0_s0 = if_word0[15:0];
            t_hw1_s0 = if_word0[31:16];
            if (t_hw0_s0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) begin
                t_hw0_s1 = if_word1[15:0];
                t_hw1_s1 = if_word1[31:16];
            end else begin
                t_hw0_s1 = if_word0[31:16];
                t_hw1_s1 = if_word1[15:0];
            end
        end else begin
            t_hw0_s0 = if_word0[31:16];
            t_hw1_s0 = if_word1[15:0];
            t_hw0_s1 = if_word1[15:0];
            t_hw1_s1 = if_word1[31:16];
        end
    end

    leg_uop_t dec_a32_0, dec_a32_1, dec_t32_0, dec_t32_1;
    leg_uop_t fe_uop0, fe_uop1;
    logic [31:0] pc_slot1, pc_after_s1;
    logic        slot1_fetch_valid;

    legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) u_a32_0 (
        .instr(if_word0), .pc(fetch_pc), .cin(cpsr_nzcv[1]), .uop(dec_a32_0)
    );
    legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) u_a32_1 (
        .instr(if_word1), .pc(fetch_pc + 32'd4), .cin(cpsr_nzcv[1]), .uop(dec_a32_1)
    );
    legv7_t32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) u_t32_0 (
        .hw0(t_hw0_s0), .hw1(t_hw1_s0), .pc(fetch_pc), .it_state(cpsr_it), .cin(cpsr_nzcv[1]), .uop(dec_t32_0)
    );

    assign fe_uop0  = cpsr_t ? dec_t32_0 : dec_a32_0;
    assign pc_slot1 = fetch_pc + (cpsr_t ? (fe_uop0.is_32bit ? 32'd4 : 32'd2) : 32'd4);

    legv7_t32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) u_t32_1 (
        .hw0(t_hw0_s1), .hw1(t_hw1_s1), .pc(pc_slot1), .it_state(8'h00), .cin(cpsr_nzcv[1]), .uop(dec_t32_1)
    );

    assign fe_uop1           = cpsr_t ? dec_t32_1 : dec_a32_1;
    assign pc_after_s1       = pc_slot1 + (cpsr_t ? (fe_uop1.is_32bit ? 32'd4 : 32'd2) : 32'd4);
    assign slot1_fetch_valid = (pc_slot1[31:12] == fetch_pc[31:12]) &&
                               ((!cpsr_t) || (!fetch_pc[1]) || (!dec_t32_0.is_32bit && !dec_t32_1.is_32bit));

    // Dual-Slot gshare + 8-Entry Direct-Mapped BTB Prediction
    logic [4:0]  bp_idx0, bp_idx1;
    logic        bp_pred_taken0, bp_pred_taken1;
    logic [31:0] bp_pred_target0, bp_pred_target1;

    assign bp_idx0         = fetch_pc[6:2] ^ bp_ghr;
    assign bp_pred_taken0  = cp15_sctlr[11] && (fe_uop0.uclass == UOP_BRANCH) && !cpsr_t &&
                             bp_btb_valid[fetch_pc[4:2]] && (bp_btb_tag[fetch_pc[4:2]] == fetch_pc[31:5]) && bp_pht[bp_idx0][1];
    assign bp_pred_target0 = bp_btb_target[fetch_pc[4:2]];

    assign bp_idx1         = pc_slot1[6:2] ^ bp_ghr;
    assign bp_pred_taken1  = cp15_sctlr[11] && (fe_uop1.uclass == UOP_BRANCH) && !cpsr_t &&
                             bp_btb_valid[pc_slot1[4:2]] && (bp_btb_tag[pc_slot1[4:2]] == pc_slot1[31:5]) && bp_pht[bp_idx1][1];
    assign bp_pred_target1 = bp_btb_target[pc_slot1[4:2]];

    // =========================================================================
    // 4. 8-Entry Reorder Buffer (ROB) & Dual-Ported Register Alias Tables
    // =========================================================================
    typedef struct packed {
        logic         busy;
        logic         issued;
        logic         ready;
        leg_uop_t     uop;
        logic [31:0]  seq_pc;
        logic [31:0]  pred_pc;
        logic         rn_rdy;
        logic [2:0]   rn_tag;
        logic [31:0]  rn_val;
        logic         rm_rdy;   // GPR Rm (or VFP Vm when uclass == UOP_VFP)
        logic [2:0]   rm_tag;
        logic [31:0]  rm_val;
        logic         ra_rdy;   // GPR Ra (or VFP Vd when uclass == UOP_VFP)
        logic [2:0]   ra_tag;
        logic [31:0]  ra_val;
        logic         flg_rdy;
        logic [2:0]   flg_tag;
        logic [3:0]   flg_val;
        logic         vn_rdy;   // VFP Vn
        logic [2:0]   vn_tag;
        logic [31:0]  vn_val;
        logic         cond_pass;
        logic [31:0]  res_lo;   // GPR result or VFP result
        logic [31:0]  res_hi;
        logic [3:0]   res_nzcv;
        logic         res_q;
        logic         vfp_wr;
        logic [3:0]   res_fpscr_nzcv;
        logic         fpscr_wr;
        logic         is_ctrl_redirect;
        logic         spsr_restore;
        logic [31:0]  target_pc;
        logic         target_t;
        logic         fault;
    } rob_entry_t;

    rob_entry_t  rob [0:7];
    logic [2:0]  rob_head, rob_tail;
    logic [3:0]  rob_count;
    logic [31:0] lsu_fault_dfsr;
    logic [31:0] lsu_fault_dfar;
    logic [31:0] rfe_cpsr_latch;

    logic        rat_v     [0:14];
    logic [2:0]  rat_tag   [0:14];
    logic        vrat_v    [0:31];
    logic [2:0]  vrat_tag  [0:31];
    logic        frat_v;
    logic [2:0]  frat_tag;

    typedef struct packed {
        logic        valid;
        logic [2:0]  rob_idx;
        leg_uop_t    uop;
        logic        cond_pass;
        logic [31:0] res_lo;
        logic [31:0] res_hi;
        logic [3:0]  res_nzcv;
        logic        vfp_wr;
        logic [3:0]  res_fpscr;
        logic        fpscr_wr;
    } slow_pipe_t;

    slow_pipe_t mul_vfp_s1, mul_vfp_s2;

    logic vfp_hw_ready;
    assign vfp_hw_ready = vfp_cp10_allowed(cpsr_mode) && vfp_fpexc[30];

    // Dual Out-of-Order Fast Integer Pipes
    logic        fast0_valid, fast1_valid;
    logic [2:0]  fast0_idx,   fast1_idx;
    logic        fast0_ooo,   fast1_ooo;

    always_comb begin
        fast0_valid = 1'b0; fast0_idx = 3'd0; fast0_ooo = 1'b0;
        fast1_valid = 1'b0; fast1_idx = 3'd0; fast1_ooo = 1'b0;
        begin : scan_dual_fast
            logic saw_unready;
            saw_unready = 1'b0;
            for (int k = 0; k < 8; k++) begin
                logic [2:0] idx;
                idx = rob_head + k[2:0];
                if (k < rob_count && rob[idx].busy) begin
                    if (!rob[idx].ready) begin
                        if (!rob[idx].issued &&
                            rob[idx].rn_rdy && rob[idx].rm_rdy && rob[idx].ra_rdy && rob[idx].flg_rdy) begin
                            if (!fast0_valid &&
                                (rob[idx].uop.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_BX, UOP_NOP})) begin
                                fast0_valid = 1'b1;
                                fast0_idx   = idx;
                                fast0_ooo   = saw_unready;
                            end else if (fast0_valid && !fast1_valid &&
                                         (rob[idx].uop.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_NOP})) begin
                                fast1_valid = 1'b1;
                                fast1_idx   = idx;
                                fast1_ooo   = saw_unready;
                            end else begin
                                saw_unready = 1'b1;
                            end
                        end else begin
                            saw_unready = 1'b1;
                        end
                    end
                end
            end
        end
    end

    logic [31:0] fast0_res, fast0_hi, fast1_res, fast1_hi;
    logic [3:0]  fast0_nzcv, fast1_nzcv;
    logic        fast0_q,    fast1_q;

    legv7_alu_shifter #(.ENABLE_MUL(1'b0), .ENABLE_DIV(1'b0)) u_fast_alu0 (
        .uop(rob[fast0_idx].uop), .rn_val(rob[fast0_idx].rn_val), .rm_val(rob[fast0_idx].rm_val),
        .ra_val(rob[fast0_idx].ra_val), .nzcv_in(rob[fast0_idx].flg_val), .q_in(cpsr_q),
        .res_out(fast0_res), .res_hi_out(fast0_hi), .nzcv_out(fast0_nzcv), .q_out(fast0_q)
    );

    legv7_alu_shifter #(.ENABLE_MUL(1'b0), .ENABLE_DIV(1'b0)) u_fast_alu1 (
        .uop(rob[fast1_idx].uop), .rn_val(rob[fast1_idx].rn_val), .rm_val(rob[fast1_idx].rm_val),
        .ra_val(rob[fast1_idx].ra_val), .nzcv_in(rob[fast1_idx].flg_val), .q_in(cpsr_q),
        .res_out(fast1_res), .res_hi_out(fast1_hi), .nzcv_out(fast1_nzcv), .q_out(fast1_q)
    );

    // Pipe 2: 3-Cycle Pipelined MUL / VFPv3-D16 Selection
    logic       slow_sel_valid;
    logic [2:0] slow_sel_idx;
    always_comb begin
        slow_sel_valid = 1'b0;
        slow_sel_idx   = 3'd0;
        for (int k = 0; k < 8; k++) begin
            logic [2:0] idx;
            idx = rob_head + k[2:0];
            if (k < rob_count && rob[idx].busy && !rob[idx].ready && !rob[idx].issued) begin
                if ((rob[idx].uop.uclass inside {UOP_MUL, UOP_MULL, UOP_DIV}) &&
                    rob[idx].rn_rdy && rob[idx].rm_rdy && rob[idx].ra_rdy && rob[idx].flg_rdy && !slow_sel_valid) begin
                    slow_sel_valid = 1'b1;
                    slow_sel_idx   = idx;
                end else if (rob[idx].uop.uclass == UOP_VFP && vfp_hw_ready &&
                             !(rob[idx].uop.vfp_op inside {VFP_LDR_32, VFP_STR_32, VFP_MRS, VFP_MSR, VFP_MULTI}) &&
                             rob[idx].rn_rdy && rob[idx].vn_rdy && rob[idx].rm_rdy && rob[idx].ra_rdy && rob[idx].flg_rdy && !slow_sel_valid) begin
                    slow_sel_valid = 1'b1;
                    slow_sel_idx   = idx;
                end
            end
        end
    end

    logic [31:0] slow_mul_res, slow_mul_hi;
    logic [3:0]  slow_mul_nzcv;
    logic        slow_mul_q;
    legv7_alu_shifter #(.ENABLE_MUL(1'b1), .ENABLE_DIV(1'b1)) u_slow_mul (
        .uop(rob[slow_sel_idx].uop), .rn_val(rob[slow_sel_idx].rn_val), .rm_val(rob[slow_sel_idx].rm_val),
        .ra_val(rob[slow_sel_idx].ra_val), .nzcv_in(rob[slow_sel_idx].flg_val), .q_in(cpsr_q),
        .res_out(slow_mul_res), .res_hi_out(slow_mul_hi), .nzcv_out(slow_mul_nzcv), .q_out(slow_mul_q)
    );

    logic [31:0] vfp_res_out;
    logic [3:0]  vfp_nzcv_out;
    legv7_vfp_unit u_vfp (
        .op(rob[slow_sel_idx].uop.vfp_op), .vd_in(rob[slow_sel_idx].ra_val),
        .vn_in(rob[slow_sel_idx].vn_val),  .vm_in(rob[slow_sel_idx].rm_val),
        .fpscr_nzcv_in(fpscr_nzcv), .res_f32(vfp_res_out), .fpscr_nzcv_out(vfp_nzcv_out)
    );

    // =========================================================================
    // 5. Pipe 3: Wait-State-Capable LSU + 2-Level VMSAv7 Hardware PTW
    // =========================================================================
    typedef enum logic [3:0] {
        MEM_IDLE        = 4'd0,
        MEM_SINGLE_WAIT = 4'd1,
        MEM_PTW_L1      = 4'd2,
        MEM_PTW_L2      = 4'd3,
        MEM_MULTI_RUN   = 4'd4,
        MEM_MULTI_WAIT  = 4'd5
    } mem_fsm_e;

    typedef enum logic [2:0] {
        M_KIND_GPR  = 3'd0, // LDM / STM / LDM^ / STM^
        M_KIND_DUAL = 3'd1, // LDRD / STRD
        M_KIND_SRS  = 3'd2, // SRS
        M_KIND_RFE  = 3'd3, // RFE
        M_KIND_VFP  = 3'd4, // VLDM / VSTM / VPUSH / VPOP / VLDR.64 / VSTR.64
        M_KIND_TBB  = 3'd5  // TBB / TBH
    } multi_kind_e;

    mem_fsm_e    mem_state;
    multi_kind_e multi_kind;
    logic        ptw_for_ifetch;
    logic        ptw_return_multi;
    logic        ptw_is_store;
    logic [31:0] ptw_va;
    logic [3:0]  ptw_l1_domain;

    logic [31:0] lsu_pa_latch, lsu_wb_latch;
    logic        lsu_is_store_latch;

    logic [15:0] multi_mask;
    logic [31:0] multi_va, multi_wb_val;
    logic [3:0]  multi_cur_reg;
    logic [4:0]  multi_vfp_reg;
    logic [5:0]  multi_cnt;
    logic        multi_is_load, multi_do_wb, multi_user_bank, multi_s_bit;
    arm_mode_e   multi_target_mode;
    logic [31:0] rfe_pc_latch;

    // Effective Virtual Address for ROB Head Load/Store
    logic [31:0] head_ls_off, head_ls_wb, head_ls_va;
    always_comb begin
        if (rob[rob_head].uop.uclass == UOP_VFP) begin
            head_ls_off = rob[rob_head].uop.imm32;
            head_ls_wb  = rob[rob_head].uop.mem_add ? (rob[rob_head].rn_val + head_ls_off) : (rob[rob_head].rn_val - head_ls_off);
            head_ls_va  = head_ls_wb;
        end else begin
            if (rob[rob_head].uop.use_imm)
                head_ls_off = rob[rob_head].uop.imm32;
            else begin
                case (rob[rob_head].uop.sh_type)
                    2'b00: head_ls_off = rob[rob_head].rm_val << rob[rob_head].uop.sh_amt;
                    2'b01: head_ls_off = (rob[rob_head].uop.sh_amt == 5'd0) ? 32'd0 : (rob[rob_head].rm_val >> rob[rob_head].uop.sh_amt);
                    2'b10: head_ls_off = (rob[rob_head].uop.sh_amt == 5'd0) ? {32{rob[rob_head].rm_val[31]}} :
                                         $unsigned($signed(rob[rob_head].rm_val) >>> rob[rob_head].uop.sh_amt);
                    2'b11: head_ls_off = (rob[rob_head].uop.sh_amt == 5'd0) ? {cpsr_nzcv[1], rob[rob_head].rm_val[31:1]} :
                                         ((rob[rob_head].rm_val >> rob[rob_head].uop.sh_amt) |
                                          (rob[rob_head].rm_val << (6'd32 - {1'b0, rob[rob_head].uop.sh_amt})));
                endcase
            end
            head_ls_wb = rob[rob_head].uop.mem_add ? (rob[rob_head].rn_val + head_ls_off) : (rob[rob_head].rn_val - head_ls_off);
            head_ls_va = rob[rob_head].uop.mem_pre ? head_ls_wb : rob[rob_head].rn_val;
        end
    end

    // Shared Combinational D-TLB Lookup (serves both MEM_IDLE single mem and MEM_MULTI_RUN!)
    logic [31:0] d_lookup_va;
    logic        d_lookup_is_store;
    logic        d_tlb_hit, d_tlb_fault;
    logic [4:0]  d_tlb_fs;
    logic [3:0]  d_tlb_dom;
    logic [31:0] d_tlb_pa;
    logic        head_is_store;

    assign head_is_store     = (rob[rob_head].uop.uclass == UOP_STORE) ||
                               (rob[rob_head].uop.uclass == UOP_VFP && rob[rob_head].uop.vfp_op == VFP_STR_32);
    assign d_lookup_va       = (mem_state == MEM_MULTI_RUN) ? multi_va : head_ls_va;
    assign d_lookup_is_store = (mem_state == MEM_MULTI_RUN) ? ~multi_is_load : head_is_store;

    always_comb begin
        logic [1:0] dom_ctrl;
        logic       perm_ok;
        logic       is_priv;
        is_priv     = (cpsr_mode != MODE_USR);
        d_tlb_hit   = 1'b0;
        d_tlb_fault = 1'b0;
        d_tlb_fs    = 5'd0;
        d_tlb_dom   = 4'd0;
        d_tlb_pa    = d_lookup_va;

        if (!cp15_sctlr[0]) begin
            d_tlb_hit = 1'b1;
            d_tlb_pa  = d_lookup_va;
        end else begin
            for (int i = 0; i < 8; i++) begin
                if (tlb[i].valid && (!tlb[i].ng || (tlb[i].asid == cp15_contextidr[7:0])) &&
                    ((tlb[i].is_section && tlb[i].vpn[19:8] == d_lookup_va[31:20]) ||
                     (!tlb[i].is_section && tlb[i].vpn == d_lookup_va[31:12]))) begin
                    d_tlb_hit = 1'b1;
                    d_tlb_dom = tlb[i].domain;
                    d_tlb_pa  = tlb[i].is_section ? {tlb[i].ppn[19:8], d_lookup_va[19:0]} : {tlb[i].ppn, d_lookup_va[11:0]};
                    dom_ctrl  = (cp15_dacr >> (tlb[i].domain * 2)) & 2'b11;
                    if (dom_ctrl == 2'b00 || dom_ctrl == 2'b10) begin
                        d_tlb_fault = 1'b1;
                        d_tlb_fs    = tlb[i].is_section ? 5'b01001 : 5'b01011;
                    end else if (dom_ctrl == 2'b01) begin
                        case (tlb[i].ap)
                            3'b000: perm_ok = 1'b0;
                            3'b001: perm_ok = is_priv;
                            3'b010: perm_ok = is_priv ? 1'b1 : ~d_lookup_is_store;
                            3'b011: perm_ok = 1'b1;
                            3'b101: perm_ok = is_priv & ~d_lookup_is_store;
                            3'b110, 3'b111: perm_ok = ~d_lookup_is_store;
                            default: perm_ok = 1'b0;
                        endcase
                        if (!perm_ok) begin
                            d_tlb_fault = 1'b1;
                            d_tlb_fs    = tlb[i].is_section ? 5'b01101 : 5'b01111;
                        end
                    end
                end
            end
        end
    end

    assign dbus_rpaddr = (mem_state == MEM_IDLE) ? {d_tlb_pa[31:2], 2'b00} : dbus_paddr;

    logic irq_pending;
    assign irq_pending = (ext_fiq && !cpsr_f) || (ext_irq && !cpsr_i);

    assign ibus_req = rst_n && !irq_pending && if_tlb_hit && !if_tlb_fault && !if_ptw_fault &&
                      !ic_hit && (mem_state == MEM_IDLE) && (rob_count < 4'd7);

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

    function automatic logic is_serializing(input leg_uop_t u, input logic vfp_ok);
        return u.illegal || u.quarantined || u.mem_wb ||
               (u.uclass inside {UOP_MULTI_MEM, UOP_DUAL_MEM, UOP_SRS_RFE, UOP_TBB, UOP_CP15, UOP_SYS_PSR, UOP_SVC_SMC, UOP_IT, UOP_BARRIER}) ||
               (u.uclass == UOP_VFP && (!vfp_ok || (u.vfp_op inside {VFP_MRS, VFP_MSR, VFP_MULTI}))) ||
               (u.rd_write && u.rd == 4'd15);
    endfunction

    function automatic logic u_writes_gpr(input leg_uop_t u, input logic [3:0] r);
        return (r < 4'd15) &&
               ((u.rd_write && u.rd == r) ||
                (u.uclass == UOP_MULL && u.ra == r) ||
                (u.branch_link && r == 4'd14));
    endfunction

    function automatic logic u_writes_vfp(input leg_uop_t u, input logic [4:0] vr);
        return (u.uclass == UOP_VFP) &&
               (u.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S, VFP_MOV_G2S, VFP_LDR_32}) &&
               (u.vfp_vd == vr);
    endfunction

    task automatic flush_ooo_pipeline(input logic [31:0] new_pc);
        for (int i = 0; i < 8;  i++) rob[i].busy <= 1'b0;
        for (int i = 0; i < 15; i++) rat_v[i]    <= 1'b0;
        for (int i = 0; i < 32; i++) vrat_v[i]   <= 1'b0;
        frat_v       <= 1'b0;
        rob_head     <= 3'd0;
        rob_tail     <= 3'd0;
        rob_count    <= 4'd0;
        mul_vfp_s1   <= '0;
        mul_vfp_s2   <= '0;
        mem_state    <= MEM_IDLE;
        dbus_req     <= 1'b0;
        dbus_we      <= 1'b0;
        if_ptw_fault <= 1'b0;
        fetch_pc     <= new_pc;
        arch_pc      <= new_pc;
    endtask

    // =========================================================================
    // 6. Main 2-Wide Superscalar Out-of-Order Sequential Pipeline
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 15; i++) begin usr_r[i] <= 32'd0; rat_v[i] <= 1'b0; rat_tag[i] <= 3'd0; end
            for (int i = 8; i < 15; i++) fiq_r8_14[i] <= 32'd0;
            for (int i = 0; i < 32; i++) begin vfp_s[i] <= 32'd0; vrat_v[i] <= 1'b0; vrat_tag[i] <= 3'd0; end
            for (int i = 0; i < 8;  i++) begin
                rob[i] <= '0; tlb[i] <= '0;
                bp_btb_valid[i] <= 1'b0; bp_btb_tag[i] <= 27'd0; bp_btb_target[i] <= 32'd0;
                ic_valid[i]     <= 1'b0; ic_tag[i]     <= 27'd0; ic_data0[i] <= 32'd0; ic_data1[i] <= 32'd0;
                dc_valid[i]     <= 1'b0; dc_tag[i]     <= 27'd0; dc_data[i]  <= 32'd0;
            end
            for (int i = 0; i < 32; i++) bp_pht[i] <= 2'b10;
            bp_ghr          <= 5'd0;
            tlb_repl_ptr    <= 3'd0;
            svc_sp <= 32'd0; svc_lr <= 32'd0;
            mon_sp <= 32'd0; mon_lr <= 32'd0;
            irq_sp <= 32'd0; irq_lr <= 32'd0;
            abt_sp <= 32'd0; abt_lr <= 32'd0;
            und_sp <= 32'd0; und_lr <= 32'd0;
            arch_pc   <= RESET_PC;
            fetch_pc  <= RESET_PC;
            cpsr_nzcv <= 4'b0000; cpsr_q <= 1'b0; cpsr_it <= 8'h00;
            cpsr_a    <= 1'b1;    cpsr_i <= 1'b1; cpsr_f  <= 1'b1; cpsr_t <= 1'b0;
            cpsr_mode <= MODE_SVC;
            spsr_fiq  <= 32'd0; spsr_irq <= 32'd0; spsr_svc <= 32'd0;
            spsr_mon  <= 32'd0; spsr_abt <= 32'd0; spsr_und <= 32'd0;
            fpscr_nzcv <= 4'b0000; fpscr_low <= 28'd0;
            vfp_fpexc  <= 32'h0000_0000; // FPEXC.EN = 0 on reset (lazy FPU trap armed!)
            excl_armed <= 1'b0; excl_paddr <= 30'd0;
            cp15_sctlr      <= 32'h00C5_0878; // ARMv7-A architectural SCTLR reset (Z=1 BP on, M=0, C=0, I=0, V=0)
            cp15_actlr      <= 32'h0000_0040; // SMP=1 coherent
            cp15_cpacr      <= 32'h0000_0000; // CP10/11 disabled until kernel enables
            cp15_scr        <= 32'd0;
            cp15_csselr     <= 32'd0;
            cp15_ttbr0      <= 32'd0;
            cp15_ttbr1      <= 32'd0;
            cp15_ttbcr      <= 32'd0;
            cp15_dacr       <= 32'd0;
            cp15_dfsr       <= 32'd0; cp15_ifsr <= 32'd0;
            cp15_dfar       <= 32'd0; cp15_ifar <= 32'd0;
            cp15_vbar       <= RESET_PC;
            cp15_contextidr <= 32'd0;
            cp15_tpidrurw   <= 32'd0;
            cp15_tpidruro   <= 32'd0;
            cp15_tpidrprw   <= 32'd0;
            lsu_fault_dfsr  <= 32'd0;
            lsu_fault_dfar  <= 32'd0;
            rfe_cpsr_latch  <= 32'd0;
            rfe_pc_latch    <= 32'd0;
            if_ptw_fault    <= 1'b0;
            if_ptw_fs       <= 5'd0;
            frat_v          <= 1'b0; frat_tag <= 3'd0;
            rob_head        <= 3'd0; rob_tail <= 3'd0; rob_count <= 4'd0;
            mul_vfp_s1      <= '0;   mul_vfp_s2 <= '0;
            mem_state       <= MEM_IDLE;
            multi_kind      <= M_KIND_GPR;
            ptw_for_ifetch  <= 1'b0; ptw_return_multi <= 1'b0; ptw_is_store <= 1'b0;
            ptw_va          <= 32'd0; ptw_l1_domain <= 4'd0;
            lsu_pa_latch    <= 32'd0; lsu_wb_latch  <= 32'd0; lsu_is_store_latch <= 1'b0;
            multi_mask      <= 16'd0; multi_va <= 32'd0; multi_wb_val <= 32'd0;
            multi_cur_reg   <= 4'd0;  multi_vfp_reg <= 5'd0; multi_cnt <= 6'd0;
            multi_is_load   <= 1'b0;  multi_do_wb <= 1'b0; multi_user_bank <= 1'b0; multi_s_bit <= 1'b0;
            multi_target_mode <= MODE_SVC;
            dbus_req        <= 1'b0; dbus_we <= 1'b0; dbus_be <= 4'b0000;
            dbus_paddr      <= 32'd0; dbus_wdata <= 32'd0;
            perf_cycles       <= 32'd0;
            perf_instret      <= 32'd0;
            perf_dual_retires <= 32'd0;
            perf_ooo_execs    <= 32'd0;
            perf_bp_hits      <= 32'd0;
            perf_tlb_walks    <= 32'd0;
        end else begin
            logic       pipeline_flushed;
            logic [1:0] num_dispatched;
            logic [1:0] num_retired;

            logic        cdb0_v, cdb0_flg_v;
            logic [2:0]  cdb0_tag;
            logic [31:0] cdb0_val;
            logic [3:0]  cdb0_flg;

            logic        cdb1_v, cdb1_flg_v;
            logic [2:0]  cdb1_tag;
            logic [31:0] cdb1_val;
            logic [3:0]  cdb1_flg;

            logic        cdb2_v, cdb2_flg_v, cdb2_vfp_v;
            logic [2:0]  cdb2_tag;
            logic [31:0] cdb2_val;
            logic [3:0]  cdb2_flg;

            logic        cdb3_v, cdb3_vfp_v;
            logic [2:0]  cdb3_tag;
            logic [31:0] cdb3_val;

            perf_cycles      <= perf_cycles + 32'd1;
            pipeline_flushed = 1'b0;
            num_dispatched   = 2'd0;
            num_retired      = 2'd0;

            cdb0_v = 1'b0; cdb0_flg_v = 1'b0; cdb0_tag = fast0_idx; cdb0_val = 32'd0; cdb0_flg = 4'd0;
            cdb1_v = 1'b0; cdb1_flg_v = 1'b0; cdb1_tag = fast1_idx; cdb1_val = 32'd0; cdb1_flg = 4'd0;
            cdb2_v = 1'b0; cdb2_flg_v = 1'b0; cdb2_vfp_v = 1'b0; cdb2_tag = mul_vfp_s2.rob_idx;
            cdb2_val = 32'd0; cdb2_flg = 4'd0;
            cdb3_v = 1'b0; cdb3_vfp_v = 1'b0; cdb3_tag = rob_head; cdb3_val = 32'd0;

            // -----------------------------------------------------------------
            // Stage A: External Interrupts & Prefetch Abort (when ROB drained)
            // -----------------------------------------------------------------
            if ((ext_fiq && !cpsr_f) && rob_count == 4'd0 && mem_state == MEM_IDLE) begin
                spsr_fiq <= pack_cpsr(); fiq_r8_14[14] <= arch_pc + 32'd4;
                cpsr_mode <= MODE_FIQ; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_f <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                excl_armed <= 1'b0;
                flush_ooo_pipeline(exc_vector(32'h0000_001C));
                pipeline_flushed = 1'b1;
            end else if ((ext_irq && !cpsr_i) && rob_count == 4'd0 && mem_state == MEM_IDLE) begin
                spsr_irq <= pack_cpsr(); irq_lr <= arch_pc + 32'd4;
                cpsr_mode <= MODE_IRQ; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                excl_armed <= 1'b0;
                flush_ooo_pipeline(exc_vector(32'h0000_0018));
                pipeline_flushed = 1'b1;
            end else if ((if_ptw_fault || (if_tlb_hit && if_tlb_fault)) && rob_count == 4'd0 && mem_state == MEM_IDLE) begin
                logic [4:0] pfs;
                pfs = if_ptw_fault ? if_ptw_fs : if_fs;
                cp15_ifsr <= {21'd0, pfs[4], 6'd0, pfs[3:0]};
                cp15_ifar <= fetch_pc;
                spsr_abt  <= pack_cpsr(); abt_lr <= fetch_pc + 32'd4;
                cpsr_mode <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                excl_armed <= 1'b0;
                flush_ooo_pipeline(exc_vector(32'h0000_000C));
                pipeline_flushed = 1'b1;
            end

            // -----------------------------------------------------------------
            // Stage B0: Fast Integer Pipe 0 (CDB0)
            // -----------------------------------------------------------------
            if (!pipeline_flushed && fast0_valid) begin
                logic cpass;
                cpass = eval_cond(rob[fast0_idx].uop.cond, rob[fast0_idx].flg_val);
                rob[fast0_idx].issued    <= 1'b1;
                rob[fast0_idx].ready     <= 1'b1;
                rob[fast0_idx].cond_pass <= cpass;

                if (rob[fast0_idx].uop.uclass == UOP_BRANCH) begin
                    logic take_br;
                    take_br = cpass && (!rob[fast0_idx].uop.cbz_check ||
                              (!rob[fast0_idx].uop.cbz_nz && rob[fast0_idx].rn_val == 32'd0) ||
                              (rob[fast0_idx].uop.cbz_nz && rob[fast0_idx].rn_val != 32'd0));
                    if (take_br) begin
                        rob[fast0_idx].is_ctrl_redirect <= 1'b1;
                        rob[fast0_idx].target_t         <= (rob[fast0_idx].uop.sub_op == 4'd1) ? 1'b1 : cpsr_t;
                        rob[fast0_idx].target_pc        <= (rob[fast0_idx].uop.pc + (cpsr_t ? 32'd4 : 32'd8) + rob[fast0_idx].uop.imm32) &
                                                           (((rob[fast0_idx].uop.sub_op == 4'd1) || cpsr_t) ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                        rob[fast0_idx].res_lo           <= cpsr_t ? (rob[fast0_idx].seq_pc | 32'd1) : rob[fast0_idx].seq_pc;
                    end else begin
                        rob[fast0_idx].is_ctrl_redirect <= 1'b0;
                        rob[fast0_idx].target_t         <= cpsr_t;
                        rob[fast0_idx].target_pc        <= rob[fast0_idx].seq_pc;
                    end
                end else if (rob[fast0_idx].uop.uclass == UOP_BX) begin
                    if (cpass) begin
                        rob[fast0_idx].is_ctrl_redirect <= 1'b1;
                        rob[fast0_idx].target_t         <= rob[fast0_idx].rm_val[0];
                        rob[fast0_idx].target_pc        <= rob[fast0_idx].rm_val[0] ?
                                                           {rob[fast0_idx].rm_val[31:1], 1'b0} :
                                                           {rob[fast0_idx].rm_val[31:2], 2'b00};
                        rob[fast0_idx].res_lo           <= cpsr_t ? (rob[fast0_idx].seq_pc | 32'd1) : rob[fast0_idx].seq_pc;
                    end else begin
                        rob[fast0_idx].target_t  <= cpsr_t;
                        rob[fast0_idx].target_pc <= rob[fast0_idx].seq_pc;
                    end
                end else begin
                    cdb0_val = cpass ? fast0_res : rob[fast0_idx].ra_val;
                    cdb0_flg = cpass ? fast0_nzcv : rob[fast0_idx].flg_val;
                    rob[fast0_idx].res_lo   <= cdb0_val;
                    rob[fast0_idx].res_nzcv <= cdb0_flg;
                    rob[fast0_idx].res_q    <= cpass ? fast0_q : cpsr_q;
                    cdb0_v     = rob[fast0_idx].uop.rd_write;
                    cdb0_flg_v = rob[fast0_idx].uop.set_flags;
                end
            end

            // -----------------------------------------------------------------
            // Stage B1: Fast Integer Pipe 1 (CDB1)
            // -----------------------------------------------------------------
            if (!pipeline_flushed && fast1_valid) begin
                logic cpass1;
                cpass1 = eval_cond(rob[fast1_idx].uop.cond, rob[fast1_idx].flg_val);
                rob[fast1_idx].issued    <= 1'b1;
                rob[fast1_idx].ready     <= 1'b1;
                rob[fast1_idx].cond_pass <= cpass1;

                if (rob[fast1_idx].uop.uclass == UOP_BRANCH) begin
                    logic take_br1;
                    take_br1 = cpass1 && (!rob[fast1_idx].uop.cbz_check ||
                               (!rob[fast1_idx].uop.cbz_nz && rob[fast1_idx].rn_val == 32'd0) ||
                               (rob[fast1_idx].uop.cbz_nz && rob[fast1_idx].rn_val != 32'd0));
                    if (take_br1) begin
                        rob[fast1_idx].is_ctrl_redirect <= 1'b1;
                        rob[fast1_idx].target_t         <= (rob[fast1_idx].uop.sub_op == 4'd1) ? 1'b1 : cpsr_t;
                        rob[fast1_idx].target_pc        <= (rob[fast1_idx].uop.pc + (cpsr_t ? 32'd4 : 32'd8) + rob[fast1_idx].uop.imm32) &
                                                           (((rob[fast1_idx].uop.sub_op == 4'd1) || cpsr_t) ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                        rob[fast1_idx].res_lo           <= cpsr_t ? (rob[fast1_idx].seq_pc | 32'd1) : rob[fast1_idx].seq_pc;
                    end else begin
                        rob[fast1_idx].is_ctrl_redirect <= 1'b0;
                        rob[fast1_idx].target_t         <= cpsr_t;
                        rob[fast1_idx].target_pc        <= rob[fast1_idx].seq_pc;
                    end
                end else begin
                    cdb1_val = cpass1 ? fast1_res : rob[fast1_idx].ra_val;
                    cdb1_flg = cpass1 ? fast1_nzcv : rob[fast1_idx].flg_val;
                    rob[fast1_idx].res_lo   <= cdb1_val;
                    rob[fast1_idx].res_nzcv <= cdb1_flg;
                    rob[fast1_idx].res_q    <= cpass1 ? fast1_q : cpsr_q;
                    cdb1_v     = rob[fast1_idx].uop.rd_write;
                    cdb1_flg_v = rob[fast1_idx].uop.set_flags;
                end
            end

            if (!pipeline_flushed) begin
                perf_ooo_execs <= perf_ooo_execs +
                                  ((fast0_valid && fast0_ooo) ? 32'd1 : 32'd0) +
                                  ((fast1_valid && fast1_ooo) ? 32'd1 : 32'd0);
            end

            // -----------------------------------------------------------------
            // Stage C: 3-Cycle Pipelined MUL / VFPv3-D16 (CDB2)
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                if (mul_vfp_s2.valid) begin
                    rob[mul_vfp_s2.rob_idx].ready          <= 1'b1;
                    rob[mul_vfp_s2.rob_idx].cond_pass      <= mul_vfp_s2.cond_pass;
                    rob[mul_vfp_s2.rob_idx].res_lo         <= mul_vfp_s2.res_lo;
                    rob[mul_vfp_s2.rob_idx].res_hi         <= mul_vfp_s2.res_hi;
                    rob[mul_vfp_s2.rob_idx].res_nzcv       <= mul_vfp_s2.res_nzcv;
                    rob[mul_vfp_s2.rob_idx].vfp_wr         <= mul_vfp_s2.vfp_wr;
                    rob[mul_vfp_s2.rob_idx].res_fpscr_nzcv <= mul_vfp_s2.res_fpscr;
                    rob[mul_vfp_s2.rob_idx].fpscr_wr       <= mul_vfp_s2.fpscr_wr;

                    cdb2_v     = mul_vfp_s2.uop.rd_write;
                    cdb2_val   = mul_vfp_s2.res_lo;
                    cdb2_flg_v = mul_vfp_s2.uop.set_flags;
                    cdb2_flg   = mul_vfp_s2.res_nzcv;
                    cdb2_vfp_v = mul_vfp_s2.vfp_wr;
                end

                mul_vfp_s2 <= mul_vfp_s1;

                if (slow_sel_valid) begin
                    logic scpass;
                    scpass = eval_cond(rob[slow_sel_idx].uop.cond, rob[slow_sel_idx].flg_val);
                    rob[slow_sel_idx].issued <= 1'b1;
                    mul_vfp_s1.valid     <= 1'b1;
                    mul_vfp_s1.rob_idx   <= slow_sel_idx;
                    mul_vfp_s1.uop       <= rob[slow_sel_idx].uop;
                    mul_vfp_s1.cond_pass <= scpass;
                    mul_vfp_s1.vfp_wr    <= 1'b0;
                    mul_vfp_s1.fpscr_wr  <= 1'b0;
                    mul_vfp_s1.res_lo    <= slow_mul_res;
                    mul_vfp_s1.res_hi    <= slow_mul_hi;
                    mul_vfp_s1.res_nzcv  <= scpass ? slow_mul_nzcv : rob[slow_sel_idx].flg_val;
                    mul_vfp_s1.res_fpscr <= vfp_nzcv_out;

                    if (rob[slow_sel_idx].uop.uclass == UOP_VFP) begin
                        case (rob[slow_sel_idx].uop.vfp_op)
                            VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S: begin
                                mul_vfp_s1.vfp_wr <= scpass;
                                mul_vfp_s1.res_lo <= vfp_res_out;
                            end
                            VFP_MOV_G2S: begin
                                mul_vfp_s1.vfp_wr <= scpass;
                                mul_vfp_s1.res_lo <= rob[slow_sel_idx].rn_val;
                            end
                            VFP_MOV_S2G: mul_vfp_s1.res_lo <= rob[slow_sel_idx].vn_val;
                            VFP_CMP_F32, VFP_CMPZ_F32: mul_vfp_s1.fpscr_wr <= scpass;
                            default: ;
                        endcase
                    end
                end else begin
                    mul_vfp_s1 <= '0;
                end
            end

            // -----------------------------------------------------------------
            // Stage D: Wait-State-Capable LSU + 2-Level VMSAv7 PTW (CDB3)
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                case (mem_state)
                    MEM_IDLE: begin
                        dbus_req <= 1'b0;
                        dbus_we  <= 1'b0;

                        if (cp15_sctlr[0] && !if_tlb_hit && !if_ptw_fault && rob_count == 4'd0) begin
                            if (ptw_pd_disabled(fetch_pc)) begin
                                if_ptw_fault <= 1'b1;
                                if_ptw_fs    <= 5'b00101;
                            end else begin
                                ptw_for_ifetch   <= 1'b1;
                                ptw_return_multi <= 1'b0;
                                ptw_is_store     <= 1'b0;
                                ptw_va           <= fetch_pc;
                                dbus_req         <= 1'b1;
                                dbus_we          <= 1'b0;
                                dbus_be          <= 4'b1111;
                                dbus_paddr       <= calc_l1_pte_pa(fetch_pc);
                                perf_tlb_walks   <= perf_tlb_walks + 32'd1;
                                mem_state        <= MEM_PTW_L1;
                            end
                        end else if (cp15_sctlr[12] && !is_mmio_pa(if_paddr) && if_tlb_hit && !if_tlb_fault && !ic_hit && ibus_ready) begin
                            ic_valid[if_paddr[5:3]] <= 1'b1;
                            ic_tag[if_paddr[5:3]]   <= {if_paddr[31:6], if_paddr[2]};
                            ic_data0[if_paddr[5:3]] <= ibus_rdata0;
                            ic_data1[if_paddr[5:3]] <= ibus_rdata1;
                        end

                        if (rob_count > 4'd0 && rob[rob_head].busy && !rob[rob_head].ready && !rob[rob_head].issued &&
                            rob[rob_head].rn_rdy && rob[rob_head].rm_rdy && rob[rob_head].ra_rdy &&
                            rob[rob_head].flg_rdy &&
                            !(cp15_sctlr[0] && !if_tlb_hit && !if_ptw_fault && rob_count == 4'd0)) begin

                            leg_uop_t hu;
                            logic     hcpass;
                            hu     = rob[rob_head].uop;
                            hcpass = eval_cond(hu.cond, rob[rob_head].flg_val);

                            if (hu.illegal || hu.quarantined) begin
                                rob[rob_head].issued <= 1'b1;
                                rob[rob_head].ready  <= 1'b1;
                            end else if (!hcpass && hu.uclass != UOP_IT &&
                                        !(hu.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_BX, UOP_NOP})) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].ready     <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b0;
                            end else if (hu.uclass == UOP_VFP && !vfp_hw_ready) begin
                                // Trap to MODE_UND at Commit (either CPACR disabled, or FPEXC.EN==0; VMRS/VMSR FPEXC handled at Commit!)
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].ready     <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                            end else if (hu.uclass == UOP_LOAD || hu.uclass == UOP_STORE ||
                                        (hu.uclass == UOP_VFP && (hu.vfp_op inside {VFP_LDR_32, VFP_STR_32}))) begin
                                if (!d_tlb_hit) begin
                                    if (ptw_pd_disabled(head_ls_va)) begin
                                        rob[rob_head].issued <= 1'b1;
                                        rob[rob_head].ready  <= 1'b1;
                                        rob[rob_head].fault  <= 1'b1;
                                        lsu_fault_dfsr       <= {20'd0, head_is_store, 6'd0, 5'b00101};
                                        lsu_fault_dfar       <= head_ls_va;
                                    end else begin
                                        ptw_for_ifetch   <= 1'b0;
                                        ptw_return_multi <= 1'b0;
                                        ptw_is_store     <= head_is_store;
                                        ptw_va           <= head_ls_va;
                                        dbus_req         <= 1'b1;
                                        dbus_we          <= 1'b0;
                                        dbus_be          <= 4'b1111;
                                        dbus_paddr       <= calc_l1_pte_pa(head_ls_va);
                                        perf_tlb_walks   <= perf_tlb_walks + 32'd1;
                                        mem_state        <= MEM_PTW_L1;
                                    end
                                end else if (d_tlb_fault) begin
                                    rob[rob_head].issued <= 1'b1;
                                    rob[rob_head].ready  <= 1'b1;
                                    rob[rob_head].fault  <= 1'b1;
                                    lsu_fault_dfsr       <= {20'd0, head_is_store, 2'b00, d_tlb_fs[4], d_tlb_dom, d_tlb_fs[3:0]};
                                    lsu_fault_dfar       <= head_ls_va;
                                end else if (!head_is_store && !hu.mem_excl && !is_mmio_pa(d_tlb_pa) &&
                                             cp15_sctlr[2] && dc_valid[d_tlb_pa[4:2]] && dc_tag[d_tlb_pa[4:2]] == d_tlb_pa[31:5]) begin
                                    // 0-Wait Single-Cycle L1 D-Cache Hit!
                                    logic [31:0] raw_w, rval;
                                    logic [7:0]  rb;
                                    logic [15:0] rh;
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    rob[rob_head].ready     <= 1'b1;
                                    if (hu.mem_wb && hu.uclass != UOP_VFP && hu.rn != hu.rd)
                                        write_arch_gpr(hu.rn, cpsr_mode, head_ls_wb);
                                    raw_w = dc_data[d_tlb_pa[4:2]];
                                    rb    = (raw_w >> (d_tlb_pa[1:0] * 8)) & 8'hFF;
                                    rh    = d_tlb_pa[1] ? raw_w[31:16] : raw_w[15:0];
                                    case (hu.mem_size)
                                        2'b00: rval = hu.mem_signed ? {{24{rb[7]}}, rb} : {24'd0, rb};
                                        2'b01: rval = hu.mem_signed ? {{16{rh[15]}}, rh} : {16'd0, rh};
                                        default: rval = raw_w;
                                    endcase
                                    rob[rob_head].res_lo <= rval;
                                    cdb3_val = rval;
                                    if (hu.uclass == UOP_VFP) begin
                                        rob[rob_head].vfp_wr <= 1'b1;
                                        cdb3_vfp_v = 1'b1;
                                    end else begin
                                        cdb3_v = 1'b1;
                                    end
                                end else if (head_is_store && hu.mem_excl && !(excl_armed && excl_paddr == d_tlb_pa[31:2])) begin
                                    // Failed STREX completes immediately without bus write!
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    rob[rob_head].ready     <= 1'b1;
                                    rob[rob_head].res_lo    <= 32'd1;
                                    cdb3_v = 1'b1; cdb3_val = 32'd1;
                                end else begin
                                    // Issue external D-Bus transaction (PS DDR3 AXI_HP0 or MMIO peripheral)
                                    logic [31:0] wval;
                                    wval = rob[rob_head].ra_val;
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    lsu_pa_latch            <= d_tlb_pa;
                                    lsu_wb_latch            <= head_ls_wb;
                                    lsu_is_store_latch      <= head_is_store;
                                    dbus_req                <= 1'b1;
                                    dbus_paddr              <= {d_tlb_pa[31:2], 2'b00};
                                    if (head_is_store) begin
                                        dbus_we <= 1'b1;
                                        if (hu.mem_excl) excl_armed <= 1'b0;
                                        case (hu.mem_size)
                                            2'b00: begin dbus_be <= (4'b0001 << d_tlb_pa[1:0]); dbus_wdata <= {4{wval[7:0]}}; dc_valid[d_tlb_pa[4:2]] <= 1'b0; end
                                            2'b01: begin dbus_be <= d_tlb_pa[1] ? 4'b1100 : 4'b0011; dbus_wdata <= {2{wval[15:0]}}; dc_valid[d_tlb_pa[4:2]] <= 1'b0; end
                                            default: begin
                                                dbus_be    <= 4'b1111;
                                                dbus_wdata <= wval;
                                                if (cp15_sctlr[2] && !is_mmio_pa(d_tlb_pa) && !hu.mem_excl) begin
                                                    dc_valid[d_tlb_pa[4:2]] <= 1'b1;
                                                    dc_tag[d_tlb_pa[4:2]]   <= d_tlb_pa[31:5];
                                                    dc_data[d_tlb_pa[4:2]]  <= wval;
                                                end else begin
                                                    dc_valid[d_tlb_pa[4:2]] <= 1'b0;
                                                end
                                            end
                                        endcase
                                    end else begin
                                        dbus_we <= 1'b0;
                                        dbus_be <= 4'b1111;
                                        if (hu.mem_excl) begin
                                            excl_armed <= 1'b1;
                                            excl_paddr <= d_tlb_pa[31:2];
                                        end
                                    end
                                    mem_state <= MEM_SINGLE_WAIT;
                                end
                            end else if (hu.uclass == UOP_MULTI_MEM) begin
                                logic [4:0] nregs;
                                nregs                   = popcount16(hu.reglist);
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                multi_kind              <= M_KIND_GPR;
                                multi_mask              <= hu.reglist;
                                multi_is_load           <= hu.sub_op[0];
                                multi_s_bit             <= hu.sub_op[1];
                                multi_user_bank         <= (hu.sub_op[1] && !(hu.sub_op[0] && hu.reglist[15]));
                                multi_do_wb             <= hu.mem_wb;
                                if (hu.mem_add) begin
                                    multi_va     <= rob[rob_head].rn_val + (hu.mem_pre ? 32'd4 : 32'd0);
                                    multi_wb_val <= rob[rob_head].rn_val + {25'd0, nregs, 2'b00};
                                end else begin
                                    multi_va     <= rob[rob_head].rn_val - {25'd0, nregs, 2'b00} + (hu.mem_pre ? 32'd0 : 32'd4);
                                    multi_wb_val <= rob[rob_head].rn_val - {25'd0, nregs, 2'b00};
                                end
                                mem_state <= MEM_MULTI_RUN;
                            end else if (hu.uclass == UOP_DUAL_MEM) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                multi_kind              <= M_KIND_DUAL;
                                multi_cnt               <= 6'd0;
                                multi_is_load           <= hu.sub_op[0];
                                multi_do_wb             <= hu.mem_wb;
                                multi_va                <= head_ls_va;
                                multi_wb_val            <= head_ls_wb;
                                mem_state               <= MEM_MULTI_RUN;
                            end else if (hu.uclass == UOP_SRS_RFE) begin
                                if (cpsr_mode == MODE_USR) begin
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].ready     <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                end else begin
                                    logic [31:0] srs_base, a0, wbv;
                                    arm_mode_e   tm;
                                    tm       = arm_mode_e'(hu.sysm[4:0]);
                                    srs_base = hu.sub_op[0] ? rob[rob_head].rn_val : read_banked_gpr(4'd13, tm, cpsr_t, hu.pc);
                                    case ({hu.mem_add, hu.mem_pre})
                                        2'b10: begin a0 = srs_base;         wbv = srs_base + 32'd8; end // IA
                                        2'b11: begin a0 = srs_base + 32'd4; wbv = srs_base + 32'd8; end // IB
                                        2'b00: begin a0 = srs_base - 32'd4; wbv = srs_base - 32'd8; end // DA
                                        2'b01: begin a0 = srs_base - 32'd8; wbv = srs_base - 32'd8; end // DB
                                    endcase
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    multi_kind              <= hu.sub_op[0] ? M_KIND_RFE : M_KIND_SRS;
                                    multi_target_mode       <= tm;
                                    multi_cnt               <= 6'd0;
                                    multi_is_load           <= hu.sub_op[0];
                                    multi_do_wb             <= hu.mem_wb;
                                    multi_va                <= a0;
                                    multi_wb_val            <= wbv;
                                    mem_state               <= MEM_MULTI_RUN;
                                end
                            end else if (hu.uclass == UOP_VFP && hu.vfp_op == VFP_MULTI) begin
                                logic [31:0] bytes;
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                multi_kind              <= M_KIND_VFP;
                                multi_vfp_reg           <= hu.vfp_vd;
                                multi_is_load           <= hu.sub_op[0];
                                if (hu.sub_op[1]) begin
                                    // VLDR.64 / VSTR.64
                                    multi_cnt   <= 6'd2;
                                    multi_va    <= hu.mem_add ? (rob[rob_head].rn_val + hu.imm32) : (rob[rob_head].rn_val - hu.imm32);
                                    multi_do_wb <= 1'b0;
                                end else begin
                                    bytes        = {24'd0, hu.imm32[5:0], 2'b00};
                                    multi_cnt    <= hu.imm32[5:0];
                                    multi_do_wb  <= hu.mem_wb;
                                    if (hu.mem_add) begin
                                        multi_va     <= rob[rob_head].rn_val + (hu.mem_pre ? 32'd4 : 32'd0);
                                        multi_wb_val <= rob[rob_head].rn_val + bytes;
                                    end else begin
                                        multi_va     <= rob[rob_head].rn_val - bytes + (hu.mem_pre ? 32'd0 : 32'd4);
                                        multi_wb_val <= rob[rob_head].rn_val - bytes;
                                    end
                                end
                                mem_state <= MEM_MULTI_RUN;
                            end else if (hu.uclass == UOP_TBB) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                multi_kind              <= M_KIND_TBB;
                                multi_cnt               <= 6'd0;
                                multi_is_load           <= 1'b1;
                                multi_do_wb             <= 1'b0;
                                multi_va                <= rob[rob_head].rn_val + (hu.sub_op[0] ? {rob[rob_head].rm_val[30:0], 1'b0} : rob[rob_head].rm_val);
                                mem_state               <= MEM_MULTI_RUN;
                            end else if (is_serializing(hu, vfp_hw_ready)) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].ready     <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                            end
                        end
                    end

                    MEM_SINGLE_WAIT: begin
                        if (dbus_ready) begin
                            leg_uop_t hu;
                            hu         = rob[rob_head].uop;
                            dbus_req   <= 1'b0;
                            dbus_we    <= 1'b0;
                            rob[rob_head].ready <= 1'b1;

                            if (lsu_is_store_latch) begin
                                if (hu.mem_wb && hu.uclass != UOP_VFP)
                                    write_arch_gpr(hu.rn, cpsr_mode, lsu_wb_latch);
                                if (hu.mem_excl) begin
                                    rob[rob_head].res_lo <= 32'd0;
                                    cdb3_v = 1'b1; cdb3_val = 32'd0;
                                end
                            end else begin
                                logic [31:0] raw_w, rval;
                                logic [7:0]  rb;
                                logic [15:0] rh;
                                if (hu.mem_wb && hu.uclass != UOP_VFP && hu.rn != hu.rd)
                                    write_arch_gpr(hu.rn, cpsr_mode, lsu_wb_latch);
                                raw_w = dbus_rdata;
                                if (cp15_sctlr[2] && !is_mmio_pa(lsu_pa_latch) && hu.mem_size == 2'b10 && !hu.mem_excl) begin
                                    dc_valid[lsu_pa_latch[4:2]] <= 1'b1;
                                    dc_tag[lsu_pa_latch[4:2]]   <= lsu_pa_latch[31:5];
                                    dc_data[lsu_pa_latch[4:2]]  <= dbus_rdata;
                                end
                                rb = (raw_w >> (lsu_pa_latch[1:0] * 8)) & 8'hFF;
                                rh = lsu_pa_latch[1] ? raw_w[31:16] : raw_w[15:0];
                                case (hu.mem_size)
                                    2'b00: rval = hu.mem_signed ? {{24{rb[7]}}, rb} : {24'd0, rb};
                                    2'b01: rval = hu.mem_signed ? {{16{rh[15]}}, rh} : {16'd0, rh};
                                    default: rval = raw_w;
                                endcase
                                rob[rob_head].res_lo <= rval;
                                cdb3_val = rval;
                                if (hu.uclass == UOP_VFP) begin
                                    rob[rob_head].vfp_wr <= 1'b1;
                                    cdb3_vfp_v = 1'b1;
                                end else begin
                                    cdb3_v = 1'b1;
                                end
                            end
                            mem_state <= MEM_IDLE;
                        end
                    end

                    MEM_PTW_L1: begin
                        if (dbus_ready) begin
                            dbus_req <= 1'b0;
                            if (dbus_rdata[1:0] == 2'b00) begin
                                if (ptw_for_ifetch) begin
                                    if_ptw_fault <= 1'b1;
                                    if_ptw_fs    <= 5'b00101;
                                end else begin
                                    rob[rob_head].issued <= 1'b1;
                                    rob[rob_head].ready  <= 1'b1;
                                    rob[rob_head].fault  <= 1'b1;
                                    lsu_fault_dfsr       <= {20'd0, ptw_is_store, 6'd0, 5'b00101};
                                    lsu_fault_dfar       <= ptw_va;
                                end
                                mem_state <= MEM_IDLE;
                            end else if (dbus_rdata[1:0] == 2'b10) begin
                                tlb[tlb_repl_ptr].valid      <= 1'b1;
                                tlb[tlb_repl_ptr].is_section <= 1'b1;
                                tlb[tlb_repl_ptr].ng         <= dbus_rdata[17];
                                tlb[tlb_repl_ptr].asid       <= cp15_contextidr[7:0];
                                tlb[tlb_repl_ptr].vpn        <= ptw_va[31:12];
                                tlb[tlb_repl_ptr].ppn        <= {dbus_rdata[31:20], 8'd0};
                                tlb[tlb_repl_ptr].domain     <= dbus_rdata[8:5];
                                tlb[tlb_repl_ptr].ap         <= {dbus_rdata[15], dbus_rdata[11:10]};
                                tlb[tlb_repl_ptr].xn         <= dbus_rdata[4];
                                tlb_repl_ptr                 <= tlb_repl_ptr + 3'd1;
                                mem_state                    <= ptw_return_multi ? MEM_MULTI_RUN : MEM_IDLE;
                            end else if (dbus_rdata[1:0] == 2'b01) begin
                                ptw_l1_domain <= dbus_rdata[8:5];
                                dbus_req      <= 1'b1;
                                dbus_we       <= 1'b0;
                                dbus_be       <= 4'b1111;
                                dbus_paddr    <= {dbus_rdata[31:10], ptw_va[19:12], 2'b00};
                                mem_state     <= MEM_PTW_L2;
                            end else begin
                                mem_state <= MEM_IDLE;
                            end
                        end
                    end

                    MEM_PTW_L2: begin
                        if (dbus_ready) begin
                            dbus_req <= 1'b0;
                            if (dbus_rdata[1:0] == 2'b00) begin
                                if (ptw_for_ifetch) begin
                                    if_ptw_fault <= 1'b1;
                                    if_ptw_fs    <= 5'b00111;
                                end else begin
                                    rob[rob_head].issued <= 1'b1;
                                    rob[rob_head].ready  <= 1'b1;
                                    rob[rob_head].fault  <= 1'b1;
                                    lsu_fault_dfsr       <= {20'd0, ptw_is_store, 3'd0, ptw_l1_domain, 4'b0111};
                                    lsu_fault_dfar       <= ptw_va;
                                end
                                mem_state <= MEM_IDLE;
                            end else begin
                                tlb[tlb_repl_ptr].valid      <= 1'b1;
                                tlb[tlb_repl_ptr].is_section <= 1'b0;
                                tlb[tlb_repl_ptr].ng         <= dbus_rdata[11];
                                tlb[tlb_repl_ptr].asid       <= cp15_contextidr[7:0];
                                tlb[tlb_repl_ptr].vpn        <= ptw_va[31:12];
                                tlb[tlb_repl_ptr].ppn        <= dbus_rdata[1] ? dbus_rdata[31:12] : {dbus_rdata[31:16], ptw_va[15:12]};
                                tlb[tlb_repl_ptr].domain     <= ptw_l1_domain;
                                tlb[tlb_repl_ptr].ap         <= {dbus_rdata[9], dbus_rdata[5:4]};
                                tlb[tlb_repl_ptr].xn         <= dbus_rdata[1] ? dbus_rdata[0] : dbus_rdata[15];
                                tlb_repl_ptr                 <= tlb_repl_ptr + 3'd1;
                                mem_state                    <= ptw_return_multi ? MEM_MULTI_RUN : MEM_IDLE;
                            end
                        end
                    end

                    MEM_MULTI_RUN: begin
                        leg_uop_t hu;
                        logic     done_now;
                        hu = rob[rob_head].uop;
                        case (multi_kind)
                            M_KIND_GPR:  done_now = (multi_mask == 16'd0);
                            M_KIND_DUAL,
                            M_KIND_SRS,
                            M_KIND_RFE:  done_now = (multi_cnt == 6'd2);
                            M_KIND_VFP:  done_now = (multi_cnt == 6'd0);
                            M_KIND_TBB:  done_now = (multi_cnt == 6'd1);
                            default:     done_now = 1'b1;
                        endcase

                        if (done_now) begin
                            if (multi_do_wb) begin
                                if (multi_kind == M_KIND_SRS)
                                    write_arch_gpr(4'd13, multi_target_mode, multi_wb_val);
                                else if (!(multi_kind == M_KIND_GPR && multi_is_load && hu.reglist[hu.rn]))
                                    write_arch_gpr(hu.rn, cpsr_mode, multi_wb_val);
                            end
                            rob[rob_head].ready <= 1'b1;
                            mem_state           <= MEM_IDLE;
                        end else if (!d_tlb_hit) begin
                            if (ptw_pd_disabled(multi_va)) begin
                                rob[rob_head].ready <= 1'b1;
                                rob[rob_head].fault <= 1'b1;
                                lsu_fault_dfsr      <= {20'd0, ~multi_is_load, 6'd0, 5'b00101};
                                lsu_fault_dfar      <= multi_va;
                                mem_state           <= MEM_IDLE;
                            end else begin
                                ptw_for_ifetch   <= 1'b0;
                                ptw_return_multi <= 1'b1;
                                ptw_is_store     <= ~multi_is_load;
                                ptw_va           <= multi_va;
                                dbus_req         <= 1'b1;
                                dbus_we          <= 1'b0;
                                dbus_be          <= 4'b1111;
                                dbus_paddr       <= calc_l1_pte_pa(multi_va);
                                perf_tlb_walks   <= perf_tlb_walks + 32'd1;
                                mem_state        <= MEM_PTW_L1;
                            end
                        end else if (d_tlb_fault) begin
                            rob[rob_head].ready <= 1'b1;
                            rob[rob_head].fault <= 1'b1;
                            lsu_fault_dfsr      <= {20'd0, ~multi_is_load, 2'b00, d_tlb_fs[4], d_tlb_dom, d_tlb_fs[3:0]};
                            lsu_fault_dfar      <= multi_va;
                            mem_state           <= MEM_IDLE;
                        end else begin
                            // D-TLB hit on multi_va -> launch word transfer
                            lsu_pa_latch <= d_tlb_pa;
                            dbus_req     <= 1'b1;
                            dbus_be      <= 4'b1111;
                            dbus_paddr   <= {d_tlb_pa[31:2], 2'b00};
                            dbus_we      <= ~multi_is_load;

                            if (!multi_is_load) begin
                                dc_valid[d_tlb_pa[4:2]] <= 1'b0;
                                case (multi_kind)
                                    M_KIND_GPR: begin
                                        logic [3:0] r;
                                        r = lowest_bit16(multi_mask);
                                        multi_cur_reg <= r;
                                        dbus_wdata    <= read_banked_gpr(r, multi_user_bank ? MODE_USR : cpsr_mode, cpsr_t, hu.pc);
                                    end
                                    M_KIND_DUAL: begin
                                        logic [3:0] r;
                                        r = (multi_cnt == 6'd0) ? hu.rd : hu.ra;
                                        dbus_wdata <= read_banked_gpr(r, cpsr_mode, cpsr_t, hu.pc);
                                    end
                                    M_KIND_SRS: begin
                                        dbus_wdata <= (multi_cnt == 6'd0) ? read_banked_gpr(4'd14, cpsr_mode, cpsr_t, hu.pc)
                                                                          : read_spsr(cpsr_mode);
                                    end
                                    M_KIND_VFP: begin
                                        dbus_wdata <= vfp_s[multi_vfp_reg];
                                    end
                                    default: dbus_wdata <= 32'd0;
                                endcase
                            end else if (multi_kind == M_KIND_GPR) begin
                                multi_cur_reg <= lowest_bit16(multi_mask);
                            end
                            mem_state <= MEM_MULTI_WAIT;
                        end
                    end

                    MEM_MULTI_WAIT: begin
                        if (dbus_ready) begin
                            leg_uop_t hu;
                            hu       = rob[rob_head].uop;
                            dbus_req <= 1'b0;
                            dbus_we  <= 1'b0;
                            multi_va <= multi_va + 32'd4;

                            case (multi_kind)
                                M_KIND_GPR: begin
                                    multi_mask <= multi_mask & ~(16'd1 << multi_cur_reg);
                                    if (multi_is_load) begin
                                        if (multi_cur_reg == 4'd15) begin
                                            if (multi_do_wb && !hu.reglist[hu.rn])
                                                write_arch_gpr(hu.rn, cpsr_mode, multi_wb_val);
                                            multi_do_wb <= 1'b0;
                                            rob[rob_head].is_ctrl_redirect <= 1'b1;
                                            if (multi_s_bit && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                                logic [31:0] rpsr;
                                                rpsr = read_spsr(cpsr_mode);
                                                rob[rob_head].spsr_restore <= 1'b1;
                                                rfe_cpsr_latch             <= rpsr;
                                                rob[rob_head].target_t     <= rpsr[5];
                                                rob[rob_head].target_pc    <= rpsr[5] ? {dbus_rdata[31:1], 1'b0} : {dbus_rdata[31:2], 2'b00};
                                            end else begin
                                                rob[rob_head].target_t  <= dbus_rdata[0];
                                                rob[rob_head].target_pc <= dbus_rdata[0] ? {dbus_rdata[31:1], 1'b0} : {dbus_rdata[31:2], 2'b00};
                                            end
                                            rob[rob_head].ready <= 1'b1;
                                            mem_state           <= MEM_IDLE;
                                        end else begin
                                            write_arch_gpr(multi_cur_reg, multi_user_bank ? MODE_USR : cpsr_mode, dbus_rdata);
                                            mem_state <= MEM_MULTI_RUN;
                                        end
                                    end else begin
                                        mem_state <= MEM_MULTI_RUN;
                                    end
                                end

                                M_KIND_DUAL: begin
                                    if (multi_is_load) begin
                                        write_arch_gpr((multi_cnt == 6'd0) ? hu.rd : hu.ra, cpsr_mode, dbus_rdata);
                                    end
                                    multi_cnt <= multi_cnt + 6'd1;
                                    mem_state <= MEM_MULTI_RUN;
                                end

                                M_KIND_SRS: begin
                                    multi_cnt <= multi_cnt + 6'd1;
                                    mem_state <= MEM_MULTI_RUN;
                                end

                                M_KIND_RFE: begin
                                    if (multi_cnt == 6'd0) begin
                                        rfe_pc_latch <= dbus_rdata;
                                        multi_cnt    <= 6'd1;
                                        mem_state    <= MEM_MULTI_RUN;
                                    end else begin
                                        if (multi_do_wb)
                                            write_arch_gpr(hu.rn, cpsr_mode, multi_wb_val);
                                        multi_do_wb                    <= 1'b0;
                                        rfe_cpsr_latch                 <= dbus_rdata;
                                        rob[rob_head].is_ctrl_redirect <= 1'b1;
                                        rob[rob_head].spsr_restore     <= 1'b1;
                                        rob[rob_head].target_t         <= dbus_rdata[5];
                                        rob[rob_head].target_pc        <= dbus_rdata[5] ? {rfe_pc_latch[31:1], 1'b0} : {rfe_pc_latch[31:2], 2'b00};
                                        rob[rob_head].ready            <= 1'b1;
                                        mem_state                      <= MEM_IDLE;
                                    end
                                end

                                M_KIND_VFP: begin
                                    if (multi_is_load)
                                        vfp_s[multi_vfp_reg] <= dbus_rdata;
                                    multi_vfp_reg <= multi_vfp_reg + 5'd1;
                                    multi_cnt     <= multi_cnt - 6'd1;
                                    mem_state     <= MEM_MULTI_RUN;
                                end

                                M_KIND_TBB: begin
                                    logic [15:0] off16;
                                    if (hu.sub_op[0])
                                        off16 = lsu_pa_latch[1] ? dbus_rdata[31:16] : dbus_rdata[15:0];
                                    else
                                        off16 = {8'd0, (dbus_rdata >> (lsu_pa_latch[1:0] * 8)) & 8'hFF};
                                    rob[rob_head].is_ctrl_redirect <= 1'b1;
                                    rob[rob_head].target_t         <= 1'b1;
                                    rob[rob_head].target_pc        <= hu.pc + 32'd4 + {15'd0, off16, 1'b0};
                                    rob[rob_head].ready            <= 1'b1;
                                    mem_state                      <= MEM_IDLE;
                                end

                                default: mem_state <= MEM_IDLE;
                            endcase
                        end
                    end

                    default: mem_state <= MEM_IDLE;
                endcase
            end

            // -----------------------------------------------------------------
            // Stage E: 4-Bus Common Data Bus (CDB0..CDB3) Snooping Across ROB
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                for (int i = 0; i < 8; i++) begin
                    if (rob[i].busy) begin
                        if (!rob[i].rn_rdy) begin
                            if (cdb0_v && rob[i].rn_tag == cdb0_tag)      begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb0_val; end
                            else if (cdb1_v && rob[i].rn_tag == cdb1_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb1_val; end
                            else if (cdb2_v && rob[i].rn_tag == cdb2_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb2_val; end
                            else if (cdb3_v && rob[i].rn_tag == cdb3_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb3_val; end
                        end
                        if (!rob[i].rm_rdy) begin
                            if (rob[i].uop.uclass == UOP_VFP) begin
                                if (cdb2_vfp_v && rob[i].rm_tag == cdb2_tag)      begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb2_val; end
                                else if (cdb3_vfp_v && rob[i].rm_tag == cdb3_tag) begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb3_val; end
                            end else begin
                                if (cdb0_v && rob[i].rm_tag == cdb0_tag)          begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb0_val; end
                                else if (cdb1_v && rob[i].rm_tag == cdb1_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb1_val; end
                                else if (cdb2_v && rob[i].rm_tag == cdb2_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb2_val; end
                                else if (cdb3_v && rob[i].rm_tag == cdb3_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb3_val; end
                            end
                        end
                        if (!rob[i].ra_rdy) begin
                            if (rob[i].uop.uclass == UOP_VFP) begin
                                if (cdb2_vfp_v && rob[i].ra_tag == cdb2_tag)      begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb2_val; end
                                else if (cdb3_vfp_v && rob[i].ra_tag == cdb3_tag) begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb3_val; end
                            end else begin
                                if (cdb0_v && rob[i].ra_tag == cdb0_tag)          begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb0_val; end
                                else if (cdb1_v && rob[i].ra_tag == cdb1_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb1_val; end
                                else if (cdb2_v && rob[i].ra_tag == cdb2_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb2_val; end
                                else if (cdb3_v && rob[i].ra_tag == cdb3_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb3_val; end
                            end
                        end
                        if (!rob[i].flg_rdy) begin
                            if (cdb0_flg_v && rob[i].flg_tag == cdb0_tag)      begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb0_flg; end
                            else if (cdb1_flg_v && rob[i].flg_tag == cdb1_tag) begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb1_flg; end
                            else if (cdb2_flg_v && rob[i].flg_tag == cdb2_tag) begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb2_flg; end
                        end
                        if (!rob[i].vn_rdy) begin
                            if (cdb2_vfp_v && rob[i].vn_tag == cdb2_tag)      begin rob[i].vn_rdy <= 1'b1; rob[i].vn_val <= cdb2_val; end
                            else if (cdb3_vfp_v && rob[i].vn_tag == cdb3_tag) begin rob[i].vn_rdy <= 1'b1; rob[i].vn_val <= cdb3_val; end
                        end
                    end
                end
            end

            // -----------------------------------------------------------------
            // Stage F: 2-Wide Superscalar In-Order Commit (Up to 2.00 Commit IPC!)
            // -----------------------------------------------------------------
            if (!pipeline_flushed && rob_count > 4'd0 && rob[rob_head].busy && rob[rob_head].ready) begin
                logic [2:0] head0, head1;
                rob_entry_t he0, he1;
                leg_uop_t   hu0, hu1;
                head0       = rob_head;
                head1       = rob_head + 3'd1;
                he0         = rob[head0];
                hu0         = he0.uop;
                num_retired = 2'd1;

                if (cpsr_t && it_is_active(cpsr_it) && hu0.uclass != UOP_IT)
                    cpsr_it <= it_advance(cpsr_it);

                if (hu0.illegal || hu0.quarantined || (hu0.uclass == UOP_SRS_RFE && cpsr_mode == MODE_USR)) begin
                    spsr_und   <= pack_cpsr(); und_lr <= hu0.pc + (cpsr_t ? 32'd2 : 32'd4);
                    cpsr_mode  <= MODE_UND; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                    excl_armed <= 1'b0;
                    flush_ooo_pipeline(exc_vector(32'h0000_0004));
                    pipeline_flushed = 1'b1;
                end else if (he0.fault) begin
                    cp15_dfsr  <= lsu_fault_dfsr; cp15_dfar <= lsu_fault_dfar;
                    spsr_abt   <= pack_cpsr(); abt_lr <= hu0.pc + 32'd8;
                    cpsr_mode  <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                    excl_armed <= 1'b0;
                    flush_ooo_pipeline(exc_vector(32'h0000_0010));
                    pipeline_flushed = 1'b1;
                end else begin
                    arch_pc         <= he0.seq_pc;
                    rob[head0].busy <= 1'b0;

                    if (he0.cond_pass) begin
                        if (hu0.uclass == UOP_VFP && (!vfp_hw_ready || (hu0.vfp_op inside {VFP_MRS, VFP_MSR}))) begin
                            // Lazy VFP Trap & VFP System Register Access (FPEXC / FPSID / FPSCR / MVFR0 / MVFR1)
                            logic cp10_ok, priv_sysreg;
                            cp10_ok     = vfp_cp10_allowed(cpsr_mode);
                            priv_sysreg = (hu0.vfp_op inside {VFP_MRS, VFP_MSR}) && (hu0.sysm[3:0] != 4'd1);

                            if (!cp10_ok || (priv_sysreg && cpsr_mode == MODE_USR) || (!priv_sysreg && !vfp_fpexc[30])) begin
                                // Trap to MODE_UND so kernel lazy VFP handler can set FPEXC.EN=1 & switch VFP context!
                                spsr_und   <= pack_cpsr(); und_lr <= hu0.pc + (cpsr_t ? 32'd2 : 32'd4);
                                cpsr_mode  <= MODE_UND; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                excl_armed <= 1'b0;
                                flush_ooo_pipeline(exc_vector(32'h0000_0004));
                            end else if (hu0.vfp_op == VFP_MSR) begin
                                case (hu0.sysm[3:0])
                                    4'd1: begin fpscr_nzcv <= he0.rn_val[31:28]; fpscr_low <= he0.rn_val[27:0]; end
                                    4'd8: vfp_fpexc <= he0.rn_val & 32'h4000_0000;
                                    default: ;
                                endcase
                                flush_ooo_pipeline(he0.seq_pc);
                            end else if (hu0.vfp_op == VFP_MRS) begin
                                if (hu0.sysm[3:0] == 4'd1 && hu0.rd == 4'd15) begin
                                    cpsr_nzcv <= fpscr_nzcv;
                                end else begin
                                    logic [31:0] vsv;
                                    case (hu0.sysm[3:0])
                                        4'd0:    vsv = 32'h4103_3093; // VFPv3 FPSID
                                        4'd1:    vsv = {fpscr_nzcv, fpscr_low};
                                        4'd6:    vsv = 32'h0111_1111; // MVFR1
                                        4'd7:    vsv = 32'h1011_0222; // MVFR0
                                        4'd8:    vsv = vfp_fpexc;
                                        default: vsv = 32'd0;
                                    endcase
                                    write_arch_gpr(hu0.rd, cpsr_mode, vsv);
                                end
                                flush_ooo_pipeline(he0.seq_pc);
                            end
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_IT) begin
                            cpsr_it <= hu0.sysm;
                        end else if (hu0.uclass == UOP_SVC_SMC) begin
                            excl_armed <= 1'b0;
                            if (hu0.sub_op == 4'd1 && cpsr_mode != MODE_USR) begin
                                spsr_mon <= pack_cpsr(); mon_lr <= he0.seq_pc;
                                cpsr_mode <= MODE_MON; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_f <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            end else begin
                                spsr_svc <= pack_cpsr(); svc_lr <= he0.seq_pc;
                                cpsr_mode <= MODE_SVC; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            end
                            flush_ooo_pipeline(exc_vector(32'h0000_0008));
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_CP15) begin
                            logic usr_tpidr_ok;
                            // User mode is architecturally allowed to R/W TPIDRURW (c13,0,c0,2), Read TPIDRURO (c13,0,c0,3), and CP15 barriers!
                            usr_tpidr_ok = (hu0.cp_opc1 == 3'd0 && hu0.cp_crn == 4'd13 && hu0.cp_crm == 4'd0 &&
                                            (hu0.cp_opc2 == 3'd2 || (hu0.cp_opc2 == 3'd3 && hu0.cp_read))) ||
                                           (!hu0.cp_read && hu0.cp_opc1 == 3'd0 && hu0.cp_crn == 4'd7 &&
                                            ((hu0.cp_crm == 4'd5 && hu0.cp_opc2 == 3'd4) ||
                                             (hu0.cp_crm == 4'd10 && (hu0.cp_opc2 == 3'd4 || hu0.cp_opc2 == 3'd5))));

                            if (cpsr_mode == MODE_USR && !usr_tpidr_ok) begin
                                spsr_und   <= pack_cpsr(); und_lr <= hu0.pc + (cpsr_t ? 32'd2 : 32'd4);
                                cpsr_mode  <= MODE_UND; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                excl_armed <= 1'b0;
                                flush_ooo_pipeline(exc_vector(32'h0000_0004));
                            end else if (hu0.cp_read) begin
                                logic [31:0] cpv;
                                case ({hu0.cp_opc1, hu0.cp_crn, hu0.cp_crm, hu0.cp_opc2})
                                    {3'd0, 4'd0,  4'd0, 3'd0}: cpv = 32'h4C0F_C092; // Legv7 Max9 ARMv7-A (0xF) Cortex-A9 Class MIDR
                                    {3'd0, 4'd0,  4'd0, 3'd1}: cpv = 32'h8333_C003; // ARMv7 CTR (PIPT I$, 32B CWG/ERG/Line)
                                    {3'd0, 4'd0,  4'd0, 3'd2}: cpv = 32'h0000_0000; // TCMTR
                                    {3'd0, 4'd0,  4'd0, 3'd3}: cpv = 32'h0000_0000; // TLBTR (unified)
                                    {3'd0, 4'd0,  4'd0, 3'd5}: cpv = 32'hC000_0000; // MPIDR (ARMv7 U=1 uniprocessor CPU0)
                                    {3'd0, 4'd0,  4'd1, 3'd0}: cpv = 32'h0000_0031; // ID_PFR0 (A32 + T32)
                                    {3'd0, 4'd0,  4'd1, 3'd1}: cpv = 32'h0000_0011; // ID_PFR1 (Security + A-profile)
                                    {3'd0, 4'd0,  4'd1, 3'd4}: cpv = 32'h0010_0103; // ID_MMFR0 (VMSAv7)
                                    {3'd1, 4'd0,  4'd0, 3'd0}: cpv = 32'h7000_0001; // CCSIDR (WT, 8-line, 32B)
                                    {3'd1, 4'd0,  4'd0, 3'd1}: cpv = 32'h0920_0003; // CLIDR (L1 I$ + D$, LoC=1)
                                    {3'd2, 4'd0,  4'd0, 3'd0}: cpv = cp15_csselr;   // CSSELR
                                    {3'd0, 4'd1,  4'd0, 3'd0}: cpv = cp15_sctlr;
                                    {3'd0, 4'd1,  4'd0, 3'd1}: cpv = cp15_actlr;
                                    {3'd0, 4'd1,  4'd0, 3'd2}: cpv = cp15_cpacr;
                                    {3'd0, 4'd1,  4'd1, 3'd0}: cpv = cp15_scr;
                                    {3'd0, 4'd2,  4'd0, 3'd0}: cpv = cp15_ttbr0;
                                    {3'd0, 4'd2,  4'd0, 3'd1}: cpv = cp15_ttbr1;
                                    {3'd0, 4'd2,  4'd0, 3'd2}: cpv = cp15_ttbcr;
                                    {3'd0, 4'd3,  4'd0, 3'd0}: cpv = cp15_dacr;
                                    {3'd0, 4'd5,  4'd0, 3'd0}: cpv = cp15_dfsr;
                                    {3'd0, 4'd5,  4'd0, 3'd1}: cpv = cp15_ifsr;
                                    {3'd0, 4'd6,  4'd0, 3'd0}: cpv = cp15_dfar;
                                    {3'd0, 4'd6,  4'd0, 3'd2}: cpv = cp15_ifar;
                                    {3'd0, 4'd12, 4'd0, 3'd0}: cpv = cp15_vbar;
                                    {3'd0, 4'd13, 4'd0, 3'd0}: cpv = 32'd0;         // FCSEIDR
                                    {3'd0, 4'd13, 4'd0, 3'd1}: cpv = cp15_contextidr;
                                    {3'd0, 4'd13, 4'd0, 3'd2}: cpv = cp15_tpidrurw;
                                    {3'd0, 4'd13, 4'd0, 3'd3}: cpv = cp15_tpidruro;
                                    {3'd0, 4'd13, 4'd0, 3'd4}: cpv = cp15_tpidrprw;
                                    default:                   cpv = 32'd0;
                                endcase
                                write_arch_gpr(hu0.rd, cpsr_mode, cpv);
                                flush_ooo_pipeline(he0.seq_pc);
                            end else begin
                                case ({hu0.cp_opc1, hu0.cp_crn, hu0.cp_crm, hu0.cp_opc2})
                                    {3'd2, 4'd0,  4'd0,  3'd0}: cp15_csselr     <= he0.rn_val;
                                    {3'd0, 4'd1,  4'd0,  3'd0}: cp15_sctlr      <= he0.rn_val;
                                    {3'd0, 4'd1,  4'd0,  3'd1}: cp15_actlr      <= he0.rn_val;
                                    {3'd0, 4'd1,  4'd0,  3'd2}: cp15_cpacr      <= he0.rn_val;
                                    {3'd0, 4'd1,  4'd1,  3'd0}: if (cpsr_mode == MODE_MON || !cp15_scr[0]) cp15_scr <= he0.rn_val;
                                    {3'd0, 4'd2,  4'd0,  3'd0}: cp15_ttbr0      <= he0.rn_val;
                                    {3'd0, 4'd2,  4'd0,  3'd1}: cp15_ttbr1      <= he0.rn_val;
                                    {3'd0, 4'd2,  4'd0,  3'd2}: cp15_ttbcr      <= he0.rn_val;
                                    {3'd0, 4'd3,  4'd0,  3'd0}: cp15_dacr       <= he0.rn_val;
                                    {3'd0, 4'd5,  4'd0,  3'd0}: cp15_dfsr       <= he0.rn_val;
                                    {3'd0, 4'd5,  4'd0,  3'd1}: cp15_ifsr       <= he0.rn_val;
                                    {3'd0, 4'd6,  4'd0,  3'd0}: cp15_dfar       <= he0.rn_val;
                                    {3'd0, 4'd6,  4'd0,  3'd2}: cp15_ifar       <= he0.rn_val;
                                    {3'd0, 4'd12, 4'd0,  3'd0}: cp15_vbar       <= {he0.rn_val[31:5], 5'd0};
                                    {3'd0, 4'd13, 4'd0,  3'd1}: cp15_contextidr <= he0.rn_val;
                                    {3'd0, 4'd13, 4'd0,  3'd2}: cp15_tpidrurw   <= he0.rn_val;
                                    {3'd0, 4'd13, 4'd0,  3'd3}: cp15_tpidruro   <= he0.rn_val;
                                    {3'd0, 4'd13, 4'd0,  3'd4}: cp15_tpidrprw   <= he0.rn_val;
                                    // I-Cache & BTB Maintenance: ICIALLU, ICIALLUIS, ICIMVAU, BPIALL, BPIALLIS
                                    {3'd0, 4'd7,  4'd1,  3'd0},
                                    {3'd0, 4'd7,  4'd5,  3'd0},
                                    {3'd0, 4'd7,  4'd5,  3'd1}: for (int i = 0; i < 8; i++) ic_valid[i] <= 1'b0;
                                    {3'd0, 4'd7,  4'd1,  3'd6},
                                    {3'd0, 4'd7,  4'd5,  3'd6}: for (int i = 0; i < 8; i++) bp_btb_valid[i] <= 1'b0;
                                    // D-Cache Maintenance (write-through L1 D$): DCCMVAC, DCCMVAU, DCCIMVAC, DCIMVAC, DCISW, DCCISW
                                    {3'd0, 4'd7,  4'd6,  3'd1},
                                    {3'd0, 4'd7,  4'd6,  3'd2},
                                    {3'd0, 4'd7,  4'd10, 3'd1},
                                    {3'd0, 4'd7,  4'd11, 3'd1},
                                    {3'd0, 4'd7,  4'd14, 3'd1},
                                    {3'd0, 4'd7,  4'd14, 3'd2}: for (int i = 0; i < 8; i++) dc_valid[i] <= 1'b0;
                                    // TLB Maintenance:
                                    // 1) TLBIALL / TLBIALLIS / ITLBIALL / DTLBIALL
                                    {3'd0, 4'd8,  4'd3,  3'd0},
                                    {3'd0, 4'd8,  4'd5,  3'd0},
                                    {3'd0, 4'd8,  4'd6,  3'd0},
                                    {3'd0, 4'd8,  4'd7,  3'd0}: for (int i = 0; i < 8; i++) tlb[i].valid <= 1'b0;
                                    // 2) TLBIMVA / TLBIMVAIS / TLBIMVAA / TLBIMVAAIS
                                    {3'd0, 4'd8,  4'd3,  3'd1},
                                    {3'd0, 4'd8,  4'd3,  3'd3},
                                    {3'd0, 4'd8,  4'd5,  3'd1},
                                    {3'd0, 4'd8,  4'd6,  3'd1},
                                    {3'd0, 4'd8,  4'd7,  3'd1},
                                    {3'd0, 4'd8,  4'd7,  3'd3}: begin
                                        for (int i = 0; i < 8; i++) begin
                                            if (tlb[i].valid &&
                                                ((tlb[i].is_section && tlb[i].vpn[19:8] == he0.rn_val[31:20]) ||
                                                 (!tlb[i].is_section && tlb[i].vpn == he0.rn_val[31:12])))
                                                tlb[i].valid <= 1'b0;
                                        end
                                    end
                                    // 3) TLBIASID / TLBIASIDIS
                                    {3'd0, 4'd8,  4'd3,  3'd2},
                                    {3'd0, 4'd8,  4'd5,  3'd2},
                                    {3'd0, 4'd8,  4'd6,  3'd2},
                                    {3'd0, 4'd8,  4'd7,  3'd2}: begin
                                        for (int i = 0; i < 8; i++) begin
                                            if (tlb[i].valid && tlb[i].ng && (tlb[i].asid == he0.rn_val[7:0]))
                                                tlb[i].valid <= 1'b0;
                                        end
                                    end
                                    default: ;
                                endcase
                                flush_ooo_pipeline(he0.seq_pc);
                            end
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_SYS_PSR) begin
                            if (hu0.sub_op == 4'd0 || hu0.sub_op == 4'd2) begin
                                write_arch_gpr(hu0.rd, cpsr_mode, hu0.sub_op[1] ? read_spsr(cpsr_mode) : pack_cpsr());
                            end else if (hu0.sub_op == 4'd1 || hu0.sub_op == 4'd3) begin
                                logic [31:0] mv;
                                mv = hu0.use_imm ? hu0.imm32 : he0.rn_val;
                                if (hu0.sub_op[1]) begin
                                    case (cpsr_mode)
                                        MODE_FIQ: spsr_fiq <= mv; MODE_IRQ: spsr_irq <= mv;
                                        MODE_SVC: spsr_svc <= mv; MODE_MON: spsr_mon <= mv;
                                        MODE_ABT: spsr_abt <= mv; MODE_UND: spsr_und <= mv;
                                        default: ;
                                    endcase
                                end else begin
                                    if (hu0.sysm[3]) {cpsr_nzcv, cpsr_q} <= mv[31:27];
                                    if (hu0.sysm[1] && cpsr_mode != MODE_USR) cpsr_a <= mv[8];
                                    if (hu0.sysm[0] && cpsr_mode != MODE_USR) begin
                                        cpsr_i <= mv[7]; cpsr_f <= mv[6]; cpsr_mode <= arm_mode_e'(mv[4:0]);
                                    end
                                end
                            end else if (hu0.sub_op == 4'd4 && cpsr_mode != MODE_USR) begin
                                // A32 CPS / CPSIE / CPSID
                                if (hu0.imm32[19]) begin
                                    if (hu0.imm32[8]) cpsr_a <= hu0.imm32[18];
                                    if (hu0.imm32[7]) cpsr_i <= hu0.imm32[18];
                                    if (hu0.imm32[6]) cpsr_f <= hu0.imm32[18];
                                end
                                if (hu0.imm32[17]) cpsr_mode <= arm_mode_e'(hu0.imm32[4:0]);
                            end else if (hu0.sub_op == 4'd5 && cpsr_mode != MODE_USR) begin
                                // T16 CPSIE / CPSID
                                if (hu0.imm32[2]) cpsr_a <= hu0.imm32[4];
                                if (hu0.imm32[1]) cpsr_i <= hu0.imm32[4];
                                if (hu0.imm32[0]) cpsr_f <= hu0.imm32[4];
                            end
                            flush_ooo_pipeline(he0.seq_pc);
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_BARRIER) begin
                            if (hu0.sub_op == 4'd1 || hu0.sub_op == 4'd2) excl_armed <= 1'b0;
                            flush_ooo_pipeline(he0.seq_pc);
                            pipeline_flushed = 1'b1;
                        end else begin
                            // Commit Head 0 GPR / VFP / Flags / Branch / Exception Return
                            if (hu0.rd_write) begin
                                if (hu0.rd == 4'd15) begin
                                    if (hu0.set_flags && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                        logic [31:0] rpsr;
                                        rpsr = read_spsr(cpsr_mode);
                                        apply_psr(rpsr);
                                        excl_armed <= 1'b0;
                                        flush_ooo_pipeline(he0.res_lo & (rpsr[5] ? 32'hFFFF_FFFE : 32'hFFFF_FFFC));
                                    end else begin
                                        flush_ooo_pipeline(he0.res_lo & (cpsr_t ? 32'hFFFF_FFFE : 32'hFFFF_FFFC));
                                    end
                                    pipeline_flushed = 1'b1;
                                end else begin
                                    write_arch_gpr(hu0.rd, cpsr_mode, he0.res_lo);
                                    if (rat_v[hu0.rd] && rat_tag[hu0.rd] == head0)
                                        rat_v[hu0.rd] <= 1'b0;
                                end
                            end
                            if (hu0.uclass == UOP_MULL) begin
                                write_arch_gpr(hu0.ra, cpsr_mode, he0.res_hi);
                                if (rat_v[hu0.ra] && rat_tag[hu0.ra] == head0)
                                    rat_v[hu0.ra] <= 1'b0;
                            end
                            if (he0.vfp_wr) begin
                                vfp_s[hu0.vfp_vd] <= he0.res_lo;
                                if (vrat_v[hu0.vfp_vd] && vrat_tag[hu0.vfp_vd] == head0)
                                    vrat_v[hu0.vfp_vd] <= 1'b0;
                            end
                            if (he0.fpscr_wr) fpscr_nzcv <= he0.res_fpscr_nzcv;
                            if (hu0.set_flags && !(hu0.rd_write && hu0.rd == 4'd15)) begin
                                cpsr_nzcv <= he0.res_nzcv;
                                if (frat_v && frat_tag == head0) frat_v <= 1'b0;
                            end
                            if (hu0.uclass == UOP_MISC) cpsr_q <= he0.res_q;

                            if (hu0.uclass == UOP_BRANCH || hu0.uclass == UOP_BX) begin
                                logic [4:0] u_pht_idx;
                                u_pht_idx = hu0.pc[6:2] ^ bp_ghr;
                                if (hu0.branch_link) begin
                                    write_arch_gpr(4'd14, cpsr_mode, he0.res_lo);
                                    if (rat_v[14] && rat_tag[14] == head0) rat_v[14] <= 1'b0;
                                end
                                if (hu0.uclass == UOP_BRANCH) begin
                                    if (he0.is_ctrl_redirect) begin
                                        if (bp_pht[u_pht_idx] != 2'b11) bp_pht[u_pht_idx] <= bp_pht[u_pht_idx] + 2'd1;
                                        bp_btb_valid[hu0.pc[4:2]]  <= 1'b1;
                                        bp_btb_tag[hu0.pc[4:2]]    <= hu0.pc[31:5];
                                        bp_btb_target[hu0.pc[4:2]] <= he0.target_pc;
                                    end else begin
                                        if (bp_pht[u_pht_idx] != 2'b00) bp_pht[u_pht_idx] <= bp_pht[u_pht_idx] - 2'd1;
                                    end
                                    bp_ghr <= {bp_ghr[3:0], he0.is_ctrl_redirect};
                                end
                                if ((he0.target_pc == he0.pred_pc) && (he0.target_t == cpsr_t)) begin
                                    perf_bp_hits <= perf_bp_hits + 32'd1;
                                    arch_pc      <= he0.target_pc;
                                end else begin
                                    cpsr_t <= he0.target_t; cpsr_it <= 8'h00;
                                    flush_ooo_pipeline(he0.target_pc);
                                    pipeline_flushed = 1'b1;
                                end
                            end else if (he0.is_ctrl_redirect) begin
                                if (he0.spsr_restore) begin
                                    apply_psr(rfe_cpsr_latch);
                                    excl_armed <= 1'b0;
                                end else begin
                                    cpsr_t  <= he0.target_t;
                                    cpsr_it <= 8'h00;
                                end
                                flush_ooo_pipeline(he0.target_pc);
                                pipeline_flushed = 1'b1;
                            end
                        end
                    end else begin
                        if (hu0.rd_write && hu0.rd < 4'd15 && rat_v[hu0.rd] && rat_tag[hu0.rd] == head0) rat_v[hu0.rd] <= 1'b0;
                        if (hu0.uclass == UOP_VFP && vrat_v[hu0.vfp_vd] && vrat_tag[hu0.vfp_vd] == head0) vrat_v[hu0.vfp_vd] <= 1'b0;
                        if (hu0.set_flags && frat_v && frat_tag == head0) frat_v <= 1'b0;
                        if (he0.pred_pc != he0.seq_pc) begin
                            flush_ooo_pipeline(he0.seq_pc);
                            pipeline_flushed = 1'b1;
                        end
                    end

                    // ---------------------------------------------------------
                    // Second Commit Slot (Head 1): Retire 2nd Ready Instruction!
                    // ---------------------------------------------------------
                    he1 = rob[head1];
                    hu1 = he1.uop;
                    if (!pipeline_flushed && !it_is_active(cpsr_it) &&
                        rob_count >= 4'd2 && he1.busy && he1.ready &&
                        !he1.fault && !is_serializing(hu1, vfp_hw_ready) && (hu1.uclass != UOP_BX)) begin

                        num_retired       = 2'd2;
                        perf_dual_retires <= perf_dual_retires + 32'd1;
                        rob[head1].busy   <= 1'b0;
                        arch_pc           <= he1.seq_pc;

                        if (he1.cond_pass) begin
                            if (hu1.rd_write && hu1.rd < 4'd15) begin
                                write_arch_gpr(hu1.rd, cpsr_mode, he1.res_lo);
                                if (rat_v[hu1.rd] && rat_tag[hu1.rd] == head1)
                                    rat_v[hu1.rd] <= 1'b0;
                            end
                            if (hu1.uclass == UOP_MULL) begin
                                write_arch_gpr(hu1.ra, cpsr_mode, he1.res_hi);
                                if (rat_v[hu1.ra] && rat_tag[hu1.ra] == head1)
                                    rat_v[hu1.ra] <= 1'b0;
                            end
                            if (he1.vfp_wr) begin
                                vfp_s[hu1.vfp_vd] <= he1.res_lo;
                                if (vrat_v[hu1.vfp_vd] && vrat_tag[hu1.vfp_vd] == head1)
                                    vrat_v[hu1.vfp_vd] <= 1'b0;
                            end
                            if (he1.fpscr_wr) fpscr_nzcv <= he1.res_fpscr_nzcv;
                            if (hu1.set_flags) begin
                                cpsr_nzcv <= he1.res_nzcv;
                                if (frat_v && frat_tag == head1) frat_v <= 1'b0;
                            end
                            if (hu1.uclass == UOP_MISC) cpsr_q <= he1.res_q;

                            if (hu1.uclass == UOP_BRANCH) begin
                                logic [4:0] u_pht1;
                                logic       curr_g0;
                                curr_g0 = (hu0.uclass == UOP_BRANCH && he0.cond_pass);
                                u_pht1  = hu1.pc[6:2] ^ (curr_g0 ? {bp_ghr[3:0], he0.is_ctrl_redirect} : bp_ghr);
                                if (hu1.branch_link) begin
                                    write_arch_gpr(4'd14, cpsr_mode, he1.res_lo);
                                    if (rat_v[14] && rat_tag[14] == head1) rat_v[14] <= 1'b0;
                                end
                                if (he1.is_ctrl_redirect) begin
                                    if (bp_pht[u_pht1] != 2'b11) bp_pht[u_pht1] <= bp_pht[u_pht1] + 2'd1;
                                    bp_btb_valid[hu1.pc[4:2]]  <= 1'b1;
                                    bp_btb_tag[hu1.pc[4:2]]    <= hu1.pc[31:5];
                                    bp_btb_target[hu1.pc[4:2]] <= he1.target_pc;
                                end else begin
                                    if (bp_pht[u_pht1] != 2'b00) bp_pht[u_pht1] <= bp_pht[u_pht1] - 2'd1;
                                end
                                bp_ghr <= curr_g0 ? {bp_ghr[2:0], he0.is_ctrl_redirect, he1.is_ctrl_redirect} :
                                                    {bp_ghr[3:0], he1.is_ctrl_redirect};

                                if ((he1.target_pc == he1.pred_pc) && (he1.target_t == cpsr_t)) begin
                                    perf_bp_hits <= perf_bp_hits + 32'd1 + ((hu0.uclass == UOP_BRANCH && he0.target_pc == he0.pred_pc) ? 32'd1 : 32'd0);
                                    arch_pc      <= he1.target_pc;
                                end else begin
                                    cpsr_t <= he1.target_t; cpsr_it <= 8'h00;
                                    flush_ooo_pipeline(he1.target_pc);
                                    pipeline_flushed = 1'b1;
                                end
                            end
                        end else begin
                            if (hu1.rd_write && hu1.rd < 4'd15 && rat_v[hu1.rd] && rat_tag[hu1.rd] == head1) rat_v[hu1.rd] <= 1'b0;
                            if (hu1.uclass == UOP_VFP && vrat_v[hu1.vfp_vd] && vrat_tag[hu1.vfp_vd] == head1) vrat_v[hu1.vfp_vd] <= 1'b0;
                            if (hu1.set_flags && frat_v && frat_tag == head1) frat_v <= 1'b0;
                            if (he1.pred_pc != he1.seq_pc) begin
                                flush_ooo_pipeline(he1.seq_pc);
                                pipeline_flushed = 1'b1;
                            end
                        end
                    end
                end

                perf_instret <= perf_instret + {30'd0, num_retired};
            end

            // -----------------------------------------------------------------
            // Stage G: 2-Wide Superscalar Fetch -> Tomasulo Rename -> ROB Dispatch
            // -----------------------------------------------------------------
            if (!pipeline_flushed && !irq_pending && if_tlb_hit && !if_tlb_fault && !if_ptw_fault && if_data_valid) begin
                logic [2:0] tail0, tail1;
                logic       rob_has_serial, ser0_ok, can_disp0, can_disp1;
                tail0          = rob_tail;
                tail1          = rob_tail + 3'd1;
                rob_has_serial = (rob_count > 4'd0) && rob[rob_head].busy && is_serializing(rob[rob_head].uop, vfp_hw_ready);
                ser0_ok        = !is_serializing(fe_uop0, vfp_hw_ready) && !it_is_active(cpsr_it);
                can_disp0      = !rob_has_serial && (rob_count < 4'd7) && (ser0_ok || (rob_count == 4'd0 && num_retired == 2'd0));
                can_disp1      = can_disp0 && ser0_ok && (rob_count <= 4'd5) &&
                                 slot1_fetch_valid && !is_serializing(fe_uop1, vfp_hw_ready) &&
                                 !bp_pred_taken0 && (fe_uop0.uclass != UOP_BX);

                if (can_disp0) begin
                    logic [31:0] spec_next0, spec_next1;
                    rob_entry_t  ne0, ne1;

                    spec_next0     = bp_pred_taken0 ? bp_pred_target0 : pc_slot1;
                    spec_next1     = bp_pred_taken1 ? bp_pred_target1 : pc_after_s1;
                    num_dispatched = can_disp1 ? 2'd2 : 2'd1;
                    fetch_pc       <= can_disp1 ? spec_next1 : spec_next0;

                    // ---------------- Slot 0 Rename & Dispatch ----------------
                    ne0         = '0;
                    ne0.busy    = 1'b1;
                    ne0.uop     = fe_uop0;
                    ne0.seq_pc  = pc_slot1;
                    ne0.pred_pc = spec_next0;

                    if (fe_uop0.rn == 4'd15) begin
                        ne0.rn_rdy = 1'b1;
                        ne0.rn_val = (cpsr_t && (fe_uop0.uclass == UOP_LOAD || (fe_uop0.uclass == UOP_ALU && fe_uop0.alu_op == ALU_ADD))) ?
                                     ((fetch_pc + 32'd4) & 32'hFFFF_FFFC) : (fetch_pc + (cpsr_t ? 32'd4 : 32'd8));
                    end else if (rat_v[fe_uop0.rn]) begin
                        logic [2:0] t; t = rat_tag[fe_uop0.rn];
                        if (cdb0_v && t == cdb0_tag)      begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb0_val; end
                        else if (cdb1_v && t == cdb1_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb1_val; end
                        else if (cdb2_v && t == cdb2_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb2_val; end
                        else if (cdb3_v && t == cdb3_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb3_val; end
                        else if (rob[t].ready)            begin ne0.rn_rdy = 1'b1; ne0.rn_val = rob[t].res_lo; end
                        else                              begin ne0.rn_rdy = 1'b0; ne0.rn_tag = t; end
                    end else begin
                        ne0.rn_rdy = 1'b1;
                        ne0.rn_val = read_banked_gpr(fe_uop0.rn, cpsr_mode, cpsr_t, fetch_pc);
                    end

                    if (fe_uop0.uclass == UOP_VFP) begin
                        if (vrat_v[fe_uop0.vfp_vn]) begin
                            logic [2:0] t; t = vrat_tag[fe_uop0.vfp_vn];
                            if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.vn_rdy = 1'b1; ne0.vn_val = cdb2_val; end
                            else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.vn_rdy = 1'b1; ne0.vn_val = cdb3_val; end
                            else if (rob[t].ready)                begin ne0.vn_rdy = 1'b1; ne0.vn_val = rob[t].res_lo; end
                            else                                  begin ne0.vn_rdy = 1'b0; ne0.vn_tag = t; end
                        end else begin ne0.vn_rdy = 1'b1; ne0.vn_val = vfp_s[fe_uop0.vfp_vn]; end

                        if (vrat_v[fe_uop0.vfp_vm]) begin
                            logic [2:0] t; t = vrat_tag[fe_uop0.vfp_vm];
                            if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb2_val; end
                            else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb3_val; end
                            else if (rob[t].ready)                begin ne0.rm_rdy = 1'b1; ne0.rm_val = rob[t].res_lo; end
                            else                                  begin ne0.rm_rdy = 1'b0; ne0.rm_tag = t; end
                        end else begin ne0.rm_rdy = 1'b1; ne0.rm_val = vfp_s[fe_uop0.vfp_vm]; end

                        if (vrat_v[fe_uop0.vfp_vd]) begin
                            logic [2:0] t; t = vrat_tag[fe_uop0.vfp_vd];
                            if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb2_val; end
                            else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb3_val; end
                            else if (rob[t].ready)                begin ne0.ra_rdy = 1'b1; ne0.ra_val = rob[t].res_lo; end
                            else                                  begin ne0.ra_rdy = 1'b0; ne0.ra_tag = t; end
                        end else begin ne0.ra_rdy = 1'b1; ne0.ra_val = vfp_s[fe_uop0.vfp_vd]; end
                    end else begin
                        ne0.vn_rdy = 1'b1;
                        if (fe_uop0.use_imm) begin
                            ne0.rm_rdy = 1'b1; ne0.rm_val = fe_uop0.imm32;
                        end else if (fe_uop0.rm == 4'd15) begin
                            ne0.rm_rdy = 1'b1; ne0.rm_val = fetch_pc + (cpsr_t ? 32'd4 : 32'd8);
                        end else if (rat_v[fe_uop0.rm]) begin
                            logic [2:0] t; t = rat_tag[fe_uop0.rm];
                            if (cdb0_v && t == cdb0_tag)      begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb0_val; end
                            else if (cdb1_v && t == cdb1_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb1_val; end
                            else if (cdb2_v && t == cdb2_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb2_val; end
                            else if (cdb3_v && t == cdb3_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb3_val; end
                            else if (rob[t].ready)            begin ne0.rm_rdy = 1'b1; ne0.rm_val = rob[t].res_lo; end
                            else                              begin ne0.rm_rdy = 1'b0; ne0.rm_tag = t; end
                        end else begin
                            ne0.rm_rdy = 1'b1;
                            ne0.rm_val = read_banked_gpr(fe_uop0.rm, cpsr_mode, cpsr_t, fetch_pc);
                        end

                        begin
                            logic [3:0] ra0;
                            ra0 = (fe_uop0.cond != 4'hE && fe_uop0.rd_write &&
                                   !(fe_uop0.uclass inside {UOP_STORE, UOP_MUL, UOP_MULL, UOP_BITFIELD}) && !fe_uop0.sh_by_reg) ?
                                   fe_uop0.rd : fe_uop0.ra;
                            if (ra0 == 4'd15) begin
                                ne0.ra_rdy = 1'b1; ne0.ra_val = fetch_pc + (cpsr_t ? 32'd4 : 32'd8);
                            end else if (rat_v[ra0]) begin
                                logic [2:0] t; t = rat_tag[ra0];
                                if (cdb0_v && t == cdb0_tag)      begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb0_val; end
                                else if (cdb1_v && t == cdb1_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb1_val; end
                                else if (cdb2_v && t == cdb2_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb2_val; end
                                else if (cdb3_v && t == cdb3_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb3_val; end
                                else if (rob[t].ready)            begin ne0.ra_rdy = 1'b1; ne0.ra_val = rob[t].res_lo; end
                                else                              begin ne0.ra_rdy = 1'b0; ne0.ra_tag = t; end
                            end else begin
                                ne0.ra_rdy = 1'b1;
                                ne0.ra_val = read_banked_gpr(ra0, cpsr_mode, cpsr_t, fetch_pc);
                            end
                        end
                    end

                    begin
                        logic nf0;
                        nf0 = (fe_uop0.cond != 4'hE) || fe_uop0.set_flags ||
                              (fe_uop0.uclass == UOP_ALU && ((fe_uop0.alu_op inside {ALU_ADC, ALU_SBC, ALU_RSC}) || fe_uop0.is_rrx));
                        if (!nf0 || !frat_v) begin
                            ne0.flg_rdy = 1'b1; ne0.flg_val = cpsr_nzcv;
                        end else begin
                            if (cdb0_flg_v && frat_tag == cdb0_tag)      begin ne0.flg_rdy = 1'b1; ne0.flg_val = cdb0_flg; end
                            else if (cdb1_flg_v && frat_tag == cdb1_tag) begin ne0.flg_rdy = 1'b1; ne0.flg_val = cdb1_flg; end
                            else if (cdb2_flg_v && frat_tag == cdb2_tag) begin ne0.flg_rdy = 1'b1; ne0.flg_val = cdb2_flg; end
                            else if (rob[frat_tag].ready)                begin ne0.flg_rdy = 1'b1; ne0.flg_val = rob[frat_tag].res_nzcv; end
                            else                                         begin ne0.flg_rdy = 1'b0; ne0.flg_tag = frat_tag; end
                        end
                    end

                    rob[tail0] <= ne0;

                    if (fe_uop0.rd_write && fe_uop0.rd < 4'd15) begin rat_v[fe_uop0.rd] <= 1'b1; rat_tag[fe_uop0.rd] <= tail0; end
                    if (fe_uop0.uclass == UOP_MULL && fe_uop0.ra < 4'd15) begin rat_v[fe_uop0.ra] <= 1'b1; rat_tag[fe_uop0.ra] <= tail0; end
                    if (fe_uop0.branch_link) begin rat_v[14] <= 1'b1; rat_tag[14] <= tail0; end
                    if (vfp_hw_ready && u_writes_vfp(fe_uop0, fe_uop0.vfp_vd)) begin vrat_v[fe_uop0.vfp_vd] <= 1'b1; vrat_tag[fe_uop0.vfp_vd] <= tail0; end
                    if (fe_uop0.set_flags && !(fe_uop0.uclass == UOP_VFP && fe_uop0.vfp_op == VFP_MRS)) begin frat_v <= 1'b1; frat_tag <= tail0; end

                    // ---------------- Slot 1 Co-Rename & Co-Dispatch ----------------
                    if (can_disp1) begin
                        ne1         = '0;
                        ne1.busy    = 1'b1;
                        ne1.uop     = fe_uop1;
                        ne1.seq_pc  = pc_after_s1;
                        ne1.pred_pc = spec_next1;

                        if (fe_uop1.rn == 4'd15) begin
                            ne1.rn_rdy = 1'b1;
                            ne1.rn_val = (cpsr_t && (fe_uop1.uclass == UOP_LOAD || (fe_uop1.uclass == UOP_ALU && fe_uop1.alu_op == ALU_ADD))) ?
                                         ((pc_slot1 + 32'd4) & 32'hFFFF_FFFC) : (pc_slot1 + (cpsr_t ? 32'd4 : 32'd8));
                        end else if (u_writes_gpr(fe_uop0, fe_uop1.rn)) begin
                            ne1.rn_rdy = 1'b0; ne1.rn_tag = tail0;
                        end else if (rat_v[fe_uop1.rn]) begin
                            logic [2:0] t; t = rat_tag[fe_uop1.rn];
                            if (cdb0_v && t == cdb0_tag)      begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb0_val; end
                            else if (cdb1_v && t == cdb1_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb1_val; end
                            else if (cdb2_v && t == cdb2_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb2_val; end
                            else if (cdb3_v && t == cdb3_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb3_val; end
                            else if (rob[t].ready)            begin ne1.rn_rdy = 1'b1; ne1.rn_val = rob[t].res_lo; end
                            else                              begin ne1.rn_rdy = 1'b0; ne1.rn_tag = t; end
                        end else begin
                            ne1.rn_rdy = 1'b1;
                            ne1.rn_val = read_banked_gpr(fe_uop1.rn, cpsr_mode, cpsr_t, pc_slot1);
                        end

                        if (fe_uop1.uclass == UOP_VFP) begin
                            if (u_writes_vfp(fe_uop0, fe_uop1.vfp_vn)) begin
                                ne1.vn_rdy = 1'b0; ne1.vn_tag = tail0;
                            end else if (vrat_v[fe_uop1.vfp_vn]) begin
                                logic [2:0] t; t = vrat_tag[fe_uop1.vfp_vn];
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.vn_rdy = 1'b1; ne1.vn_val = cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.vn_rdy = 1'b1; ne1.vn_val = cdb3_val; end
                                else if (rob[t].ready)                begin ne1.vn_rdy = 1'b1; ne1.vn_val = rob[t].res_lo; end
                                else                                  begin ne1.vn_rdy = 1'b0; ne1.vn_tag = t; end
                            end else begin ne1.vn_rdy = 1'b1; ne1.vn_val = vfp_s[fe_uop1.vfp_vn]; end

                            if (u_writes_vfp(fe_uop0, fe_uop1.vfp_vm)) begin
                                ne1.rm_rdy = 1'b0; ne1.rm_tag = tail0;
                            end else if (vrat_v[fe_uop1.vfp_vm]) begin
                                logic [2:0] t; t = vrat_tag[fe_uop1.vfp_vm];
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb3_val; end
                                else if (rob[t].ready)                begin ne1.rm_rdy = 1'b1; ne1.rm_val = rob[t].res_lo; end
                                else                                  begin ne1.rm_rdy = 1'b0; ne1.rm_tag = t; end
                            end else begin ne1.rm_rdy = 1'b1; ne1.rm_val = vfp_s[fe_uop1.vfp_vm]; end

                            if (u_writes_vfp(fe_uop0, fe_uop1.vfp_vd)) begin
                                ne1.ra_rdy = 1'b0; ne1.ra_tag = tail0;
                            end else if (vrat_v[fe_uop1.vfp_vd]) begin
                                logic [2:0] t; t = vrat_tag[fe_uop1.vfp_vd];
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb3_val; end
                                else if (rob[t].ready)                begin ne1.ra_rdy = 1'b1; ne1.ra_val = rob[t].res_lo; end
                                else                                  begin ne1.ra_rdy = 1'b0; ne1.ra_tag = t; end
                            end else begin ne1.ra_rdy = 1'b1; ne1.ra_val = vfp_s[fe_uop1.vfp_vd]; end
                        end else begin
                            ne1.vn_rdy = 1'b1;
                            if (fe_uop1.use_imm) begin
                                ne1.rm_rdy = 1'b1; ne1.rm_val = fe_uop1.imm32;
                            end else if (fe_uop1.rm == 4'd15) begin
                                ne1.rm_rdy = 1'b1; ne1.rm_val = pc_slot1 + (cpsr_t ? 32'd4 : 32'd8);
                            end else if (u_writes_gpr(fe_uop0, fe_uop1.rm)) begin
                                ne1.rm_rdy = 1'b0; ne1.rm_tag = tail0;
                            end else if (rat_v[fe_uop1.rm]) begin
                                logic [2:0] t; t = rat_tag[fe_uop1.rm];
                                if (cdb0_v && t == cdb0_tag)      begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb0_val; end
                                else if (cdb1_v && t == cdb1_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb1_val; end
                                else if (cdb2_v && t == cdb2_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb2_val; end
                                else if (cdb3_v && t == cdb3_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb3_val; end
                                else if (rob[t].ready)            begin ne1.rm_rdy = 1'b1; ne1.rm_val = rob[t].res_lo; end
                                else                              begin ne1.rm_rdy = 1'b0; ne1.rm_tag = t; end
                            end else begin
                                ne1.rm_rdy = 1'b1;
                                ne1.rm_val = read_banked_gpr(fe_uop1.rm, cpsr_mode, cpsr_t, pc_slot1);
                            end

                            begin
                                logic [3:0] ra1;
                                ra1 = (fe_uop1.cond != 4'hE && fe_uop1.rd_write &&
                                       !(fe_uop1.uclass inside {UOP_STORE, UOP_MUL, UOP_MULL, UOP_BITFIELD}) && !fe_uop1.sh_by_reg) ?
                                       fe_uop1.rd : fe_uop1.ra;
                                if (ra1 == 4'd15) begin
                                    ne1.ra_rdy = 1'b1; ne1.ra_val = pc_slot1 + (cpsr_t ? 32'd4 : 32'd8);
                                end else if (u_writes_gpr(fe_uop0, ra1)) begin
                                    ne1.ra_rdy = 1'b0; ne1.ra_tag = tail0;
                                end else if (rat_v[ra1]) begin
                                    logic [2:0] t; t = rat_tag[ra1];
                                    if (cdb0_v && t == cdb0_tag)      begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb0_val; end
                                    else if (cdb1_v && t == cdb1_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb1_val; end
                                    else if (cdb2_v && t == cdb2_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb2_val; end
                                    else if (cdb3_v && t == cdb3_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb3_val; end
                                    else if (rob[t].ready)            begin ne1.ra_rdy = 1'b1; ne1.ra_val = rob[t].res_lo; end
                                    else                              begin ne1.ra_rdy = 1'b0; ne1.ra_tag = t; end
                                end else begin
                                    ne1.ra_rdy = 1'b1;
                                    ne1.ra_val = read_banked_gpr(ra1, cpsr_mode, cpsr_t, pc_slot1);
                                end
                            end
                        end

                        begin
                            logic nf1;
                            nf1 = (fe_uop1.cond != 4'hE) || fe_uop1.set_flags ||
                                  (fe_uop1.uclass == UOP_ALU && ((fe_uop1.alu_op inside {ALU_ADC, ALU_SBC, ALU_RSC}) || fe_uop1.is_rrx));
                            if (!nf1) begin
                                ne1.flg_rdy = 1'b1; ne1.flg_val = cpsr_nzcv;
                            end else if (fe_uop0.set_flags) begin
                                ne1.flg_rdy = 1'b0; ne1.flg_tag = tail0;
                            end else if (!frat_v) begin
                                ne1.flg_rdy = 1'b1; ne1.flg_val = cpsr_nzcv;
                            end else begin
                                if (cdb0_flg_v && frat_tag == cdb0_tag)      begin ne1.flg_rdy = 1'b1; ne1.flg_val = cdb0_flg; end
                                else if (cdb1_flg_v && frat_tag == cdb1_tag) begin ne1.flg_rdy = 1'b1; ne1.flg_val = cdb1_flg; end
                                else if (cdb2_flg_v && frat_tag == cdb2_tag) begin ne1.flg_rdy = 1'b1; ne1.flg_val = cdb2_flg; end
                                else if (rob[frat_tag].ready)                begin ne1.flg_rdy = 1'b1; ne1.flg_val = rob[frat_tag].res_nzcv; end
                                else                                         begin ne1.flg_rdy = 1'b0; ne1.flg_tag = frat_tag; end
                            end
                        end

                        rob[tail1] <= ne1;

                        if (fe_uop1.rd_write && fe_uop1.rd < 4'd15) begin rat_v[fe_uop1.rd] <= 1'b1; rat_tag[fe_uop1.rd] <= tail1; end
                        if (fe_uop1.uclass == UOP_MULL && fe_uop1.ra < 4'd15) begin rat_v[fe_uop1.ra] <= 1'b1; rat_tag[fe_uop1.ra] <= tail1; end
                        if (fe_uop1.branch_link) begin rat_v[14] <= 1'b1; rat_tag[14] <= tail1; end
                        if (vfp_hw_ready && u_writes_vfp(fe_uop1, fe_uop1.vfp_vd)) begin vrat_v[fe_uop1.vfp_vd] <= 1'b1; vrat_tag[fe_uop1.vfp_vd] <= tail1; end
                        if (fe_uop1.set_flags) begin frat_v <= 1'b1; frat_tag <= tail1; end
                    end
                end
            end

            // Update ROB Pointers & Occupancy
            if (!pipeline_flushed) begin
                rob_head  <= rob_head + {1'b0, num_retired};
                rob_tail  <= rob_tail + {1'b0, num_dispatched};
                rob_count <= rob_count + {2'b00, num_dispatched} - {2'b00, num_retired};
            end
        end
    end

    assign dbg_pc   = arch_pc;
    assign dbg_cpsr = {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 1'b0, cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
    assign dbg_r0   = usr_r[0];
    assign dbg_r1   = usr_r[1];
    assign dbg_r2   = usr_r[2];
    assign dbg_r3   = usr_r[3];
    assign dbg_s0   = vfp_s[0];
    assign dbg_s1   = vfp_s[1];
    assign dbg_s2   = vfp_s[2];
    assign dbg_dfsr = cp15_dfsr;
    assign dbg_dfar = cp15_dfar;

endmodule
