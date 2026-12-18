`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0Performance (Legv7Max)
// Module:  radix_max0_perf_core
// Clean-Room Cortex-A7-Class Restricted Dual-Decode + In-Order Partial
// Dual-Issue Cache-Coherent Symmetric Multiprocessor Application Processor Core
//
// Architectural & Microarchitectural Highlights (PATENT_EPOCH = 2026):
// - Full Legv7Max A32 + T16/T32 Thumb-2 Interworking ISA (-mcpu=cortex-a7)
// - 96-Bit (3-Word) Zero-Bubble Fetch Window + Asymmetric Restricted Dual-Decoder
// - In-Order Partial Dual-Issue Scoreboard & Asymmetric Execution Pipes:
//     * Pipe 0: Full Integer / Barrel-Shift / Bitfield / Sat / MAC / HW SDIV&UDIV
//     * Pipe 1: Lightweight Integer / Shift / Bitfield / Extend ALU (0 DSPs!)
//     * 1-Cycle MOVW Rd,#lo + MOVT Rd,#hi Same-Register Forwarding / Fusion
//     * Dedicated Branch Folding / Dual-Issue Pipe (B, B<cond>, BL, BLX, CBZ/CBNZ)
//     * Single Coherent 64-Line Write-Through L1 D$ / LSU Pipe (Slot 0 OR Slot 1)
//     * Single 32-Register IEEE-754 RNE VFPv3-D16 FP32 Pipe (Slot 0 OR Slot 1)
// - Full 2-Level VMSAv7 MMU:
//     * TTBR0 + TTBR1 + TTBCR (TTBCR.N user/kernel split, PD0/PD1)
//     * 8-Entry ASID & nG-Tagged Unified TLB (1MB Sections + 4KB Small Pages)
//     * 16-Domain DACR (NoAccess, Client, Manager), DFSR/DFAR, IFSR/IFAR, VBAR
//     * TPIDRURW / TPIDRURO / TPIDRPRW Thread-Local Storage & PMU (PMCCNTR/PMXEVCNTR)
// - MIDR = 0x4C0F_C075 ('L', v7, 0xC07 Radix-Max0Performance, r0p5)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_perf_core
    import legv7_pkg::*;
#(
    parameter int          CORE_ID      = 0,
    parameter int          NUM_CORES    = 2,
    parameter int          PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC     = 32'h0000_0000,
    parameter logic [31:0] PERIPHBASE   = 32'h1F00_0000,
    parameter bit          ENABLE_VFP        = 1'b1,
    parameter bit          ALLOW_HW_DIV      = 1'b1,
    parameter bit          ENABLE_DUAL_ISSUE = 1'b1,
    parameter bit          COMPACT = 1'b0
)(
    input  logic        clk,
    input  logic        rst_n,

    // 96-Bit (3-Word) Physical Instruction Fetch Bus
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,
    input  logic [31:0] ibus_rdata2,

    // Coherent Cluster Data & Hardware Page-Table-Walker Bus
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
    input  logic        snoop_valid   = 1'b0,
    input  logic [31:2] snoop_paddr   = 30'd0,
    input  logic        scu_inv_all   = 1'b0,

    // Interrupts (LegDIC Banked CPU Interface) & SMP Event Bus
    input  logic        ext_irq       = 1'b0,
    input  logic        ext_fiq       = 1'b0,
    input  logic        event_in      = 1'b0,
    output logic        sev_out,

    // Hardware Telemetry & Lockstep Verification Commit Hooks
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic        dbg_dual_retired,
    output logic [1:0]  dbg_retire_cnt,
    output logic        dbg_trap_event,
    output logic [31:0] dbg_exec_pc0,
    output logic [31:0] dbg_exec_pc1,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_issues,
    output logic [31:0] perf_dcache_hits,
    output logic [31:0] perf_snoop_inv,
    output logic [31:0] perf_tlb_walks
);

    localparam logic [3:0] XMISC_EXT = 4'd13;
    localparam logic [3:0] XMISC_SAT = 4'd14;

    // -------------------------------------------------------------------------
    // 1. 8-Mode Banked Register File, CPSR/SPSR & 32-Register VFPv3-D16 Bank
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
    logic        cpsr_a, cpsr_i, cpsr_f, cpsr_t;
    arm_mode_e   cpsr_mode;
    logic [31:0] spsr_fiq, spsr_irq, spsr_svc, spsr_abt, spsr_und, spsr_mon;

    logic [31:0] vfp_s [0:31];
    logic [3:0]  fpscr_nzcv;
    logic [27:0] fpscr_low;
    logic [31:0] vfp_fpexc;

    logic        excl_armed;
    logic [3:0] excl_access;
    logic [31:2] excl_addr_local;
    logic        event_reg;

    // Post-Slot-0 mid-pair commit trace registers (for QEMU instruction-by-instruction lockstep)
    logic [31:0] dbg_s0_psr;
    logic        dbg_s0_we0, dbg_s0_we1;
    logic [3:0]  dbg_s0_wa0, dbg_s0_wa1;
    logic [31:0] dbg_s0_wd0, dbg_s0_wd1;
    logic        dbg_s0_vfp_we;
    logic [4:0]  dbg_s0_vfp_wa;
    logic [31:0] dbg_s0_vfp_wd;
    logic [3:0]  dbg_s0_fpscr_nzcv;

    // CP15 System Control, VMSAv7 MMU, Thread ID & PMU Registers
    logic [31:0] cp15_sctlr;       // [0]=M, [2]=C, [11]=Z, [12]=I, [13]=V, [30]=TE
    logic [31:0] cp15_actlr;       // [6]=SMP, [0]=FW
    logic [31:0] cp15_cpacr;       // [23:20]=cp11/cp10
    logic [31:0] cp15_scr;
    logic [31:0] cp15_ttbr0;
    logic [31:0] cp15_ttbr1;
    logic [31:0] cp15_ttbcr;       // [2:0]=N, [4]=PD0, [5]=PD1
    logic [31:0] cp15_dacr;        // 16 x 2-bit domains
    logic [31:0] cp15_dfsr, cp15_ifsr;
    logic [31:0] cp15_dfar, cp15_ifar;
    logic [31:0] cp15_vbar;
    logic [31:0] cp15_contextidr;  // [7:0]=ASID
    logic [31:0] cp15_tpidrurw;
    logic [31:0] cp15_tpidruro;
    logic [31:0] cp15_tpidrprw;
    logic [31:0] cp15_pmcr;        // [0]=E
    logic [31:0] cp15_pmcntenset;
    logic [31:0] cp15_pmselr;
    logic [31:0] cp15_pmxevtyper;
    logic [31:0] cp15_pmuserenr;
    logic [31:0] cp15_pmccntr;
    logic [31:0] cp15_pmxevcntr;

    assign smp_coherent_en = cp15_sctlr[2] & cp15_actlr[6];

    function automatic logic [31:0] pack_cpsr();
        return {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 1'b0, cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
    endfunction

    assign dbg_pc   = pc;
    assign dbg_cpsr = {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 1'b0, cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};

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

    function automatic logic [31:0] read_gpr_at(
        input logic [3:0]  idx,
        input arm_mode_e   m,
        input logic        t_bit,
        input logic [31:0] cur_pc
    );
        if (idx == 4'd15) return cur_pc + (t_bit ? 32'd4 : 32'd8);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) return fiq_r[idx];
        if (idx == 4'd13) begin
            case (m)
                MODE_SVC: return svc_sp;
                MODE_IRQ: return irq_sp;
                MODE_ABT: return abt_sp;
                MODE_UND: return und_sp;
                MODE_MON: return mon_sp;
                default:  return usr_r[13];
            endcase
        end
        if (idx == 4'd14) begin
            case (m)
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

    function automatic logic [31:0] read_gpr(input logic [3:0] idx);
        return read_gpr_at(idx, cpsr_mode, cpsr_t, pc);
    endfunction

    task automatic write_banked_gpr_mode(input logic [3:0] idx, input arm_mode_e m, input logic [31:0] val);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) begin
            fiq_r[idx] <= val;
        end else if (idx == 4'd13) begin
            case (m)
                MODE_SVC: svc_sp <= val;
                MODE_IRQ: irq_sp <= val;
                MODE_ABT: abt_sp <= val;
                MODE_UND: und_sp <= val;
                MODE_MON: mon_sp <= val;
                default:  usr_r[13] <= val;
            endcase
        end else if (idx == 4'd14) begin
            case (m)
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

    task automatic write_banked_gpr(input logic [3:0] idx, input logic [31:0] val);
        write_banked_gpr_mode(idx, cpsr_mode, val);
    endtask

    task automatic unpack_to_cpsr(input logic [31:0] sp_v);
        cpsr_nzcv <= sp_v[31:28];
        cpsr_q    <= sp_v[27];
        cpsr_it   <= {sp_v[15:10], sp_v[26:25]};
        cpsr_a    <= sp_v[8];
        cpsr_i    <= sp_v[7];
        cpsr_f    <= sp_v[6];
        cpsr_t    <= sp_v[5];
        cpsr_mode <= arm_mode_e'(sp_v[4:0]);
    endtask

    function automatic logic [31:0] exc_vec_base();
        return cp15_sctlr[13] ? 32'hFFFF_0000 : cp15_vbar;
    endfunction

    function automatic logic vfp_access_ok();
        logic [1:0] cp10_perm;
        if (!ENABLE_VFP) return 1'b0;
        cp10_perm = cp15_cpacr[21:20];
        if (cp10_perm == 2'b00 || cp10_perm == 2'b10) return 1'b0;
        if (cp10_perm == 2'b01 && cpsr_mode == MODE_USR) return 1'b0;
        return 1'b1;
    endfunction

    // -------------------------------------------------------------------------
    // 2. 8-Entry ASID-Tagged Unified VMSAv7 TLB & 64-Line Write-Through L1 D$
    // -------------------------------------------------------------------------
    localparam int TLB_ENTRIES  = COMPACT ? 4 : 8;
    localparam int DC_BITS = COMPACT ? 4 : 6;
    initial if (COMPACT && ENABLE_DUAL_ISSUE) $fatal(1, "Compact core requires single issue");
    localparam int DCACHE_LINES = 1 << DC_BITS;

    logic        tlb_valid   [0:TLB_ENTRIES-1];
    logic        tlb_is_sec  [0:TLB_ENTRIES-1]; // 1 = 1MB Section, 0 = 4KB Small Page
    logic        tlb_ng      [0:TLB_ENTRIES-1]; // 1 = Non-Global (ASID-matched), 0 = Global
    logic [7:0]  tlb_asid    [0:TLB_ENTRIES-1];
    logic [19:0] tlb_vpn     [0:TLB_ENTRIES-1];
    logic [19:0] tlb_ppn     [0:TLB_ENTRIES-1];
    logic [3:0]  tlb_domain  [0:TLB_ENTRIES-1];
    logic [2:0]  tlb_ap      [0:TLB_ENTRIES-1];
    logic        tlb_xn      [0:TLB_ENTRIES-1];
    logic        tlb_c_bit   [0:TLB_ENTRIES-1];
    logic [$clog2(TLB_ENTRIES)-1:0] tlb_repl_ptr;

    logic        dcache_valid [0:DCACHE_LINES-1];
    logic [29-DC_BITS:0] dcache_tag   [0:DCACHE_LINES-1];
    logic [31:0] dcache_data  [0:DCACHE_LINES-1];

    // VMSAv7 TTBR0 / TTBR1 Split Address Calculation (ARMv7-A B3.5.4)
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

    function automatic logic ptw_pd_disabled(input logic [31:0] va);
        return ptw_uses_ttbr1(va) ? cp15_ttbcr[5] : cp15_ttbcr[4];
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

    function automatic void mmu_lookup(
        input  logic [31:0] vaddr,
        input  logic        is_write,
        input  logic        is_ifetch,
        output logic        hit,
        output logic        fault,
        output logic [4:0]  fs,
        output logic [3:0]  dom,
        output logic [31:0] paddr,
        output logic        cacheable
    );
        logic       is_priv;
        logic [1:0] dom_ctrl;
        logic       perm_ok;
        is_priv   = (cpsr_mode != MODE_USR);
        hit       = 1'b0;
        fault     = 1'b0;
        fs        = 5'd0;
        dom       = 4'd0;
        paddr     = vaddr;
        cacheable = 1'b0;

        if (!cp15_sctlr[0]) begin
            hit       = 1'b1;
            paddr     = vaddr;
            cacheable = cp15_sctlr[2] && (vaddr[31:28] == 4'h2);
        end else begin
            for (int i = 0; i < TLB_ENTRIES; i++) begin
                if (tlb_valid[i] && (!tlb_ng[i] || (tlb_asid[i] == cp15_contextidr[7:0]))) begin
                    logic match;
                    match = tlb_is_sec[i] ? (tlb_vpn[i][19:8] == vaddr[31:20])
                                          : (tlb_vpn[i]       == vaddr[31:12]);
                    if (match) begin
                        hit       = 1'b1;
                        dom       = tlb_domain[i];
                        paddr     = tlb_is_sec[i] ? {tlb_ppn[i][19:8], vaddr[19:0]}
                                                  : {tlb_ppn[i],       vaddr[11:0]};
                        cacheable = cp15_sctlr[2] & tlb_c_bit[i];
                        dom_ctrl  = (cp15_dacr >> (tlb_domain[i] * 2)) & 2'b11;
                        if (dom_ctrl == 2'b00 || dom_ctrl == 2'b10) begin
                            // Domain Fault (Section 0x09 / Page 0x0B)
                            fault = 1'b1;
                            fs    = tlb_is_sec[i] ? 5'b01001 : 5'b01011;
                        end else if (dom_ctrl == 2'b01) begin
                            // Client Domain: enforce XN & AP[2:0] (Manager 2'b11 bypasses permissions!)
                            if (is_ifetch && tlb_xn[i]) begin
                                fault = 1'b1;
                                fs    = tlb_is_sec[i] ? 5'b01101 : 5'b01111;
                            end else begin
                                case (tlb_ap[i])
                                    3'b000: perm_ok = 1'b0;
                                    3'b001: perm_ok = is_priv;
                                    3'b010: perm_ok = is_priv | ~is_write;
                                    3'b011: perm_ok = 1'b1;
                                    3'b101: perm_ok = is_priv & ~is_write;
                                    3'b110,
                                    3'b111: perm_ok = ~is_write;
                                    default: perm_ok = 1'b0;
                                endcase
                                if (!perm_ok) begin
                                    fault = 1'b1;
                                    fs    = tlb_is_sec[i] ? 5'b01101 : 5'b01111;
                                end
                            end
                        end
                    end
                end
            end
        end
    endfunction

    // -------------------------------------------------------------------------
    // 3. 96-Bit Fetch Window Instruction MMU & Asymmetric Dual-Decoder
    // -------------------------------------------------------------------------
    leg_uop_t    uop0, uop1;
    logic [31:0] pc_slot1, pc_after_s1;
    logic        slot1_eligible;

    radix_max0_perf_dual_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ENABLE_VFP),
        .SECOND_SLOT  (!COMPACT)
    ) u_dual_dec (
        .ibus_rdata0    (ibus_rdata0),
        .ibus_rdata1    (ibus_rdata1),
        .ibus_rdata2    (ibus_rdata2),
        .pc             (pc),
        .cpsr_t         (cpsr_t),
        .cpsr_it        (cpsr_it),
        .cin            (cpsr_nzcv[1]),
        .uop0           (uop0),
        .uop1           (uop1),
        .pc_slot1       (pc_slot1),
        .pc_after_s1    (pc_after_s1),
        .slot1_eligible (slot1_eligible)
    );

    logic        immu0_hit, immu0_fault, immu0_cache;
    logic [4:0]  immu0_fs;
    logic [3:0]  immu0_dom;
    logic [31:0] immu0_paddr;

    logic        immu1_hit, immu1_fault, immu1_cache;
    logic [4:0]  immu1_fs;
    logic [3:0]  immu1_dom;
    logic [31:0] immu1_paddr;
    logic [31:0] s1_last_va;
    logic        immu1_contig_ok;

    always_comb begin
        mmu_lookup(pc, 1'b0, 1'b1, immu0_hit, immu0_fault, immu0_fs, immu0_dom, immu0_paddr, immu0_cache);
        s1_last_va = pc_after_s1 - 32'd2;
        mmu_lookup(s1_last_va, 1'b0, 1'b1, immu1_hit, immu1_fault, immu1_fs, immu1_dom, immu1_paddr, immu1_cache);
        // Ensure 96-bit contiguous physical fetch from immu0_paddr covers Slot 1 even across 4KB boundary
        if (!cp15_sctlr[0] || (s1_last_va[31:12] == pc[31:12]))
            immu1_contig_ok = 1'b1;
        else
            immu1_contig_ok = (immu1_paddr[31:12] == (immu0_paddr[31:12] + 20'd1));
    end

    assign ibus_paddr = {immu0_paddr[31:2], 2'b00};

    // -------------------------------------------------------------------------
    // 4. Asymmetric Execution Pipes:
    //    - Pipe 0: Full Integer / Barrel-Shift / Bitfield / Sat / MUL / MULL / DIV
    //    - Pipe 1: Lightweight Integer / Shift / Bitfield / Extend (0 DSPs, 0 DIV)
    //    - Single VFPv3-D16 IEEE-754 RNE Pipe (shared between Slot 0 & Slot 1)
    //    - Single Coherent L1 D$ / LSU Pipe (shared between Slot 0 & Slot 1)
    // -------------------------------------------------------------------------
    logic [31:0] s0_rn, s0_rm, s0_ra, s0_rdv;
    logic [31:0] alu0_raw_res, alu0_raw_hi, s0_alu_res, s0_alu_hi;
    logic [3:0]  alu0_raw_nzcv, s0_alu_nzcv;
    logic        alu0_raw_q, s0_alu_q;

    always_comb begin
        s0_rn = read_gpr_at(uop0.rn, cpsr_mode, cpsr_t, pc);
        if (cpsr_t && uop0.rn == 4'd15 &&
            (uop0.uclass == UOP_LOAD || uop0.uclass == UOP_DUAL_MEM ||
             (uop0.uclass == UOP_VFP && (uop0.vfp_op == VFP_LDR_32 || (uop0.sub_op == 4'd10 && uop0.sysm[7]))) ||
             (uop0.uclass == UOP_ALU && uop0.use_imm && (uop0.alu_op == ALU_ADD || uop0.alu_op == ALU_SUB)))) begin
            s0_rn = (pc + 32'd4) & 32'hFFFF_FFFC;
        end
        s0_rm  = read_gpr_at(uop0.rm, cpsr_mode, cpsr_t, pc);
        s0_ra  = read_gpr_at(uop0.ra, cpsr_mode, cpsr_t, pc);
        s0_rdv = read_gpr_at(uop0.rd, cpsr_mode, cpsr_t, pc);
    end

    legv7_alu_shifter #(
        .ENABLE_MUL  (1'b1),
        .ENABLE_DIV  (ALLOW_HW_DIV),
        .ENABLE_QALU (1'b1)
    ) u_alu0 (
        .uop        (uop0),
        .rn_val     (s0_rn),
        .rm_val     (s0_rm),
        .ra_val     (s0_ra),
        .nzcv_in    (cpsr_nzcv),
        .q_in       (cpsr_q),
        .res_out    (alu0_raw_res),
        .res_hi_out (alu0_raw_hi),
        .nzcv_out   (alu0_raw_nzcv),
        .q_out      (alu0_raw_q)
    );

    // Extended Misc (UXTA*/SXTA* with rotation, SSAT/USAT) & UMLAL/SMLAL helper
    function automatic logic [31:0] eval_xmisc_ext(
        input logic [4:0]  sh,
        input logic [2:0]  m3,
        input logic [31:0] rn,
        input logic [31:0] rm
    );
        logic [31:0] rot, ext;
        rot = (sh == 5'd0) ? rm : ((rm >> sh) | (rm << (6'd32 - {1'b0, sh})));
        if (m3[0]) ext = m3[1] ? {{16{rot[15]}}, rot[15:0]} : {16'd0, rot[15:0]};
        else       ext = m3[1] ? {{24{rot[7]}},  rot[7:0]}  : {24'd0, rot[7:0]};
        return m3[2] ? (rn + ext) : ext;
    endfunction

    function automatic logic [32:0] eval_ssat_usat(
        input logic        is_ssat,
        input logic [4:0]  sat_imm,
        input logic [1:0]  sh_type,
        input logic [4:0]  sh_amt,
        input logic [31:0] rm
    );
        logic [31:0]        op32;
        logic signed [63:0] sval, min_v, max_v;
        if (sh_type == 2'b10)
            op32 = (sh_amt == 5'd0) ? {32{rm[31]}} : $unsigned($signed(rm) >>> sh_amt);
        else
            op32 = rm << sh_amt;
        sval = 64'($signed(op32));
        if (is_ssat) begin
            min_v = -(64'sd1 <<< sat_imm);
            max_v =  (64'sd1 <<< sat_imm) - 64'sd1;
        end else begin
            min_v = 64'sd0;
            max_v = (64'sd1 <<< sat_imm) - 64'sd1;
        end
        if (sval < min_v)      return {1'b1, min_v[31:0]};
        else if (sval > max_v) return {1'b1, max_v[31:0]};
        else                   return {1'b0, sval[31:0]};
    endfunction

    always_comb begin
        s0_alu_res  = alu0_raw_res;
        s0_alu_hi   = alu0_raw_hi;
        s0_alu_nzcv = alu0_raw_nzcv;
        s0_alu_q    = alu0_raw_q;

        if (uop0.uclass == UOP_MISC && uop0.sub_op == XMISC_EXT) begin
            s0_alu_res = eval_xmisc_ext(uop0.sh_amt, uop0.imm32[2:0], s0_rn, s0_rm);
        end else if (uop0.uclass == UOP_MISC && uop0.sub_op == XMISC_SAT) begin
            logic [32:0] sr;
            sr         = eval_ssat_usat(uop0.is_signed, uop0.imm32[4:0], uop0.sh_type, uop0.sh_amt, s0_rm);
            s0_alu_res = sr[31:0];
            s0_alu_q   = cpsr_q | sr[32];
        end else if (uop0.uclass == UOP_MULL && uop0.sub_op[0]) begin
            logic [63:0] acc64;
            acc64     = {alu0_raw_hi, alu0_raw_res} + {s0_ra, s0_rdv};
            s0_alu_res= acc64[31:0];
            s0_alu_hi = acc64[63:32];
            if (uop0.set_flags)
                s0_alu_nzcv = {acc64[63], (acc64 == 64'd0), cpsr_nzcv[1:0]};
        end
    end

    logic cond0_pass, s0_modifies_nzcv;
    logic [3:0] s0_post_nzcv;
    logic       s0_post_q;
    assign cond0_pass       = eval_cond(uop0.cond, cpsr_nzcv);
    assign s0_modifies_nzcv = (uop0.set_flags && !(uop0.rd_write && uop0.rd == 4'd15)) ||
                              (uop0.uclass == UOP_VFP && uop0.vfp_op == VFP_MRS && uop0.set_flags);
    assign s0_post_nzcv     = (!cond0_pass) ? cpsr_nzcv :
                              ((uop0.uclass == UOP_VFP && uop0.vfp_op == VFP_MRS && uop0.set_flags) ? fpscr_nzcv :
                               (uop0.set_flags ? s0_alu_nzcv : cpsr_nzcv));
    assign s0_post_q        = cond0_pass ? s0_alu_q : cpsr_q;

    // Pipe 1 Lightweight Integer / Shift / Bitfield ALU (ENABLE_MUL=0, ENABLE_DIV=0, ENABLE_QALU=0!)
    logic [31:0] s1_rn, s1_rm, s1_ra;
    logic [31:0] alu1_raw_res, alu1_raw_hi, s1_alu_res;
    logic [3:0]  s1_alu_nzcv;
    logic        s1_alu_q;
    logic        cond1_pass;
    logic        movw_movt_fusion;

    always_comb begin
        s1_rn = read_gpr_at(uop1.rn, cpsr_mode, cpsr_t, pc_slot1);
        if (cpsr_t && uop1.rn == 4'd15 &&
            (uop1.uclass == UOP_LOAD ||
             (uop1.uclass == UOP_ALU && uop1.use_imm && (uop1.alu_op == ALU_ADD || uop1.alu_op == ALU_SUB)))) begin
            s1_rn = (pc_slot1 + 32'd4) & 32'hFFFF_FFFC;
        end
        s1_rm = read_gpr_at(uop1.rm, cpsr_mode, cpsr_t, pc_slot1);
        s1_ra = read_gpr_at(uop1.ra, cpsr_mode, cpsr_t, pc_slot1);
    end

    assign cond1_pass = eval_cond(uop1.cond, s0_post_nzcv);

    // 1-Cycle MOVW Rd, #lo + MOVT Rd, #hi Same-Register Fusion!
    assign movw_movt_fusion = (uop0.uclass == UOP_ALU && uop0.alu_op == ALU_MOV && uop0.use_imm && !uop0.set_flags &&
                               uop0.rd_write && uop0.rd < 4'd15) &&
                              (uop1.uclass == UOP_MOVT && uop1.rd == uop0.rd) &&
                              cond0_pass && cond1_pass;

    if (!COMPACT) begin : gen_second_alu
        legv7_alu_shifter #(
            .ENABLE_MUL  (1'b0),
            .ENABLE_DIV  (1'b0),
            .ENABLE_QALU (1'b0)
        ) u_alu1 (
            .uop        (uop1),
            .rn_val     (s1_rn),
            .rm_val     (s1_rm),
            .ra_val     (s1_ra),
            .nzcv_in    (s0_post_nzcv),
            .q_in       (s0_post_q),
            .res_out    (alu1_raw_res),
            .res_hi_out (alu1_raw_hi),
            .nzcv_out   (s1_alu_nzcv),
            .q_out      (s1_alu_q)
        );
    end else begin
        assign alu1_raw_res = 0;
        assign alu1_raw_hi = 0;
        assign s1_alu_nzcv = 0;
        assign s1_alu_q = 0;
    end

    always_comb begin
        if (movw_movt_fusion)
            s1_alu_res = {uop1.imm32[15:0], s0_alu_res[15:0]};
        else if (uop1.uclass == UOP_MISC && uop1.sub_op == XMISC_EXT)
            s1_alu_res = eval_xmisc_ext(uop1.sh_amt, uop1.imm32[2:0], s1_rn, s1_rm);
        else
            s1_alu_res = alu1_raw_res;
    end

    // Single Shared VFPv3-D16 Pipe (Slot 0 OR Slot 1, never both!)
    logic        s0_is_vfp, s1_is_vfp, vfp_sel_s1;
    leg_uop_t    vfp_uop_mux, vfp_exec;
    logic [31:0] fp_d, fp_n, fp_m;
    logic fp_captured;
    // Compact core cuts the instruction-fetch to FP arithmetic path.
    wire fp_capture = COMPACT && ENABLE_VFP && s0_is_vfp && cond0_pass && !fp_captured &&
        ((uop0.vfp_op inside {VFP_ADD_F32,VFP_SUB_F32,VFP_MUL_F32,VFP_MLA_F32,
                              VFP_MLS_F32,VFP_CMP_F32,VFP_CMPZ_F32,VFP_MOV_S2S}) ||
         (uop0.sub_op>=1 && uop0.sub_op<=8));
    logic [31:0] vfp_res;
    logic [3:0]  vfp_nzcv_out;
    logic [4:0]  vfp_exc_out;

    assign s0_is_vfp   = (uop0.uclass == UOP_VFP);
    assign s1_is_vfp   = (uop1.uclass == UOP_VFP);
    assign vfp_sel_s1  = !s0_is_vfp && s1_is_vfp && slot1_eligible;
    assign vfp_uop_mux = vfp_sel_s1 ? uop1 : uop0;

    generate
        if (ENABLE_VFP) begin : gen_vfp
            if (COMPACT) begin : capture_operands
                always_ff @(posedge clk) begin
                    if (fp_capture) begin
                        vfp_exec <= uop0;
                        fp_d <= vfp_s[uop0.vfp_vd];
                        fp_n <= vfp_s[uop0.vfp_vn];
                        fp_m <= vfp_s[uop0.vfp_vm];
                    end
                end
            end else begin : direct_operands
                assign vfp_exec = vfp_uop_mux;
                assign fp_d = vfp_s[vfp_uop_mux.vfp_vd];
                assign fp_n = vfp_s[vfp_uop_mux.vfp_vn];
                assign fp_m = vfp_s[vfp_uop_mux.vfp_vm];
            end
            radix_max0_perf_vfp u_vfp (
                .op             (vfp_exec.vfp_op),
                .ext_op         (vfp_exec.sub_op),
                .is_signed      (vfp_exec.is_signed),
                .cvt_rz         (vfp_exec.imm_c),
                .cmp_quiet_exc  (vfp_exec.imm_c),
                .imm32          (vfp_exec.imm32),
                .vd_in          (fp_d),
                .vn_in          (fp_n),
                .vm_in          (fp_m),
                .fpscr_nzcv_in  (fpscr_nzcv),
                .res_f32        (vfp_res),
                .fpscr_nzcv_out (vfp_nzcv_out),
                .fpscr_exc_out  (vfp_exc_out)
            );
        end else begin : gen_no_vfp
            assign vfp_res      = 32'd0;
            assign vfp_nzcv_out = fpscr_nzcv;
            assign vfp_exc_out  = 5'd0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 5. Single Shared Coherent L1 D$ / LSU Address Generation & D-MMU Lookup
    // -------------------------------------------------------------------------
    function automatic logic [31:0] shift_mem_idx(
        input logic [31:0] rm_v,
        input logic [1:0]  sh_t,
        input logic [4:0]  sh_a,
        input logic        c_in
    );
        case (sh_t)
            2'b00:   return rm_v << sh_a;
            2'b01:   return (sh_a == 5'd0) ? 32'd0 : (rm_v >> sh_a);
            2'b10:   return (sh_a == 5'd0) ? {32{rm_v[31]}} : $unsigned($signed(rm_v) >>> sh_a);
            default: return (sh_a == 5'd0) ? {c_in, rm_v[31:1]} : ((rm_v >> sh_a) | (rm_v << (6'd32 - {1'b0, sh_a})));
        endcase
    endfunction

    logic [31:0] ls0_off, ls0_wb_va, ls0_eff_va;
    logic [31:0] ls1_off, ls1_wb_va, ls1_eff_va;

    always_comb begin
        if (uop0.uclass == UOP_VFP) begin
            ls0_off    = uop0.imm32;
            ls0_wb_va  = uop0.mem_add ? (s0_rn + ls0_off) : (s0_rn - ls0_off);
            ls0_eff_va = ls0_wb_va;
        end else begin
            ls0_off    = uop0.use_imm ? uop0.imm32 : shift_mem_idx(s0_rm, uop0.sh_type, uop0.sh_amt, cpsr_nzcv[1]);
            ls0_wb_va  = uop0.mem_add ? (s0_rn + ls0_off) : (s0_rn - ls0_off);
            ls0_eff_va = uop0.mem_pre ? ls0_wb_va : s0_rn;
        end

        ls1_off    = uop1.use_imm ? uop1.imm32 : shift_mem_idx(s1_rm, uop1.sh_type, uop1.sh_amt, s0_post_nzcv[1]);
        ls1_wb_va  = uop1.mem_add ? (s1_rn + ls1_off) : (s1_rn - ls1_off);
        ls1_eff_va = uop1.mem_pre ? ls1_wb_va : s1_rn;
    end

    logic s0_is_load, s0_is_store, s0_uses_lsu_any;
    logic s1_is_load, s1_is_store, s1_uses_lsu;
    assign s0_is_load      = (uop0.uclass == UOP_LOAD)  || (uop0.uclass == UOP_VFP && uop0.vfp_op == VFP_LDR_32);
    assign s0_is_store     = (uop0.uclass == UOP_STORE) || (uop0.uclass == UOP_VFP && uop0.vfp_op == VFP_STR_32);
    assign s0_uses_lsu_any = s0_is_load || s0_is_store ||
                             (uop0.uclass inside {UOP_MULTI_MEM, UOP_DUAL_MEM, UOP_TBB}) ||
                             (uop0.uclass == UOP_VFP && uop0.sub_op == 4'd10);
    assign s1_is_load      = (uop1.uclass == UOP_LOAD);
    assign s1_is_store     = (uop1.uclass == UOP_STORE);
    assign s1_uses_lsu     = s1_is_load || s1_is_store;

    function automatic logic [4:0] popcount16(input logic [15:0] m);
        logic [4:0] cnt;
        cnt = 5'd0;
        for (int i = 0; i < 16; i++) cnt = cnt + {4'd0, m[i]};
        return cnt;
    endfunction

    function automatic logic [3:0] lowest_bit16(input logic [15:0] m);
        for (int i = 0; i < 16; i++) if (m[i]) return i[3:0];
        return 4'd0;
    endfunction

    logic [4:0]  multi_nregs_comb;
    logic [31:0] multi_start_va_comb, multi_wb_va_comb;
    always_comb begin
        if (uop0.uclass == UOP_MULTI_MEM && uop0.sub_op[3]) begin
            // SRS / RFE: 2 words (8 bytes)
            arm_mode_e   tm;
            logic [31:0] base_v;
            tm     = uop0.sub_op[0] ? cpsr_mode : arm_mode_e'(uop0.imm32[4:0]);
            base_v = uop0.sub_op[0] ? s0_rn : read_gpr_at(4'd13, tm, cpsr_t, pc);
            multi_nregs_comb = 5'd2;
            if (uop0.mem_add) begin
                multi_start_va_comb = base_v + (uop0.mem_pre ? 32'd4 : 32'd0);
                multi_wb_va_comb    = base_v + 32'd8;
            end else begin
                multi_start_va_comb = base_v - 32'd8 + (uop0.mem_pre ? 32'd0 : 32'd4);
                multi_wb_va_comb    = base_v - 32'd8;
            end
        end else if (uop0.uclass == UOP_VFP && uop0.sub_op == 4'd10) begin
            // VLDM / VSTM / VPUSH / VPOP / VLDR.64 / VSTR.64
            logic [31:0] bytes;
            multi_nregs_comb = uop0.sysm[4:0];
            bytes            = {23'd0, uop0.sysm[6:0], 2'b00};
            if (uop0.sysm[7]) begin
                multi_start_va_comb = uop0.mem_add ? (s0_rn + uop0.imm32) : (s0_rn - uop0.imm32);
                multi_wb_va_comb    = s0_rn;
            end else if (uop0.mem_add) begin
                multi_start_va_comb = s0_rn + (uop0.mem_pre ? 32'd4 : 32'd0);
                multi_wb_va_comb    = s0_rn + bytes;
            end else begin
                multi_start_va_comb = s0_rn - bytes + (uop0.mem_pre ? 32'd0 : 32'd4);
                multi_wb_va_comb    = s0_rn - bytes;
            end
        end else begin
            multi_nregs_comb = popcount16(uop0.reglist);
            if (uop0.mem_add) begin
                multi_start_va_comb = s0_rn + (uop0.mem_pre ? 32'd4 : 32'd0);
                multi_wb_va_comb    = s0_rn + {25'd0, multi_nregs_comb, 2'b00};
            end else begin
                multi_start_va_comb = s0_rn - {25'd0, multi_nregs_comb, 2'b00} + (uop0.mem_pre ? 32'd0 : 32'd4);
                multi_wb_va_comb    = s0_rn - {25'd0, multi_nregs_comb, 2'b00};
            end
        end
    end

    logic [31:0] tbb_va_comb;
    assign tbb_va_comb = ((uop0.rn == 4'd15) ? (pc + 32'd4) : s0_rn) +
                         (uop0.sub_op[0] ? {s0_rm[30:0], 1'b0} : s0_rm);

    logic        lsu_sel_s1;
    logic [31:0] lsu_check_va;
    logic        lsu_check_wr;
    logic        dmmu_hit, dmmu_fault, dmmu_cache;
    logic [4:0]  dmmu_fs;
    logic [3:0]  dmmu_dom;
    logic [31:0] dmmu_paddr;

    assign lsu_sel_s1 = !s0_uses_lsu_any && slot1_eligible && s1_uses_lsu;

    always_comb begin
        if (lsu_sel_s1) begin
            lsu_check_va = ls1_eff_va;
            lsu_check_wr = s1_is_store;
        end else if (uop0.uclass == UOP_MULTI_MEM) begin
            lsu_check_va = multi_start_va_comb;
            lsu_check_wr = ~uop0.sub_op[0];
        end else if (uop0.uclass == UOP_VFP && uop0.sub_op == 4'd10) begin
            lsu_check_va = multi_start_va_comb;
            lsu_check_wr = ~uop0.is_signed;
        end else if (uop0.uclass == UOP_DUAL_MEM) begin
            lsu_check_va = ls0_eff_va;
            lsu_check_wr = ~uop0.sub_op[0];
        end else if (uop0.uclass == UOP_TBB) begin
            lsu_check_va = tbb_va_comb;
            lsu_check_wr = 1'b0;
        end else begin
            lsu_check_va = ls0_eff_va;
            lsu_check_wr = s0_is_store;
        end
        mmu_lookup(lsu_check_va, lsu_check_wr, 1'b0, dmmu_hit, dmmu_fault, dmmu_fs, dmmu_dom, dmmu_paddr, dmmu_cache);
    end

    // Unaligned cross-32-bit-word & ARMv7-A Alignment Fault (SCTLR.A=1 or Strongly-Ordered SCTLR.M=0)
    logic s0_cross_word, s1_cross_word;
    logic s0_unaligned, s1_unaligned, s0_align_fault, s1_align_fault;
    assign s0_cross_word = (s0_is_load || s0_is_store) &&
                           ((uop0.mem_size == 2'b10 && ls0_eff_va[1:0] != 2'b00) ||
                            (uop0.mem_size == 2'b01 && ls0_eff_va[1:0] == 2'b11));
    assign s1_cross_word = s1_uses_lsu &&
                           ((uop1.mem_size == 2'b10 && ls1_eff_va[1:0] != 2'b00) ||
                            (uop1.mem_size == 2'b01 && ls1_eff_va[1:0] == 2'b11));
    assign s0_unaligned   = (s0_is_load || s0_is_store) &&
                            ((uop0.mem_size == 2'b10 && ls0_eff_va[1:0] != 2'b00) ||
                             (uop0.mem_size == 2'b01 && ls0_eff_va[0]   != 1'b0));
    assign s1_unaligned   = s1_uses_lsu &&
                            ((uop1.mem_size == 2'b10 && ls1_eff_va[1:0] != 2'b00) ||
                             (uop1.mem_size == 2'b01 && ls1_eff_va[0]   != 1'b0));
    assign s0_align_fault = s0_unaligned && (!cp15_sctlr[0] || cp15_sctlr[1]);
    assign s1_align_fault = s1_unaligned && (!cp15_sctlr[0] || cp15_sctlr[1]);

    // Coherent L1 D-Cache Lookup + Pending Store-Buffer Forwarding
    logic [DC_BITS-1:0]  dc_idx;
    logic [29-DC_BITS:0] dc_tag;
    logic        dc_hit;
    logic [31:0] dbus_rdata_fwd;

    assign dc_idx = dmmu_paddr[DC_BITS+1:2];
    assign dc_tag = dmmu_paddr[31:DC_BITS+2];
    assign dc_hit = dmmu_cache && !scu_inv_all &&
                    !(snoop_valid && snoop_paddr == dmmu_paddr[31:2]) && dcache_valid[dc_idx] && (dcache_tag[dc_idx] == dc_tag);

    // Core Execution & Hardware PTW FSM
    typedef enum logic [3:0] {
        ST_RUN        = 4'd0,
        ST_MULTI_STEP = 4'd1,
        ST_MULTI_WAIT = 4'd2,
        ST_DUAL_STEP  = 4'd3,
        ST_DUAL_WAIT  = 4'd4,
        ST_TBB_WAIT   = 4'd5,
        ST_UNALIGN    = 4'd6,
        ST_PTW_L1     = 4'd7,
        ST_PTW_L2     = 4'd8
    } max0_perf_state_e;

    max0_perf_state_e state;

    assign dbus_rpaddr = (state == ST_RUN) ? {dmmu_paddr[31:2], 2'b00} : dbus_paddr;

    always_comb begin
        dbus_rdata_fwd = dbus_rdata;
        if (dbus_req && dbus_we && (dbus_paddr[31:2] == dbus_rpaddr[31:2])) begin
            for (int b = 0; b < 4; b++)
                if (dbus_be[b]) dbus_rdata_fwd[8*b +: 8] = dbus_wdata[8*b +: 8];
        end
    end

    // -------------------------------------------------------------------------
    // 6. Exact In-Order Partial Dual-Issue Scoreboard (can_dual_issue)
    // -------------------------------------------------------------------------
    function automatic logic [15:0] gpr_write_mask(input leg_uop_t u);
        logic [15:0] m;
        m = 16'd0;
        if (u.rd_write) m[u.rd] = 1'b1;
        if (u.uclass == UOP_MULL) m[u.ra] = 1'b1;
        if (u.uclass == UOP_VFP && u.sub_op == 4'd11 && u.mem_add) begin
            m[u.rd] = 1'b1;
            m[u.ra] = 1'b1;
        end
        if ((u.uclass inside {UOP_LOAD, UOP_STORE, UOP_MULTI_MEM, UOP_DUAL_MEM}) && u.mem_wb)
            m[u.rn] = 1'b1;
        if ((u.uclass == UOP_VFP && u.sub_op == 4'd10) && u.mem_wb)
            m[u.rn] = 1'b1;
        if ((u.uclass inside {UOP_BRANCH, UOP_BX}) && u.branch_link)
            m[14] = 1'b1;
        return m;
    endfunction

    function automatic logic [15:0] s1_gpr_read_mask(input leg_uop_t u);
        logic [15:0] m;
        m = 16'd0;
        case (u.uclass)
            UOP_ALU: begin
                if (!(u.alu_op inside {ALU_MOV, ALU_MVN})) m[u.rn] = 1'b1;
                if (!u.use_imm) begin
                    m[u.rm] = 1'b1;
                    if (u.sh_by_reg) m[u.ra] = 1'b1;
                end
            end
            UOP_MOVT: begin
                m[u.rn] = 1'b1;
                m[u.rd] = 1'b1;
            end
            UOP_BITFIELD: begin
                if (u.sub_op != BF_BFC) m[u.rn] = 1'b1;
                if (u.sub_op == BF_BFI || u.sub_op == BF_BFC) m[u.ra] = 1'b1;
            end
            UOP_MISC: begin
                m[u.rm] = 1'b1;
                if (u.sub_op == XMISC_EXT && u.imm32[2]) m[u.rn] = 1'b1;
            end
            UOP_BRANCH: begin
                if (u.cbz_check) m[u.rn] = 1'b1;
            end
            UOP_LOAD: begin
                m[u.rn] = 1'b1;
                if (!u.use_imm) m[u.rm] = 1'b1;
            end
            UOP_STORE: begin
                m[u.rn] = 1'b1;
                m[u.ra] = 1'b1;
                if (!u.use_imm) m[u.rm] = 1'b1;
            end
            UOP_VFP: begin
                if (u.vfp_op == VFP_MOV_G2S) m[u.rn] = 1'b1;
            end
            default: ;
        endcase
        return m;
    endfunction

    function automatic logic vfp_writes_sreg(input leg_uop_t u, output logic [4:0] vd);
        vd = u.vfp_vd;
        if (u.uclass != UOP_VFP) return 1'b0;
        if (u.sub_op >= 4'd1 && u.sub_op <= 4'd8) return 1'b1;
        return (u.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32,
                                 VFP_MOV_S2S, VFP_MOV_G2S, VFP_LDR_32});
    endfunction

    logic irq_pending_take, fiq_pending_take;
    assign fiq_pending_take = ext_fiq && !cpsr_f && !it_is_active(cpsr_it);
    assign irq_pending_take = ext_irq && !cpsr_i && !it_is_active(cpsr_it);

    logic s0_branch_taken, s0_vfp_trap;
    assign s0_branch_taken = (uop0.uclass == UOP_BRANCH) && cond0_pass &&
                             (!uop0.cbz_check ||
                              (!uop0.cbz_nz && s0_rn == 32'd0) ||
                              ( uop0.cbz_nz && s0_rn != 32'd0));

    always_comb begin
        s0_vfp_trap = 1'b0;
        if (s0_is_vfp && cond0_pass) begin
            logic priv_vsys;
            priv_vsys = ((uop0.vfp_op == VFP_MRS) || (uop0.sub_op == 4'd9)) && (uop0.sysm[3:0] != 4'd1);
            if (!vfp_access_ok() || (priv_vsys && cpsr_mode == MODE_USR) || (!priv_vsys && !vfp_fpexc[30]))
                s0_vfp_trap = 1'b1;
        end
    end

    logic can_dual_issue;
    always_comb begin
        logic [15:0] w0_m, r1_m, w1_m;
        logic        s0_class_ok, s0_pc_redir, s0_lsu_ok, s1_lsu_ok, s1_vfp_ok;
        logic        gpr_hazard, vfp_hazard, flag_hazard, s1_uses_carry;

        can_dual_issue = 1'b0;
        w0_m = cond0_pass ? gpr_write_mask(uop0) : 16'd0;
        r1_m = s1_gpr_read_mask(uop1);
        w1_m = gpr_write_mask(uop1);

        // Slot 0 classes permitted to co-issue (excludes multi-cycle & serializing system ops)
        s0_class_ok = (uop0.uclass inside {UOP_NOP, UOP_ALU, UOP_MOVT, UOP_MUL, UOP_MULL, UOP_DIV,
                                           UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_LOAD, UOP_STORE}) ||
                      (uop0.uclass == UOP_VFP && (uop0.sub_op <= 4'd8));

        s0_pc_redir = s0_branch_taken || (uop0.uclass == UOP_BX) || w0_m[15];

        // Single LSU Pipe check (at most one of Slot 0 / Slot 1 uses LSU; no exclusives, alignment faults, or cross-word unaligned)
        s0_lsu_ok = !(s0_is_load || s0_is_store) ||
                    (!uop0.mem_excl && !s0_cross_word && !s0_align_fault && (!cond0_pass || (dmmu_hit && !dmmu_fault)));
        s1_lsu_ok = !s1_uses_lsu ||
                    (!(s0_is_load || s0_is_store) && !s1_cross_word && !s1_align_fault && (!cond1_pass || (dmmu_hit && !dmmu_fault)));

        // Single VFP Pipe check (at most one of Slot 0 / Slot 1 uses VFP, and VFP enabled in CPACR & FPEXC)
        s1_vfp_ok = !s1_is_vfp || (!s0_is_vfp && vfp_access_ok() && vfp_fpexc[30]);

        // GPR RAW & WAW hazard check (except explicit 1-cycle MOVW+MOVT fusion!)
        if (movw_movt_fusion)
            gpr_hazard = 1'b0;
        else
            gpr_hazard = (|(w0_m[14:0] & r1_m[14:0])) || (|(w0_m[14:0] & w1_m[14:0]));

        // VFP RAW/WAW hazard check
        vfp_hazard = (s0_is_vfp && s1_is_vfp);

        // Flag hazard check: if Slot 0 modifies CPSR.NZCV, Slot 1 must be COND_AL and not consume CPSR.C
        s1_uses_carry = (uop1.uclass == UOP_ALU && ((uop1.alu_op inside {ALU_ADC, ALU_SBC, ALU_RSC}) || uop1.is_rrx)) ||
                        (!uop1.use_imm && !uop1.sh_by_reg && uop1.sh_type == 2'b11 && uop1.sh_amt == 5'd0 &&
                         (uop1.uclass inside {UOP_ALU, UOP_LOAD, UOP_STORE})) ||
                        (uop1.set_flags && uop1.imm_c_valid);

        flag_hazard = (cond0_pass && s0_modifies_nzcv) && ((uop1.cond != 4'hE) || s1_uses_carry);

        if (ENABLE_DUAL_ISSUE && (state == ST_RUN) && !(dbus_req && !dbus_ready) &&
            !fiq_pending_take && !irq_pending_take &&
            immu0_hit && !immu0_fault && !uop0.illegal && !uop0.quarantined && !s0_vfp_trap &&
            immu1_hit && !immu1_fault && immu1_contig_ok && slot1_eligible &&
            (cpsr_it == 8'h00) && (uop0.uclass != UOP_IT) && (uop1.uclass != UOP_IT) &&
            s0_class_ok && !s0_pc_redir && s0_lsu_ok && s1_lsu_ok && s1_vfp_ok &&
            !gpr_hazard && !vfp_hazard && !flag_hazard) begin
            can_dual_issue = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // 7. Multi-Cycle Sequencer & Hardware PTW Registers
    // -------------------------------------------------------------------------
    logic [1:0]  multi_kind;       // 00 = GPR LDM/STM, 01 = SRS/RFE, 10 = VFP VLDM/VSTM/VLDR64/VSTR64
    logic [15:0] multi_mask;
    logic [6:0]  multi_cnt;
    logic [4:0]  multi_vreg;
    logic [31:0] multi_va, multi_wb_val, multi_w0, multi_w1;
    logic [3:0]  multi_rn, multi_cur_reg;
    arm_mode_e   multi_wb_mode;
    logic        multi_is_load, multi_do_wb, multi_s_bit, multi_user_bank;

    logic [31:0] dual_va, dual_wd0, dual_wd1;
    logic [3:0]  dual_rt, dual_rt2;
    logic        dual_is_load, dual_step;

    logic        tbb_is_half;
    logic [31:0] tbb_base_pc;
    logic [1:0]  tbb_boff;

    logic        una_is_load, una_signed, una_step;
    logic [1:0]  una_size, una_boff;
    logic [3:0]  una_rd;
    logic [31:0] una_va1, una_wdata, una_low_word;

    logic [31:0] ptw_va;
    logic [3:0]  ptw_l1_domain;
    logic        ptw_is_ifetch, ptw_is_write, ptw_ret_multi, ptw_ret_dual, ptw_ret_una;
    logic [31:0] exec_pc_Hold;

    // Bus control & Exclusive Monitor combinational outputs
    logic s0_need_dmmu_run, s0_dmmu_ok, s0_pipe_fire;
    assign s0_need_dmmu_run = cond0_pass && s0_uses_lsu_any;
    assign s0_dmmu_ok       = !s0_need_dmmu_run || (dmmu_hit && !dmmu_fault);
    assign s0_pipe_fire     = (state == ST_RUN) && !(dbus_req && !dbus_ready) &&
                              !fiq_pending_take && !irq_pending_take &&
                              immu0_hit && !immu0_fault &&
                              !(uop0.illegal || uop0.quarantined) && !s0_vfp_trap &&
                              s0_dmmu_ok;

    assign dbus_ren   = (s0_pipe_fire && cond0_pass && s0_is_load && !s0_cross_word && !dc_hit) ||
                        (can_dual_issue && cond1_pass && s1_is_load && !dc_hit);
    assign excl_paddr = dmmu_paddr[31:2];
    assign sev_out    = s0_pipe_fire && cond0_pass && (uop0.uclass == UOP_BARRIER) &&
                        ((cpsr_t && uop0.sub_op == 4'd4) || (uop0.sub_op == 4'd10));

    always_comb begin
        excl_op = 2'b00;
        if (ENABLE_DUAL_ISSUE && (state == ST_RUN) && !(dbus_req && !dbus_ready) && (fiq_pending_take || irq_pending_take)) begin
            excl_op = 2'b11;
        end else if (s0_pipe_fire && cond0_pass) begin
            if (uop0.uclass == UOP_LOAD && uop0.mem_excl)       excl_op = 2'b01;
            else if (uop0.uclass == UOP_STORE && uop0.mem_excl) excl_op = 2'b10;
            else if (uop0.uclass == UOP_SVC_SMC || (uop0.uclass == UOP_BARRIER && uop0.sub_op == 4'd1))
                excl_op = 2'b11;
        end
    end

    // Helper functions for formatted Load Extraction & Store Byte-Enable Generation
    function automatic logic [31:0] extract_load_data(
        input logic [31:0] raw_w,
        input logic [1:0]  boff,
        input logic [1:0]  msize,
        input logic        msigned
    );
        logic [7:0]  rb;
        logic [15:0] rh;
        rb = (raw_w >> (boff * 8)) & 8'hFF;
        case (boff)
            2'b00:   rh = raw_w[15:0];
            2'b01:   rh = raw_w[23:8];
            default: rh = raw_w[31:16];
        endcase
        case (msize)
            2'b00:   return msigned ? {{24{rb[7]}}, rb} : {24'd0, rb};
            2'b01:   return msigned ? {{16{rh[15]}}, rh} : {16'd0, rh};
            default: return raw_w;
        endcase
    endfunction

    function automatic void format_store_data(
        input  logic [31:0] val,
        input  logic [1:0]  boff,
        input  logic [1:0]  msize,
        output logic [3:0]  wbe,
        output logic [31:0] wdat
    );
        case (msize)
            2'b00: begin
                wbe  = (4'b0001 << boff);
                wdat = {4{val[7:0]}};
            end
            2'b01: begin
                case (boff)
                    2'b00:   begin wbe = 4'b0011; wdat = {2{val[15:0]}}; end
                    2'b01:   begin wbe = 4'b0110; wdat = {8'd0, val[15:0], 8'd0}; end
                    default: begin wbe = 4'b1100; wdat = {2{val[15:0]}}; end
                endcase
            end
            default: begin
                wbe  = 4'b1111;
                wdat = val;
            end
        endcase
    endfunction

    // -------------------------------------------------------------------------
    // 8. Sequential Architectural Commit, Dual-Issue Retirement & PTW FSM
    // -------------------------------------------------------------------------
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
            cpsr_a    <= 1'b1; // Masked at reset per ARMv7-A (CPSR = 0x0000_01D3)
            cpsr_i    <= 1'b1;
            cpsr_f    <= 1'b1;
            cpsr_t    <= 1'b0;
            cpsr_mode <= MODE_SVC;
            spsr_fiq  <= 32'd0; spsr_irq <= 32'd0; spsr_svc <= 32'd0;
            spsr_abt  <= 32'd0; spsr_und <= 32'd0; spsr_mon <= 32'd0;

            for (int i = 0; i < 32; i++) vfp_s[i] <= 32'd0;
            fpscr_nzcv <= 4'd0;
            fpscr_low  <= 28'd0;
            vfp_fpexc  <= 32'h4000_0000; // FPEXC.EN = 1 ready out-of-the-box (software writable)

            excl_armed      <= 1'b0;
            excl_addr_local <= 30'd0;
            event_reg       <= 1'b0;

            cp15_sctlr      <= 32'h00C5_0078;
            cp15_actlr      <= 32'h0000_0000;
            cp15_cpacr      <= 32'h00F0_0000;
            cp15_scr        <= 32'h0000_0000;
            cp15_ttbr0      <= 32'd0;
            cp15_ttbr1      <= 32'd0;
            cp15_ttbcr      <= 32'd0;
            cp15_dacr       <= 32'h5555_5555;
            cp15_dfsr       <= 32'd0;
            cp15_ifsr       <= 32'd0;
            cp15_dfar       <= 32'd0;
            cp15_ifar       <= 32'd0;
            cp15_vbar       <= 32'd0;
            cp15_contextidr <= 32'd0;
            cp15_tpidrurw   <= 32'd0;
            cp15_tpidruro   <= 32'd0;
            cp15_tpidrprw   <= 32'd0;
            cp15_pmcr       <= 32'h4107_2001; // E=1, 2 event counters
            cp15_pmcntenset <= 32'h8000_0003;
            cp15_pmselr     <= 32'd0;
            cp15_pmxevtyper <= 32'd0;
            cp15_pmuserenr  <= 32'd0;
            cp15_pmccntr    <= 32'd0;
            cp15_pmxevcntr  <= 32'd0;

            for (int i = 0; i < TLB_ENTRIES; i++) begin
                tlb_valid[i]  <= 1'b0;
                tlb_is_sec[i] <= 1'b0;
                tlb_ng[i]     <= 1'b0;
                tlb_asid[i]   <= 8'd0;
                tlb_vpn[i]    <= 20'd0;
                tlb_ppn[i]    <= 20'd0;
                tlb_domain[i] <= 4'd0;
                tlb_ap[i]     <= 3'd0;
                tlb_xn[i]     <= 1'b0;
                tlb_c_bit[i]  <= 1'b0;
            end
            tlb_repl_ptr <= '0;

            for (int i = 0; i < DCACHE_LINES; i++) begin
                dcache_valid[i] <= 1'b0;
                dcache_tag[i]   <= '0;
                dcache_data[i]  <= 32'd0;
            end

            dbus_req         <= 1'b0;
            dbus_we          <= 1'b0;
            dbus_be          <= 4'd0;
            dbus_paddr       <= 32'd0;
            dbus_wdata       <= 32'd0;

            dbg_dual_retired <= 1'b0;
            dbg_retire_cnt   <= 2'd0;
            dbg_trap_event   <= 1'b0;
            dbg_exec_pc0     <= 32'd0;
            dbg_exec_pc1     <= 32'd0;
            dbg_s0_psr       <= 32'd0;
            dbg_s0_we0       <= 1'b0; dbg_s0_wa0 <= 4'd0; dbg_s0_wd0 <= 32'd0;
            dbg_s0_we1       <= 1'b0; dbg_s0_wa1 <= 4'd0; dbg_s0_wd1 <= 32'd0;
            dbg_s0_vfp_we    <= 1'b0; dbg_s0_vfp_wa <= 5'd0; dbg_s0_vfp_wd <= 32'd0;
            dbg_s0_fpscr_nzcv<= 4'd0;

            multi_kind      <= 2'd0;
            multi_mask      <= 16'd0;
            multi_cnt       <= 7'd0;
            multi_vreg      <= 5'd0;
            multi_va        <= 32'd0;
            multi_wb_val    <= 32'd0;
            multi_w0        <= 32'd0;
            multi_w1        <= 32'd0;
            multi_rn        <= 4'd0;
            multi_cur_reg   <= 4'd0;
            multi_wb_mode   <= MODE_SVC;
            multi_is_load   <= 1'b0;
            multi_do_wb     <= 1'b0;
            multi_s_bit     <= 1'b0;
            multi_user_bank <= 1'b0;

            dual_va         <= 32'd0; dual_wd0 <= 32'd0; dual_wd1 <= 32'd0;
            dual_rt         <= 4'd0;  dual_rt2 <= 4'd0;  dual_is_load <= 1'b0; dual_step <= 1'b0;
            tbb_is_half     <= 1'b0;  tbb_base_pc <= 32'd0; tbb_boff <= 2'd0;
            una_is_load     <= 1'b0;  una_signed <= 1'b0; una_step <= 1'b0;
            una_size        <= 2'd0;  una_boff <= 2'd0; una_rd <= 4'd0;
            una_va1         <= 32'd0; una_wdata <= 32'd0; una_low_word <= 32'd0;
            ptw_va          <= 32'd0; ptw_l1_domain <= 4'd0;
            ptw_is_ifetch   <= 1'b0;  ptw_is_write <= 1'b0;
            ptw_ret_multi   <= 1'b0;  ptw_ret_dual <= 1'b0; ptw_ret_una <= 1'b0;
            exec_pc_Hold    <= 32'd0;

            perf_cycles      <= 32'd0;
            perf_instret     <= 32'd0;
            perf_dual_issues <= 32'd0;
            perf_dcache_hits <= 32'd0;
            perf_snoop_inv   <= 32'd0;
            perf_tlb_walks   <= 32'd0;
            fp_captured      <= 0;
            state            <= ST_RUN;
        end else begin
            perf_cycles      <= perf_cycles + 32'd1;
            if (cp15_pmcr[0]) cp15_pmccntr <= cp15_pmccntr + 32'd1;
            if (event_in || ext_irq || ext_fiq) event_reg <= 1'b1;

            dbg_dual_retired <= 1'b0;
            dbg_retire_cnt   <= 2'd0;
            dbg_trap_event   <= 1'b0;
            dbg_s0_we0       <= 1'b0;
            dbg_s0_we1       <= 1'b0;
            dbg_s0_vfp_we    <= 1'b0;

            // -----------------------------------------------------------------
            // LegSCU Hardware L1 D-Cache Coherency Snoop Invalidation!
            // -----------------------------------------------------------------
            if (scu_inv_all) begin
                for (int i = 0; i < DCACHE_LINES; i++) dcache_valid[i] <= 1'b0;
            end else if (snoop_valid && smp_coherent_en) begin
                logic [DC_BITS-1:0]  sn_idx;
                logic [29-DC_BITS:0] sn_tag;
                sn_idx = snoop_paddr[DC_BITS+1:2];
                sn_tag = snoop_paddr[31:DC_BITS+2];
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
                        fp_captured <= 0;
                        // 1. Asynchronous FIQ / IRQ Entry
                        if (fiq_pending_take) begin
                            spsr_fiq   <= pack_cpsr();
                            fiq_r[14]  <= pc + 32'd4;
                            cpsr_mode  <= MODE_FIQ;
                            cpsr_a     <= 1'b1;
                            cpsr_i     <= 1'b1;
                            cpsr_f     <= 1'b1;
                            cpsr_t     <= cp15_sctlr[30];
                            cpsr_it    <= 8'h00;
                            excl_armed <= 1'b0;
                            pc         <= exc_vec_base() + 32'h0000_001C;
                        end else if (irq_pending_take) begin
                            spsr_irq   <= pack_cpsr();
                            irq_lr     <= pc + 32'd4;
                            cpsr_mode  <= MODE_IRQ;
                            cpsr_a     <= 1'b1;
                            cpsr_i     <= 1'b1;
                            cpsr_t     <= cp15_sctlr[30];
                            cpsr_it    <= 8'h00;
                            excl_armed <= 1'b0;
                            pc         <= exc_vec_base() + 32'h0000_0018;
                        end
                        // 2. Instruction MMU Miss -> Hardware Page-Table Walk
                        else if (!immu0_hit) begin
                            if (ptw_pd_disabled(pc)) begin
                                cp15_ifar      <= pc;
                                cp15_ifsr      <= 32'h0000_0005;
                                spsr_abt       <= pack_cpsr();
                                abt_lr         <= pc + 32'd4;
                                cpsr_mode      <= MODE_ABT;
                                cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                excl_armed     <= 1'b0;
                                pc             <= exc_vec_base() + 32'h0000_000C;
                                dbg_trap_event <= 1'b1;
                                dbg_exec_pc0   <= pc;
                            end else begin
                                ptw_va        <= pc;
                                ptw_is_ifetch <= 1'b1;
                                ptw_is_write  <= 1'b0;
                                ptw_ret_multi <= 1'b0; ptw_ret_dual <= 1'b0; ptw_ret_una <= 1'b0;
                                exec_pc_Hold  <= pc;
                                dbus_req      <= 1'b1;
                                dbus_we       <= 1'b0;
                                dbus_paddr    <= calc_l1_pte_pa(pc);
                                perf_tlb_walks<= perf_tlb_walks + 32'd1;
                                state         <= ST_PTW_L1;
                            end
                        end
                        // 3. Instruction MMU Permission/Domain Fault -> Prefetch Abort
                        else if (immu0_fault) begin
                            cp15_ifar      <= pc;
                            cp15_ifsr      <= {21'd0, immu0_fs[4], 6'd0, immu0_fs[3:0]};
                            spsr_abt       <= pack_cpsr();
                            abt_lr         <= pc + 32'd4;
                            cpsr_mode      <= MODE_ABT;
                            cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            excl_armed     <= 1'b0;
                            pc             <= exc_vec_base() + 32'h0000_000C;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= pc;
                        end
                        // 4. Undefined / Quarantined / VFP-Disabled Trap
                        //    Per ARMv7-A A8.3: conditional instructions with cond != 4'hF failing condition execute as NOP!
                        else if (((uop0.illegal || uop0.quarantined) && (uop0.cond == 4'hF || cond0_pass)) || s0_vfp_trap) begin
                            spsr_und       <= pack_cpsr();
                            und_lr         <= pc + (cpsr_t ? 32'd2 : 32'd4);
                            cpsr_mode      <= MODE_UND;
                            cpsr_i         <= 1'b1;
                            cpsr_t         <= cp15_sctlr[30];
                            cpsr_it        <= 8'h00;
                            excl_armed     <= 1'b0;
                            pc             <= exc_vec_base() + 32'h0000_0004;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= pc;
                        end
                        // -----------------------------------------------------
                        // 5. IN-ORDER PARTIAL DUAL-ISSUE FAST PATH (2 INSTR/CYC!)
                        // -----------------------------------------------------
                        else if (fp_capture) begin
                            fp_captured <= 1;
                        end
                        else if (can_dual_issue) begin
                            logic [3:0] final_nzcv;
                            logic [3:0] mid_fpscr_nzcv;

                            perf_instret     <= perf_instret + 32'd2;
                            perf_dual_issues <= perf_dual_issues + 32'd1;
                            if (cp15_pmcr[0]) cp15_pmxevcntr <= cp15_pmxevcntr + 32'd1;

                            dbg_dual_retired <= 1'b1;
                            dbg_retire_cnt   <= 2'd2;
                            dbg_exec_pc0     <= pc;
                            dbg_exec_pc1     <= pc_slot1;

                            mid_fpscr_nzcv   = fpscr_nzcv;
                            final_nzcv       = s0_post_nzcv;
                            cpsr_q           <= s0_post_q | (cond1_pass ? s1_alu_q : 1'b0);

                            // ---- Commit Slot 0 ----
                            if (cond0_pass) begin
                                case (uop0.uclass)
                                    UOP_ALU, UOP_MOVT, UOP_MUL, UOP_DIV, UOP_BITFIELD, UOP_MISC: begin
                                        if (uop0.rd_write) begin
                                            if (!movw_movt_fusion)
                                                write_banked_gpr(uop0.rd, s0_alu_res);
                                            dbg_s0_we0 <= 1'b1;
                                            dbg_s0_wa0 <= uop0.rd;
                                            dbg_s0_wd0 <= s0_alu_res;
                                        end
                                    end

                                    UOP_MULL: begin
                                        write_banked_gpr(uop0.rd, s0_alu_res);
                                        write_banked_gpr(uop0.ra, s0_alu_hi);
                                        dbg_s0_we0 <= 1'b1; dbg_s0_wa0 <= uop0.rd; dbg_s0_wd0 <= s0_alu_res;
                                        dbg_s0_we1 <= 1'b1; dbg_s0_wa1 <= uop0.ra; dbg_s0_wd1 <= s0_alu_hi;
                                    end

                                    UOP_LOAD: begin
                                        logic [31:0] raw_w, rval;
                                        if (uop0.mem_wb && uop0.rn != uop0.rd) begin
                                            write_banked_gpr(uop0.rn, ls0_wb_va);
                                            dbg_s0_we1 <= 1'b1; dbg_s0_wa1 <= uop0.rn; dbg_s0_wd1 <= ls0_wb_va;
                                        end
                                        if (dc_hit) begin
                                            raw_w            = dcache_data[dc_idx];
                                            perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                        end else begin
                                            raw_w = dbus_rdata_fwd;
                                            if (dmmu_cache && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                dcache_valid[dc_idx] <= 1'b1;
                                                dcache_tag[dc_idx]   <= dc_tag;
                                                dcache_data[dc_idx]  <= raw_w;
                                            end
                                        end
                                        rval = extract_load_data(raw_w, dmmu_paddr[1:0], uop0.mem_size, uop0.mem_signed);
                                        write_banked_gpr(uop0.rd, rval);
                                        dbg_s0_we0 <= 1'b1; dbg_s0_wa0 <= uop0.rd; dbg_s0_wd0 <= rval;
                                    end

                                    UOP_STORE: begin
                                        logic [3:0]  wbe;
                                        logic [31:0] wdat;
                                        if (uop0.mem_wb) begin
                                            write_banked_gpr(uop0.rn, ls0_wb_va);
                                            dbg_s0_we1 <= 1'b1; dbg_s0_wa1 <= uop0.rn; dbg_s0_wd1 <= ls0_wb_va;
                                        end
                                        format_store_data(s0_ra, dmmu_paddr[1:0], uop0.mem_size, wbe, wdat);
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

                                    UOP_VFP: if (ENABLE_VFP) begin
                                        if (uop0.sub_op >= 4'd1 && uop0.sub_op <= 4'd8) begin
                                            vfp_s[uop0.vfp_vd] <= vfp_res;
                                            fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                            dbg_s0_vfp_we <= 1'b1; dbg_s0_vfp_wa <= uop0.vfp_vd; dbg_s0_vfp_wd <= vfp_res;
                                        end else case (uop0.vfp_op)
                                            VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S: begin
                                                vfp_s[uop0.vfp_vd] <= vfp_res;
                                                fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                                dbg_s0_vfp_we <= 1'b1; dbg_s0_vfp_wa <= uop0.vfp_vd; dbg_s0_vfp_wd <= vfp_res;
                                            end
                                            VFP_MOV_G2S: begin
                                                vfp_s[uop0.vfp_vd] <= s0_rn;
                                                dbg_s0_vfp_we <= 1'b1; dbg_s0_vfp_wa <= uop0.vfp_vd; dbg_s0_vfp_wd <= s0_rn;
                                            end
                                            VFP_MOV_S2G: begin
                                                write_banked_gpr(uop0.rd, vfp_s[uop0.vfp_vn]);
                                                dbg_s0_we0 <= 1'b1; dbg_s0_wa0 <= uop0.rd; dbg_s0_wd0 <= vfp_s[uop0.vfp_vn];
                                            end
                                            VFP_CMP_F32, VFP_CMPZ_F32: begin
                                                fpscr_nzcv     <= vfp_nzcv_out;
                                                fpscr_low[4:0] <= fpscr_low[4:0] | vfp_exc_out;
                                                mid_fpscr_nzcv = vfp_nzcv_out;
                                            end
                                            VFP_MRS: begin
                                                if (!uop0.set_flags) begin
                                                    logic [31:0] vsv;
                                                    case (uop0.sysm[3:0])
                                                        4'd0:    vsv = 32'h4102_3075;
                                                        4'd1:    vsv = {fpscr_nzcv, fpscr_low};
                                                        4'd6:    vsv = 32'h0111_1111;
                                                        4'd7:    vsv = 32'h1011_0222;
                                                        4'd8:    vsv = vfp_fpexc;
                                                        default: vsv = 32'd0;
                                                    endcase
                                                    write_banked_gpr(uop0.rd, vsv);
                                                    dbg_s0_we0 <= 1'b1; dbg_s0_wa0 <= uop0.rd; dbg_s0_wd0 <= vsv;
                                                end
                                            end
                                            VFP_LDR_32: begin
                                                logic [31:0] fw;
                                                if (dc_hit) begin
                                                    fw               = dcache_data[dc_idx];
                                                    perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                                end else begin
                                                    fw = dbus_rdata_fwd;
                                                    if (dmmu_cache && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                        dcache_valid[dc_idx] <= 1'b1;
                                                        dcache_tag[dc_idx]   <= dc_tag;
                                                        dcache_data[dc_idx]  <= fw;
                                                    end
                                                end
                                                vfp_s[uop0.vfp_vd] <= fw;
                                                dbg_s0_vfp_we <= 1'b1; dbg_s0_vfp_wa <= uop0.vfp_vd; dbg_s0_vfp_wd <= fw;
                                            end
                                            VFP_STR_32: begin
                                                dbus_req   <= 1'b1;
                                                dbus_we    <= 1'b1;
                                                dbus_be    <= 4'b1111;
                                                dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                                dbus_wdata <= vfp_s[uop0.vfp_vd];
                                                if (dc_hit) dcache_data[dc_idx] <= vfp_s[uop0.vfp_vd];
                                            end
                                            default: ;
                                        endcase
                                    end

                                    default: ;
                                endcase
                            end

                            dbg_s0_fpscr_nzcv <= mid_fpscr_nzcv;
                            dbg_s0_psr        <= {s0_post_nzcv, s0_post_q, 2'b00, 9'd0, 6'd0, 1'b0,
                                                  cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};

                            // ---- Commit Slot 1 (Pipe 1 ALU / Dedicated Branch Pipe / Shared LSU / Shared VFP) ----
                            pc <= pc_after_s1;
                            if (cond1_pass) begin
                                case (uop1.uclass)
                                    UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC: begin
                                        if (uop1.set_flags) final_nzcv = s1_alu_nzcv;
                                        if (uop1.rd_write)  write_banked_gpr(uop1.rd, s1_alu_res);
                                    end

                                    UOP_BRANCH: begin
                                        if (!uop1.cbz_check ||
                                            (!uop1.cbz_nz && s1_rn == 32'd0) ||
                                            ( uop1.cbz_nz && s1_rn != 32'd0)) begin
                                            if (uop1.branch_link)
                                                write_banked_gpr(4'd14, cpsr_t ? (pc_after_s1 | 32'd1) : pc_after_s1);
                                            if (!cpsr_t && uop1.sub_op == 4'd1) begin
                                                cpsr_t <= 1'b1;
                                                pc     <= (pc_slot1 + 32'd8 + uop1.imm32) & 32'hFFFF_FFFE;
                                            end else if (cpsr_t && uop1.sub_op == 4'd2) begin
                                                cpsr_t <= 1'b0;
                                                pc     <= (((pc_slot1 + 32'd4) & 32'hFFFF_FFFC) + uop1.imm32) & 32'hFFFF_FFFC;
                                            end else if (cpsr_t) begin
                                                pc     <= (pc_slot1 + 32'd4 + uop1.imm32) & 32'hFFFF_FFFE;
                                            end else begin
                                                pc     <= (pc_slot1 + 32'd8 + uop1.imm32) & 32'hFFFF_FFFC;
                                            end
                                            cpsr_it <= 8'h00;
                                        end
                                    end

                                    UOP_LOAD: begin
                                        logic [31:0] raw_w, rval;
                                        if (uop1.mem_wb && uop1.rn != uop1.rd)
                                            write_banked_gpr(uop1.rn, ls1_wb_va);
                                        if (dc_hit) begin
                                            raw_w            = dcache_data[dc_idx];
                                            perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                        end else begin
                                            raw_w = dbus_rdata_fwd;
                                            if (dmmu_cache && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                dcache_valid[dc_idx] <= 1'b1;
                                                dcache_tag[dc_idx]   <= dc_tag;
                                                dcache_data[dc_idx]  <= raw_w;
                                            end
                                        end
                                        rval = extract_load_data(raw_w, dmmu_paddr[1:0], uop1.mem_size, uop1.mem_signed);
                                        write_banked_gpr(uop1.rd, rval);
                                    end

                                    UOP_STORE: begin
                                        logic [3:0]  wbe;
                                        logic [31:0] wdat;
                                        if (uop1.mem_wb)
                                            write_banked_gpr(uop1.rn, ls1_wb_va);
                                        format_store_data(s1_ra, dmmu_paddr[1:0], uop1.mem_size, wbe, wdat);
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

                                    UOP_VFP: if (ENABLE_VFP) begin
                                        if (uop1.sub_op >= 4'd1 && uop1.sub_op <= 4'd8) begin
                                            vfp_s[uop1.vfp_vd] <= vfp_res;
                                            fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                        end else case (uop1.vfp_op)
                                            VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S: begin
                                                vfp_s[uop1.vfp_vd] <= vfp_res;
                                                fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                            end
                                            VFP_MOV_G2S:
                                                vfp_s[uop1.vfp_vd] <= s1_rn;
                                            VFP_MOV_S2G:
                                                write_banked_gpr(uop1.rd, vfp_s[uop1.vfp_vn]);
                                            VFP_CMP_F32, VFP_CMPZ_F32: begin
                                                fpscr_nzcv     <= vfp_nzcv_out;
                                                fpscr_low[4:0] <= fpscr_low[4:0] | vfp_exc_out;
                                            end
                                            default: ;
                                        endcase
                                    end

                                    default: ;
                                endcase
                            end

                            cpsr_nzcv <= final_nzcv;
                        end
                        // -----------------------------------------------------
                        // 5b. Slot 0 Alignment Fault (SCTLR.A=1 or Strongly-Ordered SCTLR.M=0)
                        // -----------------------------------------------------
                        else if (cond0_pass && s0_align_fault) begin
                            cp15_dfar      <= ls0_eff_va;
                            cp15_dfsr      <= {20'd0, s0_is_store, 7'd0, 4'h1};
                            spsr_abt       <= pack_cpsr();
                            abt_lr         <= pc + 32'd8;
                            cpsr_mode      <= MODE_ABT;
                            cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            excl_armed     <= 1'b0;
                            pc             <= exc_vec_base() + 32'h0000_0010;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= pc;
                        end
                        // -----------------------------------------------------
                        // 6. Slot 0 Data MMU Miss -> Hardware Page-Table Walk
                        // -----------------------------------------------------
                        else if (s0_need_dmmu_run && !dmmu_hit) begin
                            if (ptw_pd_disabled(lsu_check_va)) begin
                                cp15_dfar      <= lsu_check_va;
                                cp15_dfsr      <= {20'd0, lsu_check_wr, 7'd0, 4'h5};
                                spsr_abt       <= pack_cpsr();
                                abt_lr         <= pc + 32'd8;
                                cpsr_mode      <= MODE_ABT;
                                cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                excl_armed     <= 1'b0;
                                pc             <= exc_vec_base() + 32'h0000_0010;
                                dbg_trap_event <= 1'b1;
                                dbg_exec_pc0   <= pc;
                            end else begin
                                ptw_va        <= lsu_check_va;
                                ptw_is_ifetch <= 1'b0;
                                ptw_is_write  <= lsu_check_wr;
                                ptw_ret_multi <= 1'b0; ptw_ret_dual <= 1'b0; ptw_ret_una <= 1'b0;
                                exec_pc_Hold  <= pc;
                                dbus_req      <= 1'b1;
                                dbus_we       <= 1'b0;
                                dbus_paddr    <= calc_l1_pte_pa(lsu_check_va);
                                perf_tlb_walks<= perf_tlb_walks + 32'd1;
                                state         <= ST_PTW_L1;
                            end
                        end
                        // -----------------------------------------------------
                        // 7. Slot 0 Data MMU Permission/Domain Fault -> Data Abort
                        // -----------------------------------------------------
                        else if (s0_need_dmmu_run && dmmu_fault) begin
                            cp15_dfar      <= lsu_check_va;
                            cp15_dfsr      <= {20'd0, lsu_check_wr, dmmu_fs[4], 2'b00, dmmu_dom, dmmu_fs[3:0]};
                            spsr_abt       <= pack_cpsr();
                            abt_lr         <= pc + 32'd8;
                            cpsr_mode      <= MODE_ABT;
                            cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            excl_armed     <= 1'b0;
                            pc             <= exc_vec_base() + 32'h0000_0010;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= pc;
                        end
                        // -----------------------------------------------------
                        // 8. Normal Single-Issue Slot 0 Retirement
                        // -----------------------------------------------------
                        else begin
                            logic is_multicycle;
                            is_multicycle = cond0_pass &&
                                            ((uop0.uclass inside {UOP_MULTI_MEM, UOP_DUAL_MEM, UOP_TBB}) ||
                                             (uop0.uclass == UOP_VFP && uop0.sub_op == 4'd10) ||
                                             s0_cross_word);

                            pc           <= pc_slot1;
                            exec_pc_Hold <= pc;
                            perf_instret <= perf_instret + 32'd1;
                            if (!is_multicycle) begin
                                dbg_retire_cnt <= 2'd1;
                                dbg_exec_pc0   <= pc;
                            end

                            if (cpsr_t && it_is_active(cpsr_it) && uop0.uclass != UOP_IT)
                                cpsr_it <= it_advance(cpsr_it);

                            if (cond0_pass) begin
                                case (uop0.uclass)
                                    UOP_IT: cpsr_it <= uop0.sysm;

                                    UOP_ALU, UOP_MOVT, UOP_MUL, UOP_DIV, UOP_BITFIELD, UOP_MISC: begin
                                        if (uop0.set_flags && !(uop0.rd_write && uop0.rd == 4'd15))
                                            cpsr_nzcv <= s0_alu_nzcv;
                                        cpsr_q <= s0_alu_q;
                                        if (uop0.rd_write) begin
                                            if (uop0.rd == 4'd15) begin
                                                if (uop0.set_flags && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                                    logic [31:0] sp_v;
                                                    sp_v = read_spsr(cpsr_mode);
                                                    unpack_to_cpsr(sp_v);
                                                    pc <= sp_v[5] ? {s0_alu_res[31:1], 1'b0} : {s0_alu_res[31:2], 2'b00};
                                                end else begin
                                                    logic new_t;
                                                    new_t   = cpsr_t ? 1'b1 : s0_alu_res[0];
                                                    cpsr_t  <= new_t;
                                                    pc      <= new_t ? {s0_alu_res[31:1], 1'b0} : {s0_alu_res[31:2], 2'b00};
                                                    cpsr_it <= 8'h00;
                                                end
                                            end else begin
                                                write_banked_gpr(uop0.rd, s0_alu_res);
                                            end
                                        end
                                    end

                                    UOP_MULL: begin
                                        if (uop0.set_flags) cpsr_nzcv <= s0_alu_nzcv;
                                        write_banked_gpr(uop0.rd, s0_alu_res);
                                        write_banked_gpr(uop0.ra, s0_alu_hi);
                                    end

                                    UOP_BRANCH: begin
                                        if (s0_branch_taken) begin
                                            if (uop0.branch_link)
                                                write_banked_gpr(4'd14, cpsr_t ? (pc_slot1 | 32'd1) : pc_slot1);
                                            if (!cpsr_t && uop0.sub_op == 4'd1) begin
                                                cpsr_t <= 1'b1;
                                                pc     <= (pc + 32'd8 + uop0.imm32) & 32'hFFFF_FFFE;
                                            end else if (cpsr_t && uop0.sub_op == 4'd2) begin
                                                cpsr_t <= 1'b0;
                                                pc     <= (((pc + 32'd4) & 32'hFFFF_FFFC) + uop0.imm32) & 32'hFFFF_FFFC;
                                            end else if (cpsr_t) begin
                                                pc     <= (pc + 32'd4 + uop0.imm32) & 32'hFFFF_FFFE;
                                            end else begin
                                                pc     <= (pc + 32'd8 + uop0.imm32) & 32'hFFFF_FFFC;
                                            end
                                            cpsr_it <= 8'h00;
                                        end
                                    end

                                    UOP_BX: begin
                                        if (uop0.branch_link)
                                            write_banked_gpr(4'd14, cpsr_t ? (pc_slot1 | 32'd1) : pc_slot1);
                                        cpsr_t  <= s0_rm[0];
                                        pc      <= s0_rm[0] ? {s0_rm[31:1], 1'b0} : {s0_rm[31:2], 2'b00};
                                        cpsr_it <= 8'h00;
                                    end

                                    UOP_SVC_SMC: begin
                                        excl_armed <= 1'b0;
                                        if (uop0.sub_op == 4'd1 && cpsr_mode != MODE_USR) begin
                                            spsr_mon  <= pack_cpsr();
                                            mon_lr    <= pc_slot1;
                                            cpsr_mode <= MODE_MON;
                                            cpsr_a    <= 1'b1; cpsr_i <= 1'b1; cpsr_f <= 1'b1;
                                            cpsr_t    <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                            pc        <= exc_vec_base() + 32'h0000_0008;
                                        end else begin
                                            spsr_svc  <= pack_cpsr();
                                            svc_lr    <= pc_slot1;
                                            cpsr_mode <= MODE_SVC;
                                            cpsr_i    <= 1'b1;
                                            cpsr_t    <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                            pc        <= exc_vec_base() + 32'h0000_0008;
                                        end
                                    end

                                    UOP_LOAD: begin
                                        if (s0_cross_word) begin
                                            logic [31:0] raw0;
                                            if (uop0.mem_wb && uop0.rn != uop0.rd)
                                                write_banked_gpr(uop0.rn, ls0_wb_va);
                                            raw0         = dc_hit ? dcache_data[dc_idx] : dbus_rdata_fwd;
                                            una_low_word <= raw0;
                                            una_is_load  <= 1'b1;
                                            una_signed   <= uop0.mem_signed;
                                            una_size     <= uop0.mem_size;
                                            una_boff     <= ls0_eff_va[1:0];
                                            una_rd       <= uop0.rd;
                                            una_va1      <= {ls0_eff_va[31:2], 2'b00} + 32'd4;
                                            una_step     <= 1'b0;
                                            state        <= ST_UNALIGN;
                                        end else begin
                                            logic [31:0] raw_w, rval;
                                            if (uop0.mem_wb && uop0.rn != uop0.rd)
                                                write_banked_gpr(uop0.rn, ls0_wb_va);
                                            if (uop0.mem_excl) begin
                                                excl_armed      <= 1'b1;
                                                excl_addr_local <= dmmu_paddr[31:2];
                                                excl_access <= {dmmu_paddr[1:0],uop0.mem_size};
                                            end
                                            if (dc_hit && !uop0.mem_excl) begin
                                                raw_w            = dcache_data[dc_idx];
                                                perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                            end else begin
                                                raw_w = dbus_rdata_fwd;
                                                if (dmmu_cache && !uop0.mem_excl && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                    dcache_valid[dc_idx] <= 1'b1;
                                                    dcache_tag[dc_idx]   <= dc_tag;
                                                    dcache_data[dc_idx]  <= raw_w;
                                                end
                                            end
                                            rval = extract_load_data(raw_w, dmmu_paddr[1:0], uop0.mem_size, uop0.mem_signed);
                                            if (uop0.rd == 4'd15) begin
                                                cpsr_t  <= rval[0];
                                                pc      <= rval[0] ? {rval[31:1], 1'b0} : {rval[31:2], 2'b00};
                                                cpsr_it <= 8'h00;
                                            end else begin
                                                write_banked_gpr(uop0.rd, rval);
                                            end
                                        end
                                    end

                                    UOP_STORE: begin
                                        if (s0_cross_word) begin
                                            logic [3:0]  be0;
                                            logic [31:0] wd0;
                                            if (uop0.mem_wb)
                                                write_banked_gpr(uop0.rn, ls0_wb_va);
                                            case (ls0_eff_va[1:0])
                                                2'b01:   begin be0 = 4'b1110; wd0 = {s0_ra[23:0], 8'd0};  end
                                                2'b10:   begin be0 = 4'b1100; wd0 = {s0_ra[15:0], 16'd0}; end
                                                default: begin be0 = 4'b1000; wd0 = {s0_ra[7:0],  24'd0}; end
                                            endcase
                                            dbus_req   <= 1'b1;
                                            dbus_we    <= 1'b1;
                                            dbus_be    <= be0;
                                            dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                            dbus_wdata <= wd0;
                                            if (dc_hit) begin
                                                for (int b = 0; b < 4; b++)
                                                    if (be0[b]) dcache_data[dc_idx][8*b +: 8] <= wd0[8*b +: 8];
                                            end
                                            una_is_load <= 1'b0;
                                            una_size    <= uop0.mem_size;
                                            una_boff    <= ls0_eff_va[1:0];
                                            una_wdata   <= s0_ra;
                                            una_va1     <= {ls0_eff_va[31:2], 2'b00} + 32'd4;
                                            una_step    <= 1'b0;
                                            state       <= ST_UNALIGN;
                                        end else begin
                                            logic [3:0]  wbe;
                                            logic [31:0] wdat;
                                            if (uop0.mem_wb)
                                                write_banked_gpr(uop0.rn, ls0_wb_va);
                                            format_store_data(s0_ra, dmmu_paddr[1:0], uop0.mem_size, wbe, wdat);
                                            if (uop0.mem_excl) begin
                                                excl_armed <= 1'b0;
                                                if (excl_armed && excl_addr_local == dmmu_paddr[31:2] && excl_strex_ok &&
                                                    excl_access == {dmmu_paddr[1:0],uop0.mem_size}) begin
                                                    write_banked_gpr(uop0.rd, 32'd0);
                                                    dbus_req   <= 1'b1;
                                                    dbus_we    <= 1'b1;
                                                    dbus_be    <= wbe;
                                                    dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                                    dbus_wdata <= wdat;
                                                    if (dc_hit) begin
                                                        for (int b = 0; b < 4; b++)
                                                            if (wbe[b]) dcache_data[dc_idx][8*b +: 8] <= wdat[8*b +: 8];
                                                    end
                                                end else begin
                                                    write_banked_gpr(uop0.rd, 32'd1);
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
                                    end

                                    UOP_MULTI_MEM: begin
                                        if ((uop0.sub_op[3] || uop0.sub_op[1]) && (cpsr_mode == MODE_USR)) begin
                                            // Privileged-only SRS/RFE or LDM^/STM^ in MODE_USR -> Undefined Trap!
                                            perf_instret   <= perf_instret; // cancel +1
                                            spsr_und       <= pack_cpsr();
                                            und_lr         <= pc + (cpsr_t ? 32'd2 : 32'd4);
                                            cpsr_mode      <= MODE_UND;
                                            cpsr_i         <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                            pc             <= exc_vec_base() + 32'h0000_0004;
                                            dbg_trap_event <= 1'b1;
                                            dbg_exec_pc0   <= pc;
                                        end else if (uop0.sub_op[3]) begin
                                            // SRS / RFE
                                            multi_kind      <= 2'b01;
                                            multi_cnt       <= 7'd0;
                                            multi_is_load   <= uop0.sub_op[0];
                                            multi_va        <= multi_start_va_comb;
                                            multi_wb_val    <= multi_wb_va_comb;
                                            multi_rn        <= uop0.sub_op[0] ? uop0.rn : 4'd13;
                                            multi_wb_mode   <= uop0.sub_op[0] ? cpsr_mode : arm_mode_e'(uop0.imm32[4:0]);
                                            multi_do_wb     <= uop0.mem_wb;
                                            multi_w0        <= read_gpr(4'd14);
                                            multi_w1        <= read_spsr(cpsr_mode);
                                            state           <= ST_MULTI_STEP;
                                        end else begin
                                            // LDM / STM (including LDM^ / STM^)
                                            multi_kind      <= 2'b00;
                                            multi_mask      <= uop0.reglist;
                                            multi_is_load   <= uop0.sub_op[0];
                                            multi_s_bit     <= uop0.sub_op[1];
                                            multi_user_bank <= uop0.sub_op[1] && !(uop0.sub_op[0] && uop0.reglist[15]);
                                            multi_rn        <= uop0.rn;
                                            multi_wb_mode   <= cpsr_mode;
                                            multi_do_wb     <= uop0.mem_wb && !(uop0.sub_op[0] && uop0.reglist[uop0.rn]);
                                            multi_va        <= multi_start_va_comb;
                                            multi_wb_val    <= multi_wb_va_comb;
                                            state           <= ST_MULTI_STEP;
                                        end
                                    end

                                    UOP_DUAL_MEM: begin
                                        dual_va      <= ls0_eff_va;
                                        dual_rt      <= uop0.rd;
                                        dual_rt2     <= uop0.ra;
                                        dual_is_load <= uop0.sub_op[0];
                                        dual_step    <= 1'b0;
                                        dual_wd0     <= s0_rdv;
                                        dual_wd1     <= s0_ra;
                                        if (uop0.mem_wb && !(uop0.sub_op[0] && (uop0.rn == uop0.rd || uop0.rn == uop0.ra)))
                                            write_banked_gpr(uop0.rn, ls0_wb_va);
                                        state        <= ST_DUAL_STEP;
                                    end

                                    UOP_TBB: begin
                                        tbb_is_half <= uop0.sub_op[0];
                                        tbb_base_pc <= pc + 32'd4;
                                        tbb_boff    <= dmmu_paddr[1:0];
                                        dbus_req    <= 1'b1;
                                        dbus_we     <= 1'b0;
                                        dbus_paddr  <= {dmmu_paddr[31:2], 2'b00};
                                        state       <= ST_TBB_WAIT;
                                    end

                                    UOP_CP15: begin
                                        logic usr_ok;
                                        usr_ok = (uop0.cp_opc1 == 3'd0 && uop0.cp_crn == 4'd13 && uop0.cp_crm == 4'd0 &&
                                                  (uop0.cp_opc2 == 3'd2 || (uop0.cp_opc2 == 3'd3 && uop0.cp_read))) ||
                                                 (uop0.cp_opc1 == 3'd0 && uop0.cp_crn == 4'd9 && cp15_pmuserenr[0]) ||
                                                 (!uop0.cp_read && uop0.cp_opc1 == 3'd0 && uop0.cp_crn == 4'd7 &&
                                                  ((uop0.cp_crm == 4'd5 && uop0.cp_opc2 == 3'd4) ||
                                                   (uop0.cp_crm == 4'd10 && (uop0.cp_opc2 == 3'd4 || uop0.cp_opc2 == 3'd5))));

                                        if (cpsr_mode == MODE_USR && !usr_ok) begin
                                            perf_instret   <= perf_instret; // cancel +1
                                            spsr_und       <= pack_cpsr();
                                            und_lr         <= pc + (cpsr_t ? 32'd2 : 32'd4);
                                            cpsr_mode      <= MODE_UND;
                                            cpsr_i         <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                            pc             <= exc_vec_base() + 32'h0000_0004;
                                            dbg_retire_cnt <= 2'd0;
                                            dbg_trap_event <= 1'b1;
                                            dbg_exec_pc0   <= pc;
                                        end else if (uop0.cp_read) begin
                                            logic [31:0] cp_v;
                                            cp_v = 32'd0;
                                            if (uop0.cp_opc1 == 3'd4 && uop0.cp_crn == 4'd15) begin
                                                cp_v = PERIPHBASE; // MRC p15, 4, Rd, c15, c0, 0 -> CBAR!
                                            end else if (uop0.cp_opc1 == 3'd1 && uop0.cp_crn == 4'd0) begin
                                                cp_v = (uop0.cp_opc2 == 3'd1) ? 32'h0920_0003 : 32'h7000_0039; // CLIDR / CCSIDR
                                            end else begin
                                                case ({uop0.cp_crn, uop0.cp_crm, uop0.cp_opc2})
                                                    {4'd0,  4'd0,  3'd0}: cp_v = 32'h4C0F_C075; // Radix-Max0Performance Cortex-A7-Class MIDR!
                                                    {4'd0,  4'd0,  3'd1}: cp_v = 32'h8444_8004; // CTR
                                                    {4'd0,  4'd0,  3'd5}: cp_v = {1'b1, 21'd0, 2'(NUM_CORES-1), 5'd0, 3'(CORE_ID)}; // MPIDR
                                                    {4'd0,  4'd1,  3'd0}: cp_v = 32'h0000_0031; // ID_PFR0
                                                    {4'd0,  4'd1,  3'd1}: cp_v = 32'h0000_0011; // ID_PFR1
                                                    {4'd0,  4'd1,  3'd4}: cp_v = 32'h0010_0103; // ID_MMFR0
                                                    {4'd1,  4'd0,  3'd0}: cp_v = cp15_sctlr;
                                                    {4'd1,  4'd0,  3'd1}: cp_v = cp15_actlr;
                                                    {4'd1,  4'd0,  3'd2}: cp_v = cp15_cpacr;
                                                    {4'd1,  4'd1,  3'd0}: cp_v = cp15_scr;
                                                    {4'd2,  4'd0,  3'd0}: cp_v = cp15_ttbr0;
                                                    {4'd2,  4'd0,  3'd1}: cp_v = cp15_ttbr1;
                                                    {4'd2,  4'd0,  3'd2}: cp_v = cp15_ttbcr;
                                                    {4'd3,  4'd0,  3'd0}: cp_v = cp15_dacr;
                                                    {4'd5,  4'd0,  3'd0}: cp_v = cp15_dfsr;
                                                    {4'd5,  4'd0,  3'd1}: cp_v = cp15_ifsr;
                                                    {4'd6,  4'd0,  3'd0}: cp_v = cp15_dfar;
                                                    {4'd6,  4'd0,  3'd2}: cp_v = cp15_ifar;
                                                    {4'd9,  4'd12, 3'd0}: cp_v = cp15_pmcr;
                                                    {4'd9,  4'd12, 3'd1},
                                                    {4'd9,  4'd12, 3'd2}: cp_v = cp15_pmcntenset;
                                                    {4'd9,  4'd12, 3'd5}: cp_v = cp15_pmselr;
                                                    {4'd9,  4'd13, 3'd0}: cp_v = cp15_pmccntr;    // PMCCNTR cycle counter
                                                    {4'd9,  4'd13, 3'd1}: cp_v = cp15_pmxevtyper;
                                                    {4'd9,  4'd13, 3'd2}: cp_v = (cp15_pmselr[0]) ? perf_instret : cp15_pmxevcntr; // PMXEVCNTR dual-issue counter!
                                                    {4'd9,  4'd14, 3'd0}: cp_v = cp15_pmuserenr;
                                                    {4'd12, 4'd0,  3'd0}: cp_v = cp15_vbar;
                                                    {4'd13, 4'd0,  3'd1}: cp_v = cp15_contextidr;
                                                    {4'd13, 4'd0,  3'd2}: cp_v = cp15_tpidrurw;
                                                    {4'd13, 4'd0,  3'd3}: cp_v = cp15_tpidruro;
                                                    {4'd13, 4'd0,  3'd4}: cp_v = cp15_tpidrprw;
                                                    {4'd15, 4'd0,  3'd0}: cp_v = PERIPHBASE;
                                                    default:              cp_v = 32'd0;
                                                endcase
                                            end
                                            if (uop0.rd == 4'd15) cpsr_nzcv <= cp_v[31:28];
                                            else                  write_banked_gpr(uop0.rd, cp_v);
                                        end else begin
                                            case (uop0.cp_crn)
                                                4'd1: begin
                                                    if (uop0.cp_crm == 4'd0) begin
                                                        if (uop0.cp_opc2 == 3'd0)      cp15_sctlr <= s0_rn;
                                                        else if (uop0.cp_opc2 == 3'd1) cp15_actlr <= s0_rn;
                                                        else if (uop0.cp_opc2 == 3'd2) cp15_cpacr <= s0_rn;
                                                    end else if (uop0.cp_crm == 4'd1 && uop0.cp_opc2 == 3'd0) begin
                                                        cp15_scr <= s0_rn;
                                                    end
                                                end
                                                4'd2: begin
                                                    if (uop0.cp_opc2 == 3'd0)      cp15_ttbr0 <= s0_rn;
                                                    else if (uop0.cp_opc2 == 3'd1) cp15_ttbr1 <= s0_rn;
                                                    else if (uop0.cp_opc2 == 3'd2) cp15_ttbcr <= s0_rn;
                                                end
                                                4'd3: cp15_dacr <= s0_rn;
                                                4'd5: if (uop0.cp_opc2 == 3'd0) cp15_dfsr <= s0_rn;
                                                      else                      cp15_ifsr <= s0_rn;
                                                4'd6: if (uop0.cp_opc2 == 3'd0) cp15_dfar <= s0_rn;
                                                      else                      cp15_ifar <= s0_rn;
                                                4'd7: begin
                                                    if (uop0.cp_crm == 4'd6 || uop0.cp_crm == 4'd14 || uop0.cp_crm == 4'd7) begin
                                                        for (int i = 0; i < DCACHE_LINES; i++) dcache_valid[i] <= 1'b0;
                                                    end
                                                end
                                                4'd8: begin
                                                    // TLBIALL (opc2=0), TLBIMVA/TLBIMVAA (opc2=1/3), TLBIASID (opc2=2)
                                                    if (uop0.cp_opc2 == 3'd1 || uop0.cp_opc2 == 3'd3) begin
                                                        for (int i = 0; i < TLB_ENTRIES; i++) begin
                                                            if (tlb_valid[i] &&
                                                                ((tlb_is_sec[i] && tlb_vpn[i][19:8] == s0_rn[31:20]) ||
                                                                 (!tlb_is_sec[i] && tlb_vpn[i] == s0_rn[31:12])))
                                                                tlb_valid[i] <= 1'b0;
                                                        end
                                                    end else if (uop0.cp_opc2 == 3'd2) begin
                                                        for (int i = 0; i < TLB_ENTRIES; i++) begin
                                                            if (tlb_valid[i] && tlb_ng[i] && tlb_asid[i] == s0_rn[7:0])
                                                                tlb_valid[i] <= 1'b0;
                                                        end
                                                    end else begin
                                                        for (int i = 0; i < TLB_ENTRIES; i++) tlb_valid[i] <= 1'b0;
                                                    end
                                                end
                                                4'd9: begin
                                                    if (uop0.cp_crm == 4'd12) begin
                                                        if (uop0.cp_opc2 == 3'd0) begin
                                                            cp15_pmcr <= (cp15_pmcr & 32'hFFFF_FF00) | (s0_rn & 32'h0000_0039);
                                                            if (s0_rn[2]) cp15_pmccntr   <= 32'd0;
                                                            if (s0_rn[1]) cp15_pmxevcntr <= 32'd0;
                                                        end else if (uop0.cp_opc2 == 3'd1) begin
                                                            cp15_pmcntenset <= cp15_pmcntenset | s0_rn;
                                                        end else if (uop0.cp_opc2 == 3'd2) begin
                                                            cp15_pmcntenset <= cp15_pmcntenset & ~s0_rn;
                                                        end else if (uop0.cp_opc2 == 3'd5) begin
                                                            cp15_pmselr <= s0_rn & 32'h1F;
                                                        end
                                                    end else if (uop0.cp_crm == 4'd13) begin
                                                        if (uop0.cp_opc2 == 3'd0)      cp15_pmccntr    <= s0_rn;
                                                        else if (uop0.cp_opc2 == 3'd1) cp15_pmxevtyper <= s0_rn;
                                                        else if (uop0.cp_opc2 == 3'd2) cp15_pmxevcntr  <= s0_rn;
                                                    end else if (uop0.cp_crm == 4'd14 && uop0.cp_opc2 == 3'd0) begin
                                                        cp15_pmuserenr <= s0_rn & 32'h1;
                                                    end
                                                end
                                                4'd12: cp15_vbar <= {s0_rn[31:5], 5'd0};
                                                4'd13: begin
                                                    case (uop0.cp_opc2)
                                                        3'd1: cp15_contextidr <= s0_rn;
                                                        3'd2: cp15_tpidrurw   <= s0_rn;
                                                        3'd3: if (cpsr_mode != MODE_USR) cp15_tpidruro <= s0_rn;
                                                        3'd4: if (cpsr_mode != MODE_USR) cp15_tpidrprw <= s0_rn;
                                                        default: ;
                                                    endcase
                                                end
                                                default: ;
                                            endcase
                                        end
                                    end

                                    UOP_SYS_PSR: begin
                                        if (uop0.sub_op == 4'd4) begin
                                            if (cpsr_mode != MODE_USR) begin
                                                if (uop0.imm32[19]) begin
                                                    if (uop0.imm32[8]) cpsr_a <= uop0.imm32[18];
                                                    if (uop0.imm32[7]) cpsr_i <= uop0.imm32[18];
                                                    if (uop0.imm32[6]) cpsr_f <= uop0.imm32[18];
                                                end
                                                if (uop0.imm32[17]) cpsr_mode <= arm_mode_e'(uop0.imm32[4:0]);
                                            end
                                        end else if (uop0.sub_op == 4'd5) begin
                                            if (cpsr_mode != MODE_USR) begin
                                                if (uop0.imm32[2]) cpsr_a <= uop0.imm32[4];
                                                if (uop0.imm32[1]) cpsr_i <= uop0.imm32[4];
                                                if (uop0.imm32[0]) cpsr_f <= uop0.imm32[4];
                                            end
                                        end else if (!uop0.sub_op[0]) begin
                                            write_banked_gpr(uop0.rd, uop0.sub_op[1] ? read_spsr(cpsr_mode) : (pack_cpsr() & 32'hF8FF_03DF));
                                        end else begin
                                            logic [31:0] mval, bmask, cur_spsr;
                                            mval  = uop0.use_imm ? uop0.imm32 : s0_rn;
                                            bmask = {{8{uop0.sysm[3]}}, {8{uop0.sysm[2]}}, {8{uop0.sysm[1]}}, {8{uop0.sysm[0]}}};
                                            if (uop0.sub_op[1]) begin
                                                cur_spsr = ((read_spsr(cpsr_mode) & ~bmask) | (mval & bmask)) & 32'hFFDF_FFFF;
                                                case (cpsr_mode)
                                                    MODE_FIQ: spsr_fiq <= cur_spsr;
                                                    MODE_IRQ: spsr_irq <= cur_spsr;
                                                    MODE_SVC: spsr_svc <= cur_spsr;
                                                    MODE_ABT: spsr_abt <= cur_spsr;
                                                    MODE_UND: spsr_und <= cur_spsr;
                                                    MODE_MON: spsr_mon <= cur_spsr;
                                                    default: ;
                                                endcase
                                            end else begin
                                                if (uop0.sysm[3]) {cpsr_nzcv, cpsr_q} <= mval[31:27];
                                                if (uop0.sysm[1] && cpsr_mode != MODE_USR) cpsr_a <= mval[8];
                                                if (uop0.sysm[0] && cpsr_mode != MODE_USR) begin
                                                    cpsr_i    <= mval[7];
                                                    cpsr_f    <= mval[6];
                                                    cpsr_mode <= arm_mode_e'(mval[4:0]);
                                                end
                                            end
                                        end
                                    end

                                    UOP_VFP: if (ENABLE_VFP) begin
                                        if (uop0.sub_op >= 4'd1 && uop0.sub_op <= 4'd8) begin
                                            vfp_s[uop0.vfp_vd] <= vfp_res;
                                            fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                        end else if (uop0.sub_op == 4'd9) begin
                                            // VMSR FPSCR / FPEXC
                                            case (uop0.sysm[3:0])
                                                4'd1: begin fpscr_nzcv <= s0_rn[31:28]; fpscr_low <= s0_rn[27:0]; end
                                                4'd8: vfp_fpexc <= s0_rn & 32'h4000_0000;
                                                default: ;
                                            endcase
                                        end else if (uop0.sub_op == 4'd10) begin
                                            // VLDM / VSTM / VPUSH / VPOP / VLDR.64 / VSTR.64
                                            multi_kind    <= 2'b10;
                                            multi_cnt     <= uop0.sysm[6:0];
                                            multi_vreg    <= uop0.vfp_vd;
                                            multi_is_load <= uop0.is_signed;
                                            multi_rn      <= uop0.rn;
                                            multi_wb_mode <= cpsr_mode;
                                            multi_do_wb   <= uop0.mem_wb;
                                            multi_va      <= multi_start_va_comb;
                                            multi_wb_val  <= multi_wb_va_comb;
                                            state         <= ST_MULTI_STEP;
                                        end else if (uop0.sub_op == 4'd11) begin
                                            // 64-bit 2-reg VMOV
                                            if (uop0.mem_add) begin
                                                write_banked_gpr(uop0.rd, vfp_s[uop0.vfp_vm]);
                                                write_banked_gpr(uop0.ra, vfp_s[uop0.vfp_vm + 5'd1]);
                                            end else begin
                                                vfp_s[uop0.vfp_vm]        <= s0_rdv;
                                                vfp_s[uop0.vfp_vm + 5'd1] <= s0_ra;
                                            end
                                        end else case (uop0.vfp_op)
                                            VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S: begin
                                                vfp_s[uop0.vfp_vd] <= vfp_res;
                                                fpscr_low[4:0]     <= fpscr_low[4:0] | vfp_exc_out;
                                            end
                                            VFP_MOV_G2S:
                                                vfp_s[uop0.vfp_vd] <= s0_rn;
                                            VFP_MOV_S2G:
                                                write_banked_gpr(uop0.rd, vfp_s[uop0.vfp_vn]);
                                            VFP_CMP_F32, VFP_CMPZ_F32: begin
                                                fpscr_nzcv     <= vfp_nzcv_out;
                                                fpscr_low[4:0] <= fpscr_low[4:0] | vfp_exc_out;
                                            end
                                            VFP_MRS: begin
                                                if (uop0.set_flags) cpsr_nzcv <= fpscr_nzcv;
                                                else begin
                                                    logic [31:0] vsv;
                                                    case (uop0.sysm[3:0])
                                                        4'd0:    vsv = 32'h4102_3075;
                                                        4'd1:    vsv = {fpscr_nzcv, fpscr_low};
                                                        4'd6:    vsv = 32'h0111_1111;
                                                        4'd7:    vsv = 32'h1011_0222;
                                                        4'd8:    vsv = vfp_fpexc;
                                                        default: vsv = 32'd0;
                                                    endcase
                                                    write_banked_gpr(uop0.rd, vsv);
                                                end
                                            end
                                            VFP_LDR_32: begin
                                                logic [31:0] fw;
                                                if (dc_hit) begin
                                                    fw               = dcache_data[dc_idx];
                                                    perf_dcache_hits <= perf_dcache_hits + 32'd1;
                                                end else begin
                                                    fw = dbus_rdata_fwd;
                                                    if (dmmu_cache && !(snoop_valid && snoop_paddr == dmmu_paddr[31:2])) begin
                                                        dcache_valid[dc_idx] <= 1'b1;
                                                        dcache_tag[dc_idx]   <= dc_tag;
                                                        dcache_data[dc_idx]  <= fw;
                                                    end
                                                end
                                                vfp_s[uop0.vfp_vd] <= fw;
                                            end
                                            VFP_STR_32: begin
                                                dbus_req   <= 1'b1;
                                                dbus_we    <= 1'b1;
                                                dbus_be    <= 4'b1111;
                                                dbus_paddr <= {dmmu_paddr[31:2], 2'b00};
                                                dbus_wdata <= vfp_s[uop0.vfp_vd];
                                                if (dc_hit) dcache_data[dc_idx] <= vfp_s[uop0.vfp_vd];
                                            end
                                            default: ;
                                        endcase
                                    end

                                    UOP_BARRIER: begin
                                        if (uop0.sub_op == 4'd1) excl_armed <= 1'b0;
                                        if (uop0.sub_op == 4'd8 || uop0.sub_op == 4'd2) event_reg <= 1'b0;
                                    end

                                    default: ;
                                endcase
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // Multi-Register Burst Sequencer (LDM/STM, SRS/RFE, VLDM/VSTM)
                    // ---------------------------------------------------------
                    ST_MULTI_STEP: begin
                        logic done_m;
                        case (multi_kind)
                            2'b00:   done_m = (multi_mask == 16'd0);
                            2'b01:   done_m = (multi_cnt == 7'd2);
                            default: done_m = (multi_cnt == 7'd0);
                        endcase

                        if (done_m) begin
                            if (multi_do_wb) write_banked_gpr_mode(multi_rn, multi_wb_mode, multi_wb_val);
                            dbg_retire_cnt <= 2'd1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else begin
                            logic        m_hit, m_flt, m_cache;
                            logic [4:0]  m_fs;
                            logic [3:0]  m_dom;
                            logic [31:0] m_pa;
                            mmu_lookup(multi_va, ~multi_is_load, 1'b0, m_hit, m_flt, m_fs, m_dom, m_pa, m_cache);

                            if (!m_hit) begin
                                ptw_va        <= multi_va;
                                ptw_is_ifetch <= 1'b0;
                                ptw_is_write  <= ~multi_is_load;
                                ptw_ret_multi <= 1'b1; ptw_ret_dual <= 1'b0; ptw_ret_una <= 1'b0;
                                dbus_req      <= 1'b1; dbus_we <= 1'b0;
                                dbus_paddr    <= calc_l1_pte_pa(multi_va);
                                perf_tlb_walks<= perf_tlb_walks + 32'd1;
                                state         <= ST_PTW_L1;
                            end else if (m_flt) begin
                                perf_instret   <= perf_instret - 32'd1;
                                cp15_dfar      <= multi_va;
                                cp15_dfsr      <= {20'd0, ~multi_is_load, m_fs[4], 2'b00, m_dom, m_fs[3:0]};
                                spsr_abt       <= pack_cpsr();
                                abt_lr         <= exec_pc_Hold + 32'd8;
                                cpsr_mode      <= MODE_ABT;
                                cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                pc             <= exc_vec_base() + 32'h0000_0010;
                                dbg_trap_event <= 1'b1;
                                dbg_exec_pc0   <= exec_pc_Hold;
                                state          <= ST_RUN;
                            end else if (multi_kind == 2'b01) begin
                                // SRS / RFE
                                multi_va <= multi_va + 32'd4;
                                if (multi_is_load) begin
                                    dbus_req   <= 1'b1; dbus_we <= 1'b0;
                                    dbus_paddr <= {m_pa[31:2], 2'b00};
                                    state      <= ST_MULTI_WAIT;
                                end else begin
                                    logic [31:0] wd;
                                    wd = (multi_cnt == 7'd0) ? multi_w0 : multi_w1;
                                    dbus_req   <= 1'b1; dbus_we <= 1'b1; dbus_be <= 4'b1111;
                                    dbus_paddr <= {m_pa[31:2], 2'b00};
                                    dbus_wdata <= wd;
                                    if (dcache_valid[m_pa[DC_BITS+1:2]] && dcache_tag[m_pa[DC_BITS+1:2]] == m_pa[31:DC_BITS+2])
                                        dcache_data[m_pa[DC_BITS+1:2]] <= wd;
                                    multi_cnt <= multi_cnt + 7'd1;
                                end
                            end else if (multi_kind == 2'b10) begin
                                // VFP VLDM / VSTM / VPUSH / VPOP / VLDR.64 / VSTR.64
                                multi_va <= multi_va + 32'd4;
                                if (multi_is_load) begin
                                    dbus_req   <= 1'b1; dbus_we <= 1'b0;
                                    dbus_paddr <= {m_pa[31:2], 2'b00};
                                    state      <= ST_MULTI_WAIT;
                                end else begin
                                    dbus_req   <= 1'b1; dbus_we <= 1'b1; dbus_be <= 4'b1111;
                                    dbus_paddr <= {m_pa[31:2], 2'b00};
                                    dbus_wdata <= vfp_s[multi_vreg];
                                    if (dcache_valid[m_pa[DC_BITS+1:2]] && dcache_tag[m_pa[DC_BITS+1:2]] == m_pa[31:DC_BITS+2])
                                        dcache_data[m_pa[DC_BITS+1:2]] <= vfp_s[multi_vreg];
                                    multi_vreg <= multi_vreg + 5'd1;
                                    multi_cnt  <= multi_cnt - 7'd1;
                                end
                            end else begin
                                // GPR LDM / STM
                                logic [3:0] r;
                                r = lowest_bit16(multi_mask);
                                multi_mask <= multi_mask & ~(16'd1 << r);
                                multi_va   <= multi_va + 32'd4;
                                if (multi_is_load) begin
                                    if (multi_do_wb && (multi_mask == (16'd1 << r))) begin
                                        if (multi_rn != r) write_banked_gpr_mode(multi_rn, multi_wb_mode, multi_wb_val);
                                        multi_do_wb <= 1'b0;
                                    end
                                    multi_cur_reg <= r;
                                    dbus_req      <= 1'b1; dbus_we <= 1'b0;
                                    dbus_paddr    <= {m_pa[31:2], 2'b00};
                                    state         <= ST_MULTI_WAIT;
                                end else begin
                                    logic [31:0] wd;
                                    wd = read_gpr_at(r, multi_user_bank ? MODE_USR : cpsr_mode, cpsr_t, exec_pc_Hold);
                                    dbus_req   <= 1'b1; dbus_we <= 1'b1; dbus_be <= 4'b1111;
                                    dbus_paddr <= {m_pa[31:2], 2'b00};
                                    dbus_wdata <= wd;
                                    if (dcache_valid[m_pa[DC_BITS+1:2]] && dcache_tag[m_pa[DC_BITS+1:2]] == m_pa[31:DC_BITS+2])
                                        dcache_data[m_pa[DC_BITS+1:2]] <= wd;
                                end
                            end
                        end
                    end

                    ST_MULTI_WAIT: begin
                        if (multi_kind == 2'b01) begin
                            // RFE
                            if (multi_cnt == 7'd0) begin
                                multi_w0  <= dbus_rdata_fwd;
                                multi_cnt <= 7'd1;
                                state     <= ST_MULTI_STEP;
                            end else begin
                                if (multi_do_wb) write_banked_gpr_mode(multi_rn, multi_wb_mode, multi_wb_val);
                                unpack_to_cpsr(dbus_rdata_fwd);
                                pc             <= dbus_rdata_fwd[5] ? {multi_w0[31:1], 1'b0} : {multi_w0[31:2], 2'b00};
                                dbg_retire_cnt <= 2'd1;
                                dbg_exec_pc0   <= exec_pc_Hold;
                                state          <= ST_RUN;
                            end
                        end else if (multi_kind == 2'b10) begin
                            vfp_s[multi_vreg] <= dbus_rdata_fwd;
                            multi_vreg        <= multi_vreg + 5'd1;
                            multi_cnt         <= multi_cnt - 7'd1;
                            state             <= ST_MULTI_STEP;
                        end else if (multi_cur_reg == 4'd15) begin
                            if (multi_do_wb) begin
                                write_banked_gpr_mode(multi_rn, multi_wb_mode, multi_wb_val);
                                multi_do_wb <= 1'b0;
                            end
                            if (multi_s_bit && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                logic [31:0] sp_v;
                                sp_v = read_spsr(cpsr_mode);
                                unpack_to_cpsr(sp_v);
                                pc <= sp_v[5] ? {dbus_rdata_fwd[31:1], 1'b0} : {dbus_rdata_fwd[31:2], 2'b00};
                            end else begin
                                cpsr_t  <= dbus_rdata_fwd[0];
                                pc      <= dbus_rdata_fwd[0] ? {dbus_rdata_fwd[31:1], 1'b0} : {dbus_rdata_fwd[31:2], 2'b00};
                                cpsr_it <= 8'h00;
                            end
                            dbg_retire_cnt <= 2'd1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else begin
                            write_banked_gpr_mode(multi_cur_reg, multi_user_bank ? MODE_USR : cpsr_mode, dbus_rdata_fwd);
                            state <= ST_MULTI_STEP;
                        end
                    end

                    // ---------------------------------------------------------
                    // LDRD / STRD 2-Word Sequencer
                    // ---------------------------------------------------------
                    ST_DUAL_STEP: begin
                        logic [31:0] cur_va, d_pa;
                        logic        d_hit, d_flt, d_cache;
                        logic [4:0]  d_fs;
                        logic [3:0]  d_dom;
                        cur_va = {dual_va[31:2], 2'b00} + (dual_step ? 32'd4 : 32'd0);
                        mmu_lookup(cur_va, ~dual_is_load, 1'b0, d_hit, d_flt, d_fs, d_dom, d_pa, d_cache);

                        if (!d_hit) begin
                            ptw_va        <= cur_va;
                            ptw_is_ifetch <= 1'b0;
                            ptw_is_write  <= ~dual_is_load;
                            ptw_ret_multi <= 1'b0; ptw_ret_dual <= 1'b1; ptw_ret_una <= 1'b0;
                            dbus_req      <= 1'b1; dbus_we <= 1'b0;
                            dbus_paddr    <= calc_l1_pte_pa(cur_va);
                            perf_tlb_walks<= perf_tlb_walks + 32'd1;
                            state         <= ST_PTW_L1;
                        end else if (d_flt) begin
                            perf_instret   <= perf_instret - 32'd1;
                            cp15_dfar      <= cur_va;
                            cp15_dfsr      <= {20'd0, ~dual_is_load, d_fs[4], 2'b00, d_dom, d_fs[3:0]};
                            spsr_abt       <= pack_cpsr();
                            abt_lr         <= exec_pc_Hold + 32'd8;
                            cpsr_mode      <= MODE_ABT;
                            cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            pc             <= exc_vec_base() + 32'h0000_0010;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else begin
                            dbus_req   <= 1'b1;
                            dbus_paddr <= {d_pa[31:2], 2'b00};
                            if (dual_is_load) begin
                                dbus_we <= 1'b0;
                                state   <= ST_DUAL_WAIT;
                            end else begin
                                logic [31:0] cur_wd;
                                cur_wd     = dual_step ? dual_wd1 : dual_wd0;
                                dbus_we    <= 1'b1;
                                dbus_be    <= 4'b1111;
                                dbus_wdata <= cur_wd;
                                if (dcache_valid[d_pa[DC_BITS+1:2]] && dcache_tag[d_pa[DC_BITS+1:2]] == d_pa[31:DC_BITS+2])
                                    dcache_data[d_pa[DC_BITS+1:2]] <= cur_wd;
                                dual_step <= 1'b1;
                                if (dual_step) begin
                                    dbg_retire_cnt <= 2'd1;
                                    dbg_exec_pc0   <= exec_pc_Hold;
                                    state          <= ST_RUN;
                                end
                            end
                        end
                    end

                    ST_DUAL_WAIT: begin
                        write_banked_gpr(dual_step ? dual_rt2 : dual_rt, dbus_rdata_fwd);
                        dual_step <= 1'b1;
                        if (dual_step) begin
                            dbg_retire_cnt <= 2'd1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else begin
                            state <= ST_DUAL_STEP;
                        end
                    end

                    // ---------------------------------------------------------
                    // TBB / TBH Table Branch Completion
                    // ---------------------------------------------------------
                    ST_TBB_WAIT: begin
                        logic [15:0] off_v;
                        if (tbb_is_half)
                            off_v = tbb_boff[1] ? dbus_rdata_fwd[31:16] : dbus_rdata_fwd[15:0];
                        else
                            off_v = {8'd0, (dbus_rdata_fwd >> (tbb_boff * 8)) & 8'hFF};
                        pc             <= (tbb_base_pc + {15'd0, off_v, 1'b0}) & 32'hFFFF_FFFE;
                        cpsr_it        <= 8'h00;
                        dbg_retire_cnt <= 2'd1;
                        dbg_exec_pc0   <= exec_pc_Hold;
                        state          <= ST_RUN;
                    end

                    // ---------------------------------------------------------
                    // Unaligned Cross-32-Bit-Word Load/Store Second Half
                    // ---------------------------------------------------------
                    ST_UNALIGN: begin
                        logic        u_hit, u_flt, u_cache;
                        logic [4:0]  u_fs;
                        logic [3:0]  u_dom;
                        logic [31:0] u_pa;
                        mmu_lookup(una_va1, ~una_is_load, 1'b0, u_hit, u_flt, u_fs, u_dom, u_pa, u_cache);

                        if (!u_hit) begin
                            ptw_va        <= una_va1;
                            ptw_is_ifetch <= 1'b0;
                            ptw_is_write  <= ~una_is_load;
                            ptw_ret_multi <= 1'b0; ptw_ret_dual <= 1'b0; ptw_ret_una <= 1'b1;
                            dbus_req      <= 1'b1; dbus_we <= 1'b0;
                            dbus_paddr    <= calc_l1_pte_pa(una_va1);
                            perf_tlb_walks<= perf_tlb_walks + 32'd1;
                            state         <= ST_PTW_L1;
                        end else if (u_flt) begin
                            perf_instret   <= perf_instret - 32'd1;
                            cp15_dfar      <= una_va1;
                            cp15_dfsr      <= {20'd0, ~una_is_load, u_fs[4], 2'b00, u_dom, u_fs[3:0]};
                            spsr_abt       <= pack_cpsr();
                            abt_lr         <= exec_pc_Hold + 32'd8;
                            cpsr_mode      <= MODE_ABT;
                            cpsr_a         <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                            pc             <= exc_vec_base() + 32'h0000_0010;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else if (!una_is_load) begin
                            logic [3:0]  be1;
                            logic [31:0] wd1;
                            if (una_size == 2'b01) begin
                                be1 = 4'b0001; wd1 = {24'd0, una_wdata[15:8]};
                            end else begin
                                case (una_boff)
                                    2'b01:   begin be1 = 4'b0001; wd1 = {24'd0, una_wdata[31:24]}; end
                                    2'b10:   begin be1 = 4'b0011; wd1 = {16'd0, una_wdata[31:16]}; end
                                    default: begin be1 = 4'b0111; wd1 = {8'd0,  una_wdata[31:8]};  end
                                endcase
                            end
                            dbus_req   <= 1'b1;
                            dbus_we    <= 1'b1;
                            dbus_be    <= be1;
                            dbus_paddr <= {u_pa[31:2], 2'b00};
                            dbus_wdata <= wd1;
                            if (dcache_valid[u_pa[DC_BITS+1:2]] && dcache_tag[u_pa[DC_BITS+1:2]] == u_pa[31:DC_BITS+2]) begin
                                for (int b = 0; b < 4; b++)
                                    if (be1[b]) dcache_data[u_pa[DC_BITS+1:2]][8*b +: 8] <= wd1[8*b +: 8];
                            end
                            dbg_retire_cnt <= 2'd1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end else if (!una_step) begin
                            dbus_req   <= 1'b1;
                            dbus_we    <= 1'b0;
                            dbus_paddr <= {u_pa[31:2], 2'b00};
                            una_step   <= 1'b1;
                        end else begin
                            logic [63:0] pair64;
                            logic [31:0] sh64, rval;
                            pair64 = {dbus_rdata_fwd, una_low_word};
                            sh64   = 32'(pair64 >> (una_boff * 8));
                            if (una_size == 2'b01)
                                rval = una_signed ? {{16{sh64[15]}}, sh64[15:0]} : {16'd0, sh64[15:0]};
                            else
                                rval = sh64;
                            if (una_rd == 4'd15) begin
                                cpsr_t  <= rval[0];
                                pc      <= rval[0] ? {rval[31:1], 1'b0} : {rval[31:2], 2'b00};
                                cpsr_it <= 8'h00;
                            end else begin
                                write_banked_gpr(una_rd, rval);
                            end
                            dbg_retire_cnt <= 2'd1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end
                    end

                    // ---------------------------------------------------------
                    // Hardware 2-Level VMSAv7 Page-Table Walker
                    // ---------------------------------------------------------
                    ST_PTW_L1: begin
                        if (dbus_rdata_fwd[1:0] == 2'b10) begin
                            // 1MB Section Descriptor!
                            tlb_valid[tlb_repl_ptr]  <= 1'b1;
                            tlb_is_sec[tlb_repl_ptr] <= 1'b1;
                            tlb_ng[tlb_repl_ptr]     <= dbus_rdata_fwd[17];
                            tlb_asid[tlb_repl_ptr]   <= cp15_contextidr[7:0];
                            tlb_vpn[tlb_repl_ptr]    <= {ptw_va[31:20], 8'd0};
                            tlb_ppn[tlb_repl_ptr]    <= {dbus_rdata_fwd[31:20], 8'd0};
                            tlb_domain[tlb_repl_ptr] <= dbus_rdata_fwd[8:5];
                            tlb_ap[tlb_repl_ptr]     <= {dbus_rdata_fwd[15], dbus_rdata_fwd[11:10]};
                            tlb_xn[tlb_repl_ptr]     <= dbus_rdata_fwd[4];
                            tlb_c_bit[tlb_repl_ptr]  <= dbus_rdata_fwd[3];
                            tlb_repl_ptr             <= tlb_repl_ptr + 1'b1;
                            state                    <= ptw_ret_multi ? ST_MULTI_STEP :
                                                        (ptw_ret_dual ? ST_DUAL_STEP :
                                                        (ptw_ret_una  ? ST_UNALIGN   : ST_RUN));
                        end else if (dbus_rdata_fwd[1:0] == 2'b01) begin
                            // L1 Coarse Page Table Pointer -> Walk L2 4KB Page Entry!
                            ptw_l1_domain <= dbus_rdata_fwd[8:5];
                            dbus_req      <= 1'b1;
                            dbus_we       <= 1'b0;
                            dbus_paddr    <= {dbus_rdata_fwd[31:10], ptw_va[19:12], 2'b00};
                            state         <= ST_PTW_L2;
                        end else begin
                            // L1 Section Translation Fault (FS = 0x05)
                            if (ptw_ret_multi || ptw_ret_dual || ptw_ret_una)
                                perf_instret <= perf_instret - 32'd1;
                            if (ptw_is_ifetch) begin
                                cp15_ifar <= ptw_va;
                                cp15_ifsr <= 32'h0000_0005;
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= exec_pc_Hold + 32'd4;
                                cpsr_mode <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                pc        <= exc_vec_base() + 32'h0000_000C;
                            end else begin
                                cp15_dfar <= ptw_va;
                                cp15_dfsr <= {20'd0, ptw_is_write, 7'd0, 4'h5};
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= exec_pc_Hold + 32'd8;
                                cpsr_mode <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                pc        <= exc_vec_base() + 32'h0000_0010;
                            end
                            excl_armed     <= 1'b0;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end
                    end

                    ST_PTW_L2: begin
                        if (dbus_rdata_fwd[1:0] != 2'b00) begin
                            // L2 4KB Small Page (bit[1]=1) or 64KB Large Page (bit[1:0]=01) Descriptor!
                            tlb_valid[tlb_repl_ptr]  <= 1'b1;
                            tlb_is_sec[tlb_repl_ptr] <= 1'b0;
                            tlb_ng[tlb_repl_ptr]     <= dbus_rdata_fwd[11];
                            tlb_asid[tlb_repl_ptr]   <= cp15_contextidr[7:0];
                            tlb_vpn[tlb_repl_ptr]    <= ptw_va[31:12];
                            tlb_ppn[tlb_repl_ptr]    <= dbus_rdata_fwd[1] ? dbus_rdata_fwd[31:12]
                                                                          : {dbus_rdata_fwd[31:16], ptw_va[15:12]};
                            tlb_domain[tlb_repl_ptr] <= ptw_l1_domain;
                            tlb_ap[tlb_repl_ptr]     <= {dbus_rdata_fwd[9], dbus_rdata_fwd[5:4]};
                            tlb_xn[tlb_repl_ptr]     <= dbus_rdata_fwd[1] ? dbus_rdata_fwd[0] : dbus_rdata_fwd[15];
                            tlb_c_bit[tlb_repl_ptr]  <= dbus_rdata_fwd[3];
                            tlb_repl_ptr             <= tlb_repl_ptr + 1'b1;
                            state                    <= ptw_ret_multi ? ST_MULTI_STEP :
                                                        (ptw_ret_dual ? ST_DUAL_STEP :
                                                        (ptw_ret_una  ? ST_UNALIGN   : ST_RUN));
                        end else begin
                            // L2 Page Translation Fault (FS = 0x07, preserves L1 domain!)
                            if (ptw_ret_multi || ptw_ret_dual || ptw_ret_una)
                                perf_instret <= perf_instret - 32'd1;
                            if (ptw_is_ifetch) begin
                                cp15_ifar <= ptw_va;
                                cp15_ifsr <= 32'h0000_0007;
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= exec_pc_Hold + 32'd4;
                                cpsr_mode <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                pc        <= exc_vec_base() + 32'h0000_000C;
                            end else begin
                                cp15_dfar <= ptw_va;
                                cp15_dfsr <= {20'd0, ptw_is_write, 3'b000, ptw_l1_domain, 4'h7};
                                spsr_abt  <= pack_cpsr();
                                abt_lr    <= exec_pc_Hold + 32'd8;
                                cpsr_mode <= MODE_ABT; cpsr_a <= 1'b1; cpsr_i <= 1'b1; cpsr_t <= cp15_sctlr[30]; cpsr_it <= 8'h00;
                                pc        <= exc_vec_base() + 32'h0000_0010;
                            end
                            excl_armed     <= 1'b0;
                            dbg_trap_event <= 1'b1;
                            dbg_exec_pc0   <= exec_pc_Hold;
                            state          <= ST_RUN;
                        end
                    end

                    default: state <= ST_RUN;
                endcase
            end
        end
    end

endmodule
