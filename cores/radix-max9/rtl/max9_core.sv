`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// max9_core.sv
// Legv7Max out-of-order family. Max9 and Performance decode/retire two,
// Ultra up to four A32 instructions. ROB depth is 16 / 32 / 64.
// Ultra adds two narrow integer lanes to the shared execution backend.
////////////////////////////////////////////////////////////////////////////////

module max9_core
    import legv7_pkg::*;
    import leg_bp_pkg::*;
    import leg_tlb_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC = 32'h0000_0000,
    parameter int CORE_ID = 0,
    parameter bit SMP = 0,
    parameter bit PERFORMANCE = 0,
    parameter bit ULTRA = 0,
    parameter int ROB_ENTRIES = ULTRA ? 64 : (PERFORMANCE ? 32 : 16),
    parameter bit SYNC_DMEM = 0,
    parameter bit OOO_RAM = 0,
    parameter logic [31:0] RAM_BASE = 32'h40000000,
    parameter int L1I_KB = ULTRA ? 32 : (PERFORMANCE ? 16 : 1),
    parameter int L1D_KB = ULTRA ? 32 : (PERFORMANCE ? 16 : 1),
    parameter int L2_KB = ULTRA ? 256 : (PERFORMANCE ? 128 : 0),
    parameter int L3_KB = ULTRA ? 1024 : (PERFORMANCE ? 256 : 0),
    parameter int ITLB_ENTRIES = ULTRA ? 32 : (PERFORMANCE ? 16 : 8),
    parameter int DTLB_ENTRIES = ULTRA ? 32 : (PERFORMANCE ? 16 : 8),
    parameter int STLB_SETS = ULTRA ? 64 : (PERFORMANCE ? 32 : 0),
    parameter int DSB_SETS = ULTRA ? 32 : 16,
    parameter int RAS_DEPTH = ULTRA ? 16 : 8,
    parameter int SB_ENTRIES = ULTRA ? 16 : (PERFORMANCE ? 8 : 4)
)(
    input  logic        clk,
    input  logic        rst_n,

    // 64-bit Dual-Instruction Physical Fetch Bus
    output logic [31:0] ibus_paddr,
    input  logic [31:0] ibus_rdata0,
    input  logic [31:0] ibus_rdata1,

    // Physical Data & Hardware Page-Table Walker Bus (Combinational rpaddr for 0-wait Load!)
    output logic [31:0] dbus_rpaddr,
    output logic        dbus_req,
    output logic        dbus_we,
    output logic [3:0]  dbus_be,
    output logic [31:0] dbus_paddr,
    output logic [31:0] dbus_wdata,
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
    output logic [31:0] perf_tlb_walks,
    input logic dbus_ready = 1'b1,
    input logic snoop_valid = 1'b0,
    input logic [31:2] snoop_paddr = '0,
    input logic scu_inv_all = 1'b0,
    input logic strex_ok = 1'b1,
    output logic [1:0] excl_op,
    output logic [31:2] excl_word,
    output logic pf_req,
    output logic [31:0] pf_addr,
    input logic pf_ready = 0,
    input logic [127:0] pf_data = 0,
    output logic [31:0] pf_fills, pf_uses,
    output logic coherent_en,
    input logic [31:0] ibus_rdata2 = 0,
    input logic [31:0] ibus_rdata3 = 0,
    // Optional non-faulting 256 KiB RAM read port. Return each ID once.
    output logic rd_valid,
    output logic [(ULTRA ? 2 : 1):0] rd_id,
    output logic [31:0] rd_addr,
    input logic rd_ready = 0,
    input logic rd_rsp_valid = 0,
    input logic [(ULTRA ? 2 : 1):0] rd_rsp_id = 0,
    input logic [31:0] rd_rsp_data = 0,
    output logic rd_rsp_ready,
    output logic dbus_ren
);

    // =========================================================================
    // Max9Performance uses a wider rename namespace across all ROB consumers.
    localparam int RW = $clog2(ROB_ENTRIES);
    if (ROB_ENTRIES < 8 || ROB_ENTRIES > 64 || (1 << RW) != ROB_ENTRIES) begin : invalid_depth
        initial $fatal(1, "ROB_ENTRIES must be a power of two from 8 to 64");
    end
    localparam int DEPTH = 1 << RW;
    localparam int BW = PERFORMANCE ? 8 : 3;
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

    // Full 32-Register VFPv3-D16 Single-Precision Bank (S0..S31 = D0..D15)
    logic [63:0] vfp_d [0:15];
    wire [31:0] vfp_s [0:31];
    for (genvar i=0;i<32;i++)
        assign vfp_s[i]=vfp_d[i/2][32*(i%2)+:32];
    logic [3:0]  fpscr_nzcv;
    logic [27:0] fpscr_low;
    logic [31:0] fpexc;
    logic [1:0] excl_offset, excl_size;
    logic [5:0] multi_fp_left;
    logic [4:0] multi_fp_reg;
    logic multi_fp, multi_pair;

    logic        excl_armed;
    logic [31:2] excl_paddr;

    // CP15 System Control & VMSAv7 MMU
    logic [31:0] cp15_sctlr;
    logic [31:0] cp15_scr;
    logic [31:0] cp15_ttbr0;
    logic [31:0] cp15_dacr;
    logic [31:0] cp15_dfsr, cp15_ifsr;
    logic [31:0] cp15_dfar, cp15_ifar;
    logic [31:0] cp15_contextidr;

    function automatic logic [31:0] pack_cpsr();
        return {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 1'b0, cpsr_a, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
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

    function automatic logic [31:0] read_arch_gpr(input logic [3:0] idx, input arm_mode_e m, input logic t_bit, input logic [31:0] cur_pc);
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
                MODE_SVC: return svc_sp; // wait: svc_lr! fixed right below
                default:  return usr_r[14];
            endcase
        end
        return usr_r[idx];
    endfunction

    // Clean GPR reader including all banked LR registers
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

    // =========================================================================
    // 2. Dual-Slot 1993 McFarling gshare Branch Predictor (32-Entry PHT + 8-Entry Direct-Mapped BTB)
    // =========================================================================
    logic [4:0]  bp_ghr;
    logic [1:0]  bp_pht [0:31];
    logic        bp_btb_valid  [0:(1<<BW)-1];
    logic [29-BW:0] bp_btb_tag    [0:(1<<BW)-1];
    logic [31:0] bp_btb_target [0:(1<<BW)-1];

    // =========================================================================
    // 3. Modular Multi-Level TLB (L1 ITLB/DTLB + 4-Way L2 STLB) &
    //    Parameterizable L1I / L1D / L2 / L3 Cache Hierarchy
    // =========================================================================
    logic        if_tlb_hit, if_tlb_fault;
    logic [4:0]  if_fs;
    logic [3:0]  if_dom;
    logic [31:0] if_paddr;

    logic        d_tlb_hit, d_tlb_fault;
    logic [4:0]  d_tlb_fs;
    logic [3:0]  d_tlb_dom;
    logic [31:0] d_tlb_pa;
    logic [31:0] tlb_d_va;
    logic        tlb_d_is_store;
    logic        tlb_refill_valid;
    logic        ptw_for_ifetch;
    leg_tlb_entry_t tlb_refill_entry;
    logic        cp15_tlb_inv_all, cp15_tlb_inv_mva, cp15_tlb_inv_asid;
    logic [31:0] cp15_tlb_inv_va;
    logic [7:0]  cp15_tlb_inv_asid_val;
    logic [31:0] perf_itlb_hits, perf_dtlb_hits, perf_stlb_hits;

    leg_mmu_tlb #(
        .ITLB_ENTRIES (ITLB_ENTRIES),
        .DTLB_ENTRIES (DTLB_ENTRIES),
        .STLB_SETS    (STLB_SETS)
    ) u_tlb (
        .clk               (clk),
        .rst_n             (rst_n),
        .mmu_en            (cp15_sctlr[0]),
        .dacr              (cp15_dacr),
        .cur_asid          (cp15_contextidr[7:0]),
        .is_priv           (cpsr_mode != MODE_USR),
        .if_va             (fetch_pc),
        .if_hit            (if_tlb_hit),
        .if_fault          (if_tlb_fault),
        .if_fs             (if_fs),
        .if_dom            (if_dom),
        .if_pa             (if_paddr),
        .d_va              (tlb_d_va),
        .d_is_store        (tlb_d_is_store),
        .d_hit             (d_tlb_hit),
        .d_fault           (d_tlb_fault),
        .d_fs              (d_tlb_fs),
        .d_dom             (d_tlb_dom),
        .d_pa              (d_tlb_pa),
        .refill_valid      (tlb_refill_valid),
        .refill_for_ifetch (ptw_for_ifetch),
        .refill_entry      (tlb_refill_entry),
        .inv_all           (cp15_tlb_inv_all),
        .inv_mva           (cp15_tlb_inv_mva),
        .inv_va            (cp15_tlb_inv_va),
        .inv_asid          (cp15_tlb_inv_asid),
        .inv_asid_val      (cp15_tlb_inv_asid_val),
        .perf_itlb_hits    (perf_itlb_hits),
        .perf_dtlb_hits    (perf_dtlb_hits),
        .perf_stlb_hits    (perf_stlb_hits)
    );

    assign ibus_paddr = {if_paddr[31:2], 2'b00};

    logic        ic_hit, dc_hit;
    logic [31:0] ic_rdata0, ic_rdata1, dc_rdata;
    logic        ic_fill_en, cp15_ic_inv_all;
    logic        dc_fill_en_r;
    logic [31:0] dc_fill_pa_r, dc_fill_data_r;
    logic        cp15_dc_inv_all, cp15_dc_inv_line;
    logic [31:2] cp15_dc_inv_word;
    logic [31:0] perf_l1i_hits, perf_l1d_hits, perf_l2_hits, perf_l3_hits;

    wire dc_cache_wr_en = dbus_req && dbus_we && (!SMP || (dbus_ready && dbus_paddr[31:28] == 4'h2));
    wire dc_cache_inv_all  = (SMP && scu_inv_all) || cp15_dc_inv_all;
    wire dc_cache_inv_line = (SMP && snoop_valid) || cp15_dc_inv_line;
    wire [31:2] dc_cache_inv_word = (SMP && snoop_valid) ? snoop_paddr : cp15_dc_inv_word;

    leg_cache_hier #(
        .L1I_KB (L1I_KB),
        .L1D_KB (L1D_KB),
        .L2_KB  (L2_KB),
        .L3_KB  (L3_KB)
    ) u_cache (
        .clk           (clk),
        .rst_n         (rst_n),
        .ic_en         (cp15_sctlr[12]),
        .dc_en         (cp15_sctlr[2]),
        .ic_paddr      (ibus_paddr),
        .ic_hit        (ic_hit),
        .ic_rdata0     (ic_rdata0),
        .ic_rdata1     (ic_rdata1),
        .ic_fill_en    (ic_fill_en),
        .ic_fill_w0    (ibus_rdata0),
        .ic_fill_w1    (ibus_rdata1),
        .ic_inv_all    (cp15_ic_inv_all),
        .dc_paddr      ({d_tlb_pa[31:2], 2'b00}),
        .dc_hit        (dc_hit),
        .dc_rdata      (dc_rdata),
        .dc_fill_en    (dc_fill_en_r),
        .dc_fill_paddr (dc_fill_pa_r),
        .dc_fill_data  (dc_fill_data_r),
        .dc_wr_en      (dc_cache_wr_en),
        .dc_wr_be      (dbus_be),
        .dc_wr_paddr   (dbus_paddr),
        .dc_wr_data    (dbus_wdata),
        .dc_inv_all    (dc_cache_inv_all),
        .dc_inv_line   (dc_cache_inv_line),
        .dc_inv_word   (dc_cache_inv_word),
        .perf_l1i_hits (perf_l1i_hits),
        .perf_l1d_hits (perf_l1d_hits),
        .perf_l2_hits  (perf_l2_hits),
        .perf_l3_hits  (perf_l3_hits)
    );

    logic [31:0] if_word0, if_word1;
    // Opt-in 16-byte prefetch read port for side-effect-free code memory.
    // Only use flat physical addresses. Demand reads always have priority.
    logic [7:0] pf_valid;
    logic [24:0] pf_tag [0:7];
    logic [127:0] pf_line [0:7];
    logic [31:0] stream_target;
    logic target_valid;
    logic [31:0] if_word2,if_word3;
    wire pf_enable=PERFORMANCE && !cp15_sctlr[0] && !cp15_sctlr[12] && !SMP;
    function automatic logic buffered(input logic [31:0] pa);
        return pf_enable && pf_valid[pa[6:4]] && pf_tag[pa[6:4]]==pa[31:7];
    endfunction
    function automatic logic [31:0] read_code(input logic [31:0] pa,input logic [31:0] fallback);
        return buffered(pa) ? pf_line[pa[6:4]][32*pa[3:2]+:32] : fallback;
    endfunction
    assign if_word0 = ic_hit ? ic_rdata0 : read_code(ibus_paddr,ibus_rdata0);
    assign if_word1 = ic_hit ? ic_rdata1 : read_code(ibus_paddr+4,ibus_rdata1);
    assign if_word2 = read_code(ibus_paddr+8,ibus_rdata2);
    assign if_word3 = read_code(ibus_paddr+12,ibus_rdata3);
    always_comb begin
        pf_addr=0; pf_req=0;
        for(int distance=0;distance<=4;distance++) begin
            logic [31:0] candidate;
            candidate=distance==0 ? {stream_target[31:4],4'b0} :
                {ibus_paddr[31:4],4'b0}+distance*16;
            if(pf_enable && rst_n && !pf_req && (distance!=0 || target_valid) &&
               candidate[31:12]==ibus_paddr[31:12] && !buffered(candidate)) begin
                pf_addr=candidate;
                pf_req=1;
            end
        end
    end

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
    leg_uop_t live_uop0, live_uop1, live_extra0, live_extra1;
    leg_uop_t fe_uop0, fe_uop1;
    logic [31:0] live_pc_slot1, live_pc_after_s1;
    logic        live_slot1_valid;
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

    // D16 pairs and scalar operations outside the pipelined FP32 subset,
    // plus unconditional VLDR.64/VSTR.64 promoted to non-serializing UOP_VFP.
    function automatic leg_uop_t extend_fp(input leg_uop_t original,input logic [31:0] ins);
        leg_uop_t u;
        logic dp, special, unary, pair, imm, valid, src_d, dest_d;
        leg_fp::op_t fn;
        logic [3:0] opc;
        if (!original.illegal && !original.quarantined && original.cond == 4'he &&
            original.uclass == UOP_MULTI_MEM && original.sub_op[3:2] == 2'b11) begin
            u           = original;
            u.uclass    = UOP_VFP;
            u.vfp_op    = original.sub_op[0] ? VFP_LDR_32 : VFP_STR_32;
            u.sub_op    = 4'b1000; // sub_op[3]=1 marks 64-bit VLDR.64 / VSTR.64
            u.use_imm   = 1'b1;
            u.mem_pre   = 1'b1;
            u.mem_wb    = 1'b0;
            u.mem_size  = 2'b10;
            u.mem_excl  = 1'b0;
            u.sh_by_reg = 1'b0;
            u.rd_write  = 1'b0;
            u.rd        = 4'd0;
            return u;
        end
        if (ins[31:28]==15 || original.quarantined || !original.is_32bit) return original;
        pair=(ins[27:21]==7'b1100010 && ins[11:4]==8'hb1);
        if (!pair && !(ins[27:24]==14 && ins[11:9]==5 && !ins[4])) return original;
        dp=ins[8];
        opc={ins[23],ins[21:20],ins[6]};
        unary=opc==4'hf;
        imm=opc==4'he && !ins[7] && !ins[5];
        valid=1;
        fn=leg_fp::MOV;
        if (!pair && !imm) begin
            case(opc)
                0: fn=leg_fp::MLA;
                1: fn=leg_fp::MLS;
                2: fn=leg_fp::NMLS;
                3: fn=leg_fp::NMLA;
                4: fn=leg_fp::MUL;
                5: fn=leg_fp::NMUL;
                6: fn=leg_fp::ADD;
                7: fn=leg_fp::SUB;
                8: fn=leg_fp::DIV;
                15: case(ins[19:16])
                    0: fn=ins[7] ? leg_fp::ABS : leg_fp::MOV;
                    1: fn=ins[7] ? leg_fp::SQRT : leg_fp::NEG;
                    4,5: begin
                        fn=ins[7] ? leg_fp::CMPE : leg_fp::CMP;
                        if (ins[16] && (ins[5] || ins[3:0]!=0)) valid=0;
                    end
                    7: begin fn=leg_fp::CVT; valid=ins[7]; end
                    8: fn=ins[7] ? leg_fp::FROM_S : leg_fp::FROM_U;
                    12: fn=ins[7] ? leg_fp::TRUNC_U : leg_fp::TO_U;
                    13: fn=ins[7] ? leg_fp::TRUNC_S : leg_fp::TO_S;
                    default: valid=0;
                endcase
                default: valid=0;
            endcase
        end
        special=dp || imm || fn inside {leg_fp::DIV,leg_fp::SQRT,leg_fp::NMUL,
            leg_fp::NMLA,leg_fp::NMLS,leg_fp::NEG,leg_fp::CMP,leg_fp::CMPE,
            leg_fp::CVT,leg_fp::FROM_S,leg_fp::FROM_U,leg_fp::TO_U,leg_fp::TO_S,
            leg_fp::TRUNC_S,leg_fp::TRUNC_U};
        if (!valid || !special) return original;
        src_d=dp && !(fn inside {leg_fp::FROM_S,leg_fp::FROM_U});
        dest_d=fn==leg_fp::CVT ? !dp :
            dp && !(fn inside {leg_fp::TO_U,leg_fp::TO_S,leg_fp::TRUNC_S,leg_fp::TRUNC_U});
        u='0;
        u.pc=original.pc; u.cond=original.cond; u.valid=original.valid; u.is_32bit=1;
        u.uclass=FP_EXT;
        u.sysm={imm,pair,dp,fn};
        u.sub_op={unary,dest_d,src_d,ins[20]};
        u.imm32=ins;
        u.vfp_vn={ins[19:16],ins[7]};
        u.vfp_vm={ins[3:0],ins[5]};
        u.vfp_vd={ins[15:12],ins[22]};
        if (pair) begin
            u.rn=ins[15:12]; u.rm=ins[19:16]; u.vfp_vd={ins[3:0],1'b0};
            u.illegal=u.rn==15 || u.rm==15 || (ins[20] && u.rn==u.rm);
        end else u.illegal=(dest_d && ins[22]) || (!imm && src_d && ins[5]) ||
            (!unary && !imm && dp && ins[7]);
        return u;
    endfunction

    // Out-of-order FP32 / FP64 classification helpers
    function automatic logic vfp_is_ldr64(input leg_uop_t u);
        return (u.uclass == UOP_VFP) && (u.vfp_op == VFP_LDR_32) && u.sub_op[3];
    endfunction
    function automatic logic vfp_is_str64(input leg_uop_t u);
        return (u.uclass == UOP_VFP) && (u.vfp_op == VFP_STR_32) && u.sub_op[3];
    endfunction
    function automatic logic vfp_is_ls64(input leg_uop_t u);
        return (u.uclass == UOP_VFP) && (u.vfp_op inside {VFP_LDR_32, VFP_STR_32}) && u.sub_op[3];
    endfunction
    function automatic logic vfp_is_ls(input leg_uop_t u);
        return (u.uclass == UOP_VFP) && (u.vfp_op inside {VFP_LDR_32, VFP_STR_32});
    endfunction
    function automatic logic fp_ext_pipelined(input leg_uop_t u);
        return (u.uclass == FP_EXT) && !u.illegal && !u.quarantined && (u.cond == 4'he) &&
               !u.sysm[6] && (u.sysm[7] || (leg_fp::op_t'(u.sysm[4:0]) inside {
                   leg_fp::ADD, leg_fp::SUB, leg_fp::MUL, leg_fp::NMUL,
                   leg_fp::MLA, leg_fp::MLS, leg_fp::NMLA, leg_fp::NMLS,
                   leg_fp::ABS, leg_fp::NEG, leg_fp::MOV
               }));
    endfunction
    function automatic logic fp_ext_divsqrt(input leg_uop_t u);
        return (u.uclass == FP_EXT) && !u.illegal && !u.quarantined && (u.cond == 4'he) &&
               !u.sysm[6] && !u.sysm[7] && (leg_fp::op_t'(u.sysm[4:0]) inside {leg_fp::DIV, leg_fp::SQRT});
    endfunction
    function automatic logic fp_ext_serial(input leg_uop_t u);
        return (u.uclass == FP_EXT) && !fp_ext_pipelined(u) && !fp_ext_divsqrt(u);
    endfunction
    function automatic logic u_uses_vfp(input leg_uop_t u);
        return (u.uclass == UOP_VFP) || fp_ext_pipelined(u) || fp_ext_divsqrt(u);
    endfunction
    function automatic logic fp_reads_vn(input leg_uop_t u);
        return ((u.uclass == UOP_VFP) && (u.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2G})) ||
               ((fp_ext_pipelined(u) || fp_ext_divsqrt(u)) && !u.sysm[7] && !u.sub_op[3]);
    endfunction
    function automatic logic fp_reads_vm(input leg_uop_t u);
        return ((u.uclass == UOP_VFP) && (u.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S, VFP_ABS})) ||
               ((fp_ext_pipelined(u) || fp_ext_divsqrt(u)) && !u.sysm[7]);
    endfunction
    function automatic logic fp_reads_vd(input leg_uop_t u);
        return ((u.uclass == UOP_VFP) && (u.vfp_op inside {VFP_MLA_F32, VFP_MLS_F32, VFP_STR_32, VFP_CMP_F32, VFP_CMPZ_F32})) ||
               (fp_ext_pipelined(u) && !u.sysm[7] && (leg_fp::op_t'(u.sysm[4:0]) inside {leg_fp::MLA, leg_fp::MLS, leg_fp::NMLA, leg_fp::NMLS}));
    endfunction
    function automatic logic u_writes_vfp32(input leg_uop_t u);
        return ((u.uclass == UOP_VFP) && !u.sub_op[3] &&
                (u.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32, VFP_MLS_F32, VFP_MOV_S2S, VFP_ABS, VFP_MOV_G2S, VFP_LDR_32})) ||
               ((fp_ext_pipelined(u) || fp_ext_divsqrt(u)) && !u.sub_op[2]);
    endfunction
    function automatic logic u_writes_vfp64(input leg_uop_t u);
        return vfp_is_ldr64(u) || ((fp_ext_pipelined(u) || fp_ext_divsqrt(u)) && u.sub_op[2]);
    endfunction
    function automatic logic u_writes_vfp(input leg_uop_t u, input logic [4:0] vr);
        return (u_writes_vfp32(u) && (u.vfp_vd == vr)) ||
               (u_writes_vfp64(u) && (vr[4:1] == u.vfp_vd[4:1]));
    endfunction
    function automatic logic u_writes_vfp_hi(input leg_uop_t u, input logic [4:0] vr);
        return u_writes_vfp64(u) && (vr == {u.vfp_vd[4:1], 1'b1});
    endfunction

    // Pair transfers write both destinations in MEM_MULTI_W, never via CDB.
    always_comb begin
        live_uop0 = extend_fp(cpsr_t ? dec_t32_0 : dec_a32_0,
            cpsr_t ? {t_hw0_s0,t_hw1_s0} : if_word0);
        if (live_uop0.uclass==UOP_DUAL_MEM) live_uop0.rd_write = 0;
    end
    assign live_pc_slot1 = fetch_pc + (cpsr_t ? (live_uop0.is_32bit ? 32'd4 : 32'd2) : 32'd4);

    legv7_t32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) u_t32_1 (
        .hw0(t_hw0_s1), .hw1(t_hw1_s1), .pc(live_pc_slot1), .it_state(8'h00), .cin(cpsr_nzcv[1]), .uop(dec_t32_1)
    );

    assign live_uop1 = extend_fp(cpsr_t ? dec_t32_1 : dec_a32_1,
        cpsr_t ? {t_hw0_s1,t_hw1_s1} : if_word1);
    assign live_pc_after_s1 = live_pc_slot1 + (cpsr_t ? (live_uop1.is_32bit ? 32'd4 : 32'd2) : 32'd4);
    assign live_slot1_valid = (live_pc_slot1[31:12] == fetch_pc[31:12]) &&
                              ((!cpsr_t) || (!fetch_pc[1]) || (!dec_t32_0.is_32bit && !dec_t32_1.is_32bit));

    // Ultra adds two A32 lanes for 4-wide dispatch/DSB caching (including FP64).
    if (ULTRA) begin : wide_decode
        leg_uop_t raw_extra0, raw_extra1;
        legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) d2 (
            .instr(if_word2), .pc(fetch_pc+8), .cin(cpsr_nzcv[1]), .uop(raw_extra0));
        legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b1)) d3 (
            .instr(if_word3), .pc(fetch_pc+12), .cin(cpsr_nzcv[1]), .uop(raw_extra1));
        assign live_extra0 = extend_fp(raw_extra0, if_word2);
        assign live_extra1 = extend_fp(raw_extra1, if_word3);
    end else begin : narrow_decode
        assign live_extra0 = '0;
        assign live_extra1 = '0;
    end

    // Decoded Stream Buffer (DSB / uop Cache) for Max9Performance & Max9Ultra
    logic        dsb_hit, dsb_inv_all, dsb_fill_en, dsb_slot1_valid;
    leg_uop_t    dsb_uop0, dsb_uop1, dsb_extra0, dsb_extra1;
    logic [31:0] dsb_pc_slot1, dsb_pc_after_s1;
    logic [31:0] perf_dsb_hits, perf_dsb_misses;
    leg_uop_t    extra_uop [0:1];

    if (PERFORMANCE) begin : gen_dsb
        leg_dsb_cache #(.SETS(DSB_SETS), .WIDE(ULTRA)) u_dsb (
            .clk             (clk),
            .rst_n           (rst_n),
            .en              (if_tlb_hit && !if_tlb_fault),
            .inv_all         (dsb_inv_all),
            .lookup_pc       (fetch_pc),
            .cpsr_t          (cpsr_t),
            .cpsr_it         (cpsr_it),
            .hit             (dsb_hit),
            .out_uop0        (dsb_uop0),
            .out_uop1        (dsb_uop1),
            .out_extra0      (dsb_extra0),
            .out_extra1      (dsb_extra1),
            .out_pc_slot1    (dsb_pc_slot1),
            .out_pc_after_s1 (dsb_pc_after_s1),
            .out_slot1_valid (dsb_slot1_valid),
            .fill_en         (dsb_fill_en),
            .in_uop0         (live_uop0),
            .in_uop1         (live_uop1),
            .in_extra0       (live_extra0),
            .in_extra1       (live_extra1),
            .in_pc_slot1     (live_pc_slot1),
            .in_pc_after_s1  (live_pc_after_s1),
            .in_slot1_valid  (live_slot1_valid),
            .perf_dsb_hits   (perf_dsb_hits),
            .perf_dsb_misses (perf_dsb_misses)
        );
    end else begin : gen_no_dsb
        assign dsb_hit         = 1'b0;
        assign dsb_uop0        = '0;
        assign dsb_uop1        = '0;
        assign dsb_extra0      = '0;
        assign dsb_extra1      = '0;
        assign dsb_pc_slot1    = 32'd0;
        assign dsb_pc_after_s1 = 32'd0;
        assign dsb_slot1_valid = 1'b0;
        assign perf_dsb_hits   = 32'd0;
        assign perf_dsb_misses = 32'd0;
    end

    assign fe_uop0           = dsb_hit ? dsb_uop0        : live_uop0;
    assign fe_uop1           = dsb_hit ? dsb_uop1        : live_uop1;
    assign extra_uop[0]      = dsb_hit ? dsb_extra0      : live_extra0;
    assign extra_uop[1]      = dsb_hit ? dsb_extra1      : live_extra1;
    assign pc_slot1          = dsb_hit ? dsb_pc_slot1    : live_pc_slot1;
    assign pc_after_s1       = dsb_hit ? dsb_pc_after_s1 : live_pc_after_s1;
    assign slot1_fetch_valid = dsb_hit ? dsb_slot1_valid : live_slot1_valid;

    function automatic logic simple_int(input leg_uop_t u);
        return u.valid && !u.illegal && !u.quarantined && u.uclass==UOP_ALU &&
            u.cond==4'he && !u.set_flags && u.rd_write && u.rd<15 && u.rn<15 &&
            (u.use_imm || (u.rm<15 && !u.sh_by_reg && u.sh_type==0)) &&
            u.alu_op inside {ALU_ADD,ALU_SUB,ALU_AND,ALU_EOR,ALU_ORR,ALU_MOV,ALU_BIC,ALU_MVN};
    endfunction

    // General Ultra 3rd/4th lane eligibility (excludes branches/serializing/cond!=AL)
    function automatic logic wide_slot_ok(input leg_uop_t u);
        return u.valid && !u.illegal && !u.quarantined && !is_serializing(u) && !blocks_rename(u) &&
               ((u.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_NOP, UOP_MUL, UOP_LOAD, UOP_STORE}) ||
                (u.uclass == UOP_VFP && !(u.vfp_op inside {VFP_MRS, VFP_MSR})) ||
                fp_ext_pipelined(u) || fp_ext_divsqrt(u)) &&
               (u.cond == 4'he) && !u.mem_excl && !(u.rd_write && u.rd == 4'd15) && !(u.mem_wb && u.rn == 4'd15);
    endfunction

    // Modular 192-bit TAGE-SC-L + Loop Predictor + Statistical Corrector + RAS
    bp_lookup_t  pred0, pred1;
    logic        bp_upd0_valid, bp_upd1_valid;
    bp_lookup_t  bp_upd0_key, bp_upd1_key;
    logic [31:0] bp_upd0_pc, bp_upd1_pc;
    logic        bp_upd0_taken, bp_upd1_taken;
    logic        ras_push0, ras_push0_t, ras_push1, ras_push1_t, ras_pop0, ras_pop1;
    logic [31:0] ras_push0_pc, ras_push1_pc;
    logic        arch_ras_push0, arch_ras_push0_t, arch_ras_pop0, arch_ras_push1, arch_ras_push1_t;
    logic [31:0] arch_ras_push0_pc, arch_ras_push1_pc;
    logic        ras_flush_r;
    logic        ras_valid, ras_top_t;
    logic [31:0] ras_top_pc;
    logic [31:0] perf_loop_overrides, perf_sc_overrides, perf_ras_pushes, perf_ras_pops;
    logic [31:0] branches, redirects, tagged_hits;
    logic [31:0] bank_hits [1:BP_BANKS];

    if (PERFORMANCE) begin : gen_bp
        leg_bp_tagescl #(
            .ULTRA     (ULTRA),
            .RAS_DEPTH (RAS_DEPTH)
        ) u_bp (
            .clk                 (clk),
            .rst_n               (rst_n),
            .pc0                 (fetch_pc),
            .pc1                 (pc_slot1),
            .pred0               (pred0),
            .pred1               (pred1),
            .upd0_valid          (bp_upd0_valid),
            .upd0_key            (bp_upd0_key),
            .upd0_pc             (bp_upd0_pc),
            .upd0_taken          (bp_upd0_taken),
            .upd1_valid          (bp_upd1_valid),
            .upd1_key            (bp_upd1_key),
            .upd1_pc             (bp_upd1_pc),
            .upd1_taken          (bp_upd1_taken),
            .ras_push0           (ras_push0),
            .ras_push0_pc        (ras_push0_pc),
            .ras_push0_t         (ras_push0_t),
            .ras_push1           (ras_push1),
            .ras_push1_pc        (ras_push1_pc),
            .ras_push1_t         (ras_push1_t),
            .ras_pop0            (ras_pop0),
            .ras_pop1            (ras_pop1),
            .ras_flush           (ras_flush_r),
            .arch_ras_push0      (arch_ras_push0),
            .arch_ras_push0_pc   (arch_ras_push0_pc),
            .arch_ras_push0_t    (arch_ras_push0_t),
            .arch_ras_pop0       (arch_ras_pop0),
            .arch_ras_push1      (arch_ras_push1),
            .arch_ras_push1_pc   (arch_ras_push1_pc),
            .arch_ras_push1_t    (arch_ras_push1_t),
            .ras_valid           (ras_valid),
            .ras_top_pc          (ras_top_pc),
            .ras_top_t           (ras_top_t),
            .perf_loop_overrides (perf_loop_overrides),
            .perf_sc_overrides   (perf_sc_overrides),
            .perf_ras_pushes     (perf_ras_pushes),
            .perf_ras_pops       (perf_ras_pops)
        );
    end else begin : gen_no_bp
        assign pred0               = '0;
        assign pred1               = '0;
        assign ras_valid           = 1'b0;
        assign ras_top_pc          = 32'd0;
        assign ras_top_t           = 1'b0;
        assign perf_loop_overrides = 32'd0;
        assign perf_sc_overrides   = 32'd0;
        assign perf_ras_pushes     = 32'd0;
        assign perf_ras_pops       = 32'd0;
    end

    logic [4:0]  bp_idx0, bp_idx1;
    logic        bp_pred_taken0, bp_pred_taken1;
    logic [31:0] bp_pred_target0, bp_pred_target1;
    logic        ras_ret0, ras_ret1;

    logic        uncond_br0, uncond_br1;

    assign bp_idx0         = fetch_pc[6:2] ^ bp_ghr;
    assign uncond_br0      = (fe_uop0.uclass == UOP_BRANCH) && !cpsr_t &&
                             (fe_uop0.cond == 4'he) && !fe_uop0.cbz_check && (fe_uop0.sub_op == 4'd0);
    assign bp_pred_taken0  = uncond_br0 || ((fe_uop0.uclass == UOP_BRANCH) && !cpsr_t &&
                             bp_btb_valid[fetch_pc[BW+1:2]] && (bp_btb_tag[fetch_pc[BW+1:2]] == fetch_pc[31:BW+2]) && (PERFORMANCE ? pred0.prediction : bp_pht[bp_idx0][1]));
    assign bp_pred_target0 = uncond_br0 ? ((fetch_pc + 32'd8 + fe_uop0.imm32) & 32'hFFFF_FFFC) : bp_btb_target[fetch_pc[BW+1:2]];

    assign bp_idx1         = pc_slot1[6:2] ^ bp_ghr;
    assign uncond_br1      = (fe_uop1.uclass == UOP_BRANCH) && !cpsr_t &&
                             (fe_uop1.cond == 4'he) && !fe_uop1.cbz_check && (fe_uop1.sub_op == 4'd0);
    assign bp_pred_taken1  = uncond_br1 || ((fe_uop1.uclass == UOP_BRANCH) && !cpsr_t &&
                             bp_btb_valid[pc_slot1[BW+1:2]] && (bp_btb_tag[pc_slot1[BW+1:2]] == pc_slot1[31:BW+2]) && (PERFORMANCE ? pred1.prediction : bp_pht[bp_idx1][1]));
    assign bp_pred_target1 = uncond_br1 ? ((pc_slot1 + 32'd8 + fe_uop1.imm32) & 32'hFFFF_FFFC) : bp_btb_target[pc_slot1[BW+1:2]];

    assign ras_ret0 = PERFORMANCE && !cpsr_t && (fe_uop0.uclass == UOP_BX) && !fe_uop0.branch_link &&
                      (fe_uop0.rm == 4'd14) && (fe_uop0.cond == 4'he) && ras_valid && !ras_top_t;
    assign ras_ret1 = PERFORMANCE && !cpsr_t && (fe_uop1.uclass == UOP_BX) && !fe_uop1.branch_link &&
                      (fe_uop1.rm == 4'd14) && (fe_uop1.cond == 4'he) && ras_valid && !ras_top_t && !fe_uop0.branch_link;

    // =========================================================================
    assign target_valid  = bp_pred_taken0 || bp_pred_taken1 || ras_ret0 || ras_ret1;
    assign stream_target = bp_pred_taken0 ? bp_pred_target0 :
                           ras_ret0       ? ras_top_pc      :
                           bp_pred_taken1 ? bp_pred_target1 : ras_top_pc;
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pf_valid<=0; pf_fills<=0;
        end else if(!pf_enable || dsb_inv_all || scu_inv_all) begin
            pf_valid<=0;
        end else if(pf_req && pf_ready) begin
            pf_valid[pf_addr[6:4]]<=1;
            pf_tag[pf_addr[6:4]]<=pf_addr[31:7];
            pf_line[pf_addr[6:4]]<=pf_data;
            pf_fills<=pf_fills+1;
        end
    end

    // 4. Parameterized Reorder Buffer (ROB) & Dual-Ported Register Alias Tables
    //    (Mutually-exclusive VFP vm/vd & res_vfp share rm/ra & res_lo; LSU fault latched once)
    // =========================================================================
    typedef struct packed {
        logic         busy;
        logic         issued;
        logic         ready;
        leg_uop_t     uop;
        logic [31:0]  seq_pc;
        logic [31:0]  pred_pc;
        bp_lookup_t   dir_key;
        logic         rn_rdy;
        logic         rn_hi;
        logic [RW-1:0]   rn_tag;
        logic [31:0]  rn_val;
        logic         rm_rdy;   // GPR Rm (or VFP Vm when uclass == UOP_VFP)
        logic         rm_hi;
        logic [RW-1:0]   rm_tag;
        logic [31:0]  rm_val;
        logic         ra_rdy;   // GPR Ra (or VFP Vd when uclass == UOP_VFP)
        logic         ra_hi;
        logic [RW-1:0]   ra_tag;
        logic [31:0]  ra_val;
        logic         flg_rdy;
        logic [RW-1:0]   flg_tag;
        logic [3:0]   flg_val;
        logic         vn_rdy;   // VFP Vn low (or Sn)
        logic         vn_hi;
        logic [RW-1:0]   vn_tag;
        logic [31:0]  vn_val;
        logic         vn2_rdy;  // VFP Vn high (FP64)
        logic         vn2_hi;
        logic [RW-1:0]   vn2_tag;
        logic [31:0]  vn2_val;
        logic         rm2_rdy;  // VFP Vm high (FP64)
        logic         rm2_hi;
        logic [RW-1:0]   rm2_tag;
        logic [31:0]  rm2_val;
        logic         ra2_rdy;  // VFP Vd high (FP64 MAC / VSTR.64)
        logic         ra2_hi;
        logic [RW-1:0]   ra2_tag;
        logic [31:0]  ra2_val;
        logic         cond_pass;
        logic         wb_rdy;
        logic [31:0]  res_lo;   // GPR result or VFP low result
        logic [31:0]  res_hi;   // GPR wb/hi result or VFP high result
        logic [3:0]   res_nzcv;
        logic         res_q;
        logic         vfp_wr;
        logic         vfp_wr64;
        logic [3:0]   res_fpscr_nzcv;
        logic [4:0]   fp_exc;
        logic         fpscr_wr;
        logic         is_ctrl_redirect;
        logic [31:0]  target_pc;
        logic         target_t;
        logic         fault;
    } rob_entry_t;

    rob_entry_t  rob [0:DEPTH-1];
    logic [RW-1:0]  rob_head, rob_tail;
    logic [RW:0] rob_count;
    logic [31:0] lsu_fault_dfsr;
    logic [31:0] lsu_fault_dfar;

    logic        rat_v     [0:14];
    logic [RW-1:0]  rat_tag   [0:14];
    logic        rat_hi    [0:14];
    logic        vrat_v    [0:31];
    logic [RW-1:0]  vrat_tag  [0:31];
    logic        vrat_hi   [0:31];
    logic        frat_v;
    logic [RW-1:0]  frat_tag;

    typedef struct packed {
        logic        valid;
        logic [RW-1:0]  rob_idx;
        leg_uop_t    uop;
        logic        cond_pass;
        logic [31:0] res_lo;
        logic [31:0] res_hi;
        logic [3:0]  res_nzcv;
        logic        res_q;
        logic        vfp_wr;
        logic        vfp_wr64;
        logic [3:0]  res_fpscr;
        logic [4:0]  fp_exc;
        logic        fpscr_wr;
    } slow_pipe_t;

    slow_pipe_t mul_vfp_s1, mul_vfp_s2, slow_wb;
    logic [63:0] src_a, src_b, src_c;
    logic [31:0] acc_low, acc_low_q, acc_high_q;
    logic [63:0] add_a, add_b;

    // Dual Out-of-Order Fast Integer Pipes (ALU0 picks oldest ready, ALU1 picks 2nd-oldest ready!)
    logic        fast0_valid, fast1_valid;
    logic [RW-1:0]  fast0_idx,   fast1_idx;
    // Performance: independent direct-branch issue port. Link and indirect
    // branches retain the integer path for architectural register writes.
    logic [1:0] narrow_v;
    logic [RW-1:0] narrow_idx [0:1];
    logic [31:0] narrow_val [0:1];
    logic [2:0] dispatched_width;
    logic [31:0] perf_dispatch_packets, perf_quad_packets;
    logic branch_valid;
    logic [RW-1:0] branch_idx;
    logic [2:0] issued_width;
    logic        fast0_ooo,   fast1_ooo;

    // Distributed tag queues. Data stays in the shared ROB, with local
    // age arbitration and load-balanced INT0/INT1 steering.
    localparam int IQ_SIZE = ULTRA ? 16 : (PERFORMANCE ? 12 : 6);
    localparam int INT0=0, INT1=1, LONG_OP=2, BR=3, BYPASS=4;
    logic [IQ_SIZE-1:0] iq_valid [0:3];
    logic [RW-1:0] iq_tag [0:3][0:IQ_SIZE-1];
    logic [2:0] iq_bank[0:3];
    logic [3:0] iq_slot[0:3];
    logic [3:0] admit;
    logic [3:0] chosen;
    logic [RW-1:0] winner[0:3];
    logic [1:0] extra_chosen;
    logic [RW-1:0] extra_winner[0:1];
    logic steer;

    function automatic int bank_of(input leg_uop_t op, input logic turn);
        case (op.uclass)
            UOP_BRANCH: return op.branch_link ? INT0 : BR;
            UOP_BX: return INT0;
            UOP_ALU,UOP_MOVT,UOP_BITFIELD,UOP_MISC,UOP_NOP: return turn ? INT1 : INT0;
            UOP_MUL,UOP_MULL: return LONG_OP;
            UOP_VFP: return vfp_is_ls(op) ? BYPASS : LONG_OP;
            FP_EXT: return fp_ext_pipelined(op) ? LONG_OP : BYPASS;
            default: return BYPASS;
        endcase
    endfunction
    logic steer_after[0:3];
    always_comb begin : allocate_queues
        logic [IQ_SIZE-1:0] used[0:3];
        logic turn;
        turn=steer;
        for(int q=0;q<4;q++) used[q]=iq_valid[q];
        for(int j=0;j<4;j++) begin
            int bank, occ0, occ1;
            logic pref;
            occ0 = 0; occ1 = 0;
            for (int l = 0; l < IQ_SIZE; l++) begin
                occ0 = occ0 + int'(used[0][l]);
                occ1 = occ1 + int'(used[1][l]);
            end
            pref = (occ0 < occ1) ? 1'b0 : ((occ1 < occ0) ? 1'b1 : turn);
            case(j)
                0: bank=bank_of(fe_uop0,pref);
                1: bank=bank_of(fe_uop1,pref);
                2: bank=bank_of(extra_uop[0],pref);
                default: bank=bank_of(extra_uop[1],pref);
            endcase
            if(bank<2) turn=(bank==0);
            steer_after[j]=turn;
            iq_bank[j]=3'(bank);
            iq_slot[j]=4'd0;
            admit[j]=!PERFORMANCE || bank==BYPASS;
            if(PERFORMANCE && bank!=BYPASS)
                for(int l=0;l<IQ_SIZE;l++)
                    if(!admit[j] && !used[bank][l]) begin
                        admit[j]=1;
                        iq_slot[j]=4'(l);
                        used[bank][l]=1;
                    end
        end
    end
    for(genvar q=0;q<4;q++) begin : issue_bank
        always_comb begin
            logic [RW-1:0] best;
            best='1;
            chosen[q]=0;
            winner[q]=0;
            for(int l=0;l<IQ_SIZE;l++) begin
                logic [RW-1:0] t, age;
                t=iq_tag[q][l];
                age=t-rob_head;
                if(iq_valid[q][l] && rob[t].busy && !rob[t].issued && !rob[t].ready &&
                    rob[t].rn_rdy && rob[t].rm_rdy && rob[t].ra_rdy && rob[t].flg_rdy &&
                    (!u_uses_vfp(rob[t].uop) ||
                     (rob[t].vn_rdy && rob[t].vn2_rdy && rob[t].rm2_rdy && rob[t].ra2_rdy)) &&
                    (!chosen[q] || age<best)) begin
                    best=age;
                    chosen[q]=1;
                    winner[q]=t;
                end
            end
        end
        if(q<2) begin : simple_pick
            always_comb begin
                logic [RW-1:0] best;
                best='1;
                extra_chosen[q]=0;
                extra_winner[q]=0;
                for(int l=0;l<IQ_SIZE;l++) begin
                    logic [RW-1:0] t, age;
                    t=iq_tag[q][l];
                    age=t-rob_head;
                    if(ULTRA && !cpsr_t && chosen[q] && t!=winner[q] &&
                        iq_valid[q][l] && rob[t].busy && !rob[t].issued && !rob[t].ready &&
                        rob[t].rn_rdy && rob[t].rm_rdy && rob[t].ra_rdy &&
                        rob[t].flg_rdy && simple_int(rob[t].uop) &&
                        (!extra_chosen[q] || age<best)) begin
                        best=age;
                        extra_chosen[q]=1;
                        extra_winner[q]=t;
                    end
                end
            end
        end
    end
    if(PERFORMANCE) begin : distributed_select
        always_comb begin
            fast0_valid=chosen[INT0]; fast0_idx=winner[INT0];
            fast1_valid=chosen[INT1]; fast1_idx=winner[INT1];
            fast0_ooo=fast0_idx!=rob_head && !rob[rob_head].ready;
            fast1_ooo=fast1_idx!=rob_head && !rob[rob_head].ready;
            branch_valid=chosen[BR]; branch_idx=winner[BR];
            narrow_v[0]=extra_chosen[0];
            // Reserve the sixth slot for memory when both integer pipes,
            // the branch, long pipe and first narrow pipe are all selected.
            narrow_v[1]=extra_chosen[1] && !(chosen[INT0] && chosen[INT1] &&
                chosen[BR] && chosen[LONG_OP] && extra_chosen[0] &&
                (rob[rob_head].uop.uclass inside {UOP_LOAD,UOP_STORE,UOP_VFP} ||
                 ld_alloc || ld_forward || sb_push));
            narrow_idx[0]=extra_winner[0];
            narrow_idx[1]=extra_winner[1];
        end
    end else begin : legacy_select
    always_comb begin
        narrow_v = 0;
        narrow_idx[0] = '0;
        narrow_idx[1] = '0;
        branch_valid = 0;
        branch_idx = '0;
        fast0_valid = 1'b0; fast0_idx = 3'd0; fast0_ooo = 1'b0;
        fast1_valid = 1'b0; fast1_idx = 3'd0; fast1_ooo = 1'b0;
        begin : scan_dual_fast
            logic saw_unready;
            saw_unready = 1'b0;
            for (int k = 0; k < DEPTH; k++) begin
                logic [RW-1:0] idx;
                idx = rob_head + k[RW-1:0];
                if (k < rob_count && rob[idx].busy) begin
                    if (!rob[idx].ready) begin
                        if (!rob[idx].issued &&
                            rob[idx].rn_rdy && rob[idx].rm_rdy && rob[idx].ra_rdy && rob[idx].flg_rdy) begin
                            if (PERFORMANCE && rob[idx].uop.uclass == UOP_BRANCH &&
                                !rob[idx].uop.branch_link) begin
                                if (!branch_valid) begin
                                    branch_valid = 1;
                                    branch_idx = idx;
                                end
                            end else if (!fast0_valid &&
                                (rob[idx].uop.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_BX, UOP_NOP})) begin
                                fast0_valid = 1'b1;
                                fast0_idx   = idx;
                                fast0_ooo   = saw_unready;
                            end else if (fast0_valid && !fast1_valid &&
                                         (rob[idx].uop.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_BRANCH, UOP_NOP})) begin
                                fast1_valid = 1'b1;
                                fast1_idx   = idx;
                                fast1_ooo   = saw_unready;
                            end else if (ULTRA && !cpsr_t && simple_int(rob[idx].uop)) begin
                                if (!narrow_v[0]) begin
                                    narrow_v[0] = 1;
                                    narrow_idx[0] = idx;
                                end else if (!narrow_v[1]) begin
                                    narrow_v[1] = 1;
                                    narrow_idx[1] = idx;
                                end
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

    end

    // Two simple integer execution paths. Independent of the branch unit. No new multipliers, LSU or flag ports.
    for (genvar j=0;j<2;j++) begin : narrow
        always_comb begin
            logic [31:0] a,b;
            a = rob[narrow_idx[j]].rn_val;
            b = rob[narrow_idx[j]].uop.use_imm ?
                rob[narrow_idx[j]].uop.imm32 : rob[narrow_idx[j]].rm_val << rob[narrow_idx[j]].uop.sh_amt;
            case (rob[narrow_idx[j]].uop.alu_op)
                ALU_MOV: narrow_val[j] = b;
                ALU_MVN: narrow_val[j] = ~b;
                ALU_BIC: narrow_val[j] = a & ~b;
                ALU_SUB: narrow_val[j] = a-b;
                ALU_AND: narrow_val[j] = a&b;
                ALU_EOR: narrow_val[j] = a^b;
                ALU_ORR: narrow_val[j] = a|b;
                default: narrow_val[j] = a+b;
            endcase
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
    logic [RW-1:0] slow_sel_idx;
    if (PERFORMANCE) begin
        assign slow_sel_valid=chosen[LONG_OP];
        assign slow_sel_idx=winner[LONG_OP];
    end else always_comb begin
        slow_sel_valid = 1'b0;
        slow_sel_idx   = 3'd0;
        for (int k = 0; k < DEPTH; k++) begin
            logic [RW-1:0] idx;
            idx = rob_head + k[RW-1:0];
            if (k < rob_count && rob[idx].busy && !rob[idx].ready && !rob[idx].issued) begin
                if ((rob[idx].uop.uclass inside {UOP_MUL, UOP_MULL}) &&
                    rob[idx].rn_rdy && rob[idx].rm_rdy && rob[idx].ra_rdy && rob[idx].flg_rdy && !slow_sel_valid) begin
                    slow_sel_valid = 1'b1;
                    slow_sel_idx   = idx;
                end else if (((rob[idx].uop.uclass == UOP_VFP && !vfp_is_ls(rob[idx].uop)) ||
                              fp_ext_pipelined(rob[idx].uop)) &&
                             rob[idx].rn_rdy && rob[idx].vn_rdy && rob[idx].vn2_rdy &&
                             rob[idx].rm_rdy && rob[idx].rm2_rdy &&
                             rob[idx].ra_rdy && rob[idx].ra2_rdy &&
                             rob[idx].flg_rdy && !slow_sel_valid) begin
                    slow_sel_valid = 1'b1;
                    slow_sel_idx   = idx;
                end
            end
        end
    end

    // S1 contains registered operands. S2 holds products and delayed addends.
    logic [31:0] slow_mul_res, slow_mul_hi;
    leg_uop_t product_op;
    always_comb begin
        product_op = mul_vfp_s1.uop;
        if (product_op.uclass==UOP_MUL)
            product_op.sub_op = product_op.sub_op inside {3,4} ? 4'd3 : 4'd0;
    end
    legv7_alu_shifter #(.ENABLE_MUL(1), .ENABLE_DIV(0)) u_slow_mul (
        .uop(product_op), .rn_val(src_a[31:0]), .rm_val(src_b[31:0]), .ra_val('0),
        .nzcv_in('0), .q_in(1'b0), .res_out(slow_mul_res), .res_hi_out(slow_mul_hi),
        .nzcv_out(), .q_out()
    );

    // Final stage. No combinational path from a multiplier through an adder.
    always_comb begin : finish_slow
        logic [63:0] wide;
        logic [31:0] product, result;
        leg_uop_t op;
        op = mul_vfp_s2.uop;
        slow_wb = mul_vfp_s2;
        product = mul_vfp_s2.res_lo;
        result = product;
        wide = {mul_vfp_s2.res_hi, product};
        case (op.uclass)
            UOP_MUL: begin
                case (op.sub_op)
                    1,4: result = product + acc_high_q;
                    2: result = acc_high_q - product;
                    default: ;
                endcase
                slow_wb.res_lo = result;
                slow_wb.res_q = op.sub_op==4 && product[31]==acc_high_q[31] && product[31]!=result[31];
                slow_wb.res_nzcv[3:2] = {result[31],result==0};
            end
            UOP_MULL: begin
                if (op.sub_op[0]) wide = wide + {acc_high_q,acc_low_q};
                slow_wb.res_lo = wide[31:0];
                slow_wb.res_hi = wide[63:32];
                slow_wb.res_nzcv[3:2] = {wide[63],wide==0};
            end
            UOP_VFP: begin
                if (op.vfp_op inside {VFP_MLA_F32,VFP_MLS_F32,VFP_ADD_F32,VFP_SUB_F32})
                begin
                    leg_fp::result_t added;
                    added = leg_fp::arithmetic(op.vfp_op inside {VFP_MLS_F32,VFP_SUB_F32} ?
                        leg_fp::SUB : leg_fp::ADD,0,fpscr_low[25],fpscr_low[24],fpscr_low[23:22],
                        leg_fp::unpack_fp({32'd0,add_a[31:0]},0,fpscr_low[24]),
                        leg_fp::unpack_fp({32'd0,add_b[31:0]},0,fpscr_low[24]),106'd0);
                    slow_wb.res_lo = added.bits[31:0];
                    slow_wb.fp_exc = mul_vfp_s2.fp_exc | added.flags;
                end
            end
            FP_EXT: begin
                leg_fp::op_t efn;
                efn = leg_fp::op_t'(op.sysm[4:0]);
                if (!op.sysm[7] && (efn inside {leg_fp::ADD, leg_fp::SUB, leg_fp::MLA, leg_fp::MLS, leg_fp::NMLA, leg_fp::NMLS})) begin
                    leg_fp::result_t added;
                    logic edp, esub;
                    edp  = op.sysm[5];
                    esub = (efn inside {leg_fp::SUB, leg_fp::MLS, leg_fp::NMLA});
                    added = leg_fp::arithmetic(esub ? leg_fp::SUB : leg_fp::ADD, edp,
                        fpscr_low[25], fpscr_low[24], fpscr_low[23:22],
                        leg_fp::unpack_fp(add_a, edp, fpscr_low[24]),
                        leg_fp::unpack_fp(add_b, edp, fpscr_low[24]), 106'd0);
                    slow_wb.res_lo = added.bits[31:0];
                    slow_wb.res_hi = added.bits[63:32];
                    slow_wb.fp_exc = mul_vfp_s2.fp_exc | added.flags;
                end
            end
            default: ;
        endcase
    end

    typedef enum logic [2:0] {
        MEM_IDLE      = 3'd0,
        MEM_PTW_L1    = 3'd1,
        MEM_PTW_L2    = 3'd2,
        MEM_MULTI_RUN = 3'd3,
        MEM_MULTI_W   = 3'd4,
        DIV_RUN       = 3'd5,
        LOAD_RETURN   = 3'd6,
        FP_RUN        = 3'd7
    } mem_fsm_e;

    mem_fsm_e    mem_state;
    logic        div_start_w, div_busy, div_done;
    logic [31:0] div_quot_out, div_rem_out;
    logic [31:0] ptw_va;
    logic [3:0]  ptw_l1_domain;
    logic [15:0] multi_mask;
    logic [31:0] multi_va, multi_wb_val;
    logic [3:0]  multi_cur_reg;
    logic        multi_is_load, multi_do_wb;

    // Effective Virtual Address & Combinational D-TLB Lookup for ROB Head Load/Store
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
                    2'b01: head_ls_off = rob[rob_head].rm_val >> rob[rob_head].uop.sh_amt;
                    2'b10: head_ls_off = $unsigned($signed(rob[rob_head].rm_val) >>> rob[rob_head].uop.sh_amt);
                    2'b11: head_ls_off = (rob[rob_head].rm_val >> rob[rob_head].uop.sh_amt) |
                                         (rob[rob_head].rm_val << (6'd32 - {1'b0, rob[rob_head].uop.sh_amt}));
                endcase
            end
            head_ls_wb = rob[rob_head].uop.mem_add ? (rob[rob_head].rn_val + head_ls_off) : (rob[rob_head].rn_val - head_ls_off);
            head_ls_va = rob[rob_head].uop.mem_pre ? head_ls_wb : rob[rob_head].rn_val;
        end
    end

    logic        head_is_store;
    assign head_is_store  = (rob[rob_head].uop.uclass == UOP_STORE) ||
                            (rob[rob_head].uop.uclass == UOP_VFP && rob[rob_head].uop.vfp_op == VFP_STR_32);
    assign tlb_d_va       = (mem_state == MEM_MULTI_RUN) ? multi_va : head_ls_va;
    assign tlb_d_is_store = (mem_state == MEM_MULTI_RUN) ? !multi_is_load : head_is_store;

    wire hold_store = SMP && dbus_req && dbus_we && !dbus_ready;

    // Decoupled Out-of-Order VDIV/VSQRT + Serialized FP_EXT Shared FPU Unit
    logic fp_start, fp_start_serial, fpdiv_start, fp_ready, fp_done;
    logic fpdiv_busy, fpdiv_dp;
    logic [RW-1:0] fpdiv_rob_idx, fpdiv_sel_idx;
    logic fpdiv_sel_valid;
    logic [63:0] fp_a, fp_b, fp_c, fp_result;
    logic [31:0] fp_status, fp_in_fpscr;
    leg_fp::op_t fp_cmd;
    leg_uop_t fp_head;

    always_comb begin : fpdiv_pick
        fpdiv_sel_valid = 1'b0;
        fpdiv_sel_idx   = '0;
        for (int k = 0; k < DEPTH; k++) begin
            logic [RW-1:0] idx;
            idx = rob_head + RW'(k);
            if (!fpdiv_sel_valid && k < int'(rob_count) && rob[idx].busy &&
                !rob[idx].issued && !rob[idx].ready && fp_ext_divsqrt(rob[idx].uop) &&
                rob[idx].vn_rdy && rob[idx].vn2_rdy && rob[idx].rm_rdy && rob[idx].rm2_rdy &&
                rob[idx].flg_rdy) begin
                fpdiv_sel_valid = 1'b1;
                fpdiv_sel_idx   = idx;
            end
        end
    end

    assign fp_start_serial = fp_ready && !fpdiv_busy && !ras_flush_r && !hold_store && (mem_state == MEM_IDLE) &&
                         (rob_count > 4'd0) && rob[rob_head].busy &&
                         !rob[rob_head].ready && !rob[rob_head].issued &&
                         rob[rob_head].rn_rdy && rob[rob_head].rm_rdy &&
                         rob[rob_head].ra_rdy && rob[rob_head].flg_rdy &&
                         !rob[rob_head].uop.illegal && !rob[rob_head].uop.quarantined &&
                         eval_cond(rob[rob_head].uop.cond, rob[rob_head].flg_val) &&
                         fp_ext_serial(rob[rob_head].uop);

    assign fpdiv_start = fp_ready && !fpdiv_busy && !fp_start_serial && !ras_flush_r && !hold_store && fpdiv_sel_valid;
    assign fp_start    = fp_start_serial || fpdiv_start;

    always_comb begin : fp_inputs
        logic [7:0] fimm;
        if (fpdiv_start) begin
            rob_entry_t de;
            de     = rob[fpdiv_sel_idx];
            fp_head = de.uop;
            fp_cmd  = leg_fp::op_t'(fp_head.sysm[4:0]);
            fp_a    = fp_head.sub_op[3]
                      ? (fp_head.sub_op[1] ? {de.rm2_val, de.rm_val} : {32'd0, de.rm_val})
                      : (fp_head.sysm[5]   ? {de.vn2_val, de.vn_val} : {32'd0, de.vn_val});
            fp_b    = fp_head.sub_op[1] ? {de.rm2_val, de.rm_val} : {32'd0, de.rm_val};
            fp_c    = 64'd0;
            // Clear low 5 sticky bits so fp_status[4:0] captures ONLY this op's new exception flags.
            fp_in_fpscr = {4'd0, fpscr_low[27:5], 5'd0};
        end else begin
            fp_head = rob[rob_head].uop;
            fp_cmd  = leg_fp::op_t'(fp_head.sysm[4:0]);
            fimm    = {fp_head.imm32[19:16], fp_head.imm32[3:0]};
            fp_a    = fp_head.sysm[5] ? vfp_d[fp_head.vfp_vn[4:1]] : {32'd0, vfp_s[fp_head.vfp_vn]};
            fp_b    = fp_head.sub_op[1] ? vfp_d[fp_head.vfp_vm[4:1]] : {32'd0, vfp_s[fp_head.vfp_vm]};
            fp_c    = fp_head.sub_op[2] ? vfp_d[fp_head.vfp_vd[4:1]] : {32'd0, vfp_s[fp_head.vfp_vd]};
            if (fp_head.sub_op[3]) fp_a = fp_b;
            if (fp_cmd inside {leg_fp::CMP, leg_fp::CMPE}) begin
                fp_a = fp_c;
                if (fp_head.imm32[16]) fp_b = 0;
            end
            if (fp_head.sysm[7])
                fp_a = fp_head.sysm[5] ? {fimm[7], ~fimm[6], {8{fimm[6]}}, fimm[5:0], 48'd0} :
                    {32'd0, fimm[7], ~fimm[6], {5{fimm[6]}}, fimm[5:0], 19'd0};
            if (fp_head.sysm[6]) fp_a = fp_head.sub_op[0] ? fp_c :
                {rob[rob_head].rm_val, rob[rob_head].rn_val};
            fp_in_fpscr = {fpscr_nzcv, fpscr_low};
        end
    end
    leg_vfp_fpu u_fp_ext(
        .clk,.rst_n,.flush(ras_flush_r),.start(fp_start),.dp(fp_head.sysm[5]),
        .op(fp_cmd),.a(fp_a),.b(fp_b),.c(fp_c),.fpscr(fp_in_fpscr),
        .ready(fp_ready),.done(fp_done),.result(fp_result),.fpscr_out(fp_status));
    logic [31:0] fp_status_q;

    assign div_start_w = !hold_store && (mem_state == MEM_IDLE) &&
                         (rob_count > 4'd0) && rob[rob_head].busy &&
                         !rob[rob_head].ready && !rob[rob_head].issued &&
                         rob[rob_head].rn_rdy && rob[rob_head].rm_rdy &&
                         rob[rob_head].ra_rdy && rob[rob_head].flg_rdy &&
                         !rob[rob_head].uop.illegal && !rob[rob_head].uop.quarantined &&
                         eval_cond(rob[rob_head].uop.cond, rob[rob_head].flg_val) &&
                         (rob[rob_head].uop.uclass == UOP_DIV);

    leg_fast_div u_fast_div (
        .clk       (clk),
        .rst_n     (rst_n),
        .flush     (ras_flush_r),
        .start     (div_start_w),
        .is_signed (rob[rob_head].uop.is_signed),
        .dividend  (rob[rob_head].rn_val),
        .divisor   (rob[rob_head].rm_val),
        .busy      (div_busy),
        .done      (div_done),
        .quot_out  (div_quot_out),
        .rem_out   (div_rem_out)
    );

    // Combinational PTW Refill into u_tlb (L1 ITLB/DTLB + unified L2 STLB)
    always_comb begin
        tlb_refill_valid = 1'b0;
        tlb_refill_entry = '0;
        if (rst_n && !hold_store && (!SYNC_DMEM || !dbus_req)) begin
            if (mem_state == MEM_PTW_L1 && dbus_rdata[1:0] == 2'b10) begin
                tlb_refill_valid = 1'b1;
                tlb_refill_entry = '{
                    valid:      1'b1,
                    is_section: 1'b1,
                    global_bit: !dbus_rdata[17],
                    asid:       cp15_contextidr[7:0],
                    vpn:        ptw_va[31:12],
                    ppn:        {dbus_rdata[31:20], 8'd0},
                    domain:     dbus_rdata[8:5],
                    ap:         {dbus_rdata[15], dbus_rdata[11:10]},
                    xn:         dbus_rdata[4]
                };
            end else if (mem_state == MEM_PTW_L2 && dbus_rdata[1:0] != 2'b00) begin
                tlb_refill_valid = 1'b1;
                tlb_refill_entry = '{
                    valid:      1'b1,
                    is_section: 1'b0,
                    global_bit: !dbus_rdata[11],
                    asid:       cp15_contextidr[7:0],
                    vpn:        ptw_va[31:12],
                    ppn:        dbus_rdata[31:12],
                    domain:     ptw_l1_domain,
                    ap:         {dbus_rdata[9], dbus_rdata[5:4]},
                    xn:         dbus_rdata[0]
                };
            end
        end
    end

    // Forward declarations for unified OOO/Fast LSU & Store Buffer commit hooks
    localparam int SB_W = $clog2(SB_ENTRIES);
    logic            sb_h0_hit, sb_h0_more, sb_h1_hit, sb_h2_hit, sb_h3_hit;
    logic [SB_W-1:0] sb_h0_slot, sb_h1_slot, sb_h2_slot, sb_h3_slot;
    logic            fast_ld_comb, fast_ld_fwd, fast_ld_sram, ls_fast_want;
    logic [31:0]     ls_ld_addr, ls_ld_wb, ls_st_wb;
    logic            sync_ld_pending;
    logic [RW-1:0]   sync_ld_tag;
    logic [31:0]     sync_ld_addr, sync_ld_fwd_data;
    logic [3:0]      sync_ld_fwd_mask;
    logic            ldr64_pending, ldr64_sram_phase, multi_fp_ooo64;
    logic [RW-1:0]   ldr64_tag;
    logic [31:0]     ldr64_lo, ldr64_va_hi, ldr64_fwd_data;
    logic [3:0]      ldr64_fwd_mask;

    // Same-cycle combinational commit signals for TAGE-SC-L training (zero 1-cycle history lag)
    wire head0_ret_base = rst_n && !hold_store && (rob_count > 4'd0) && !sb_h0_more &&
                          rob[rob_head].busy && rob[rob_head].ready &&
                          !rob[rob_head].uop.illegal && !rob[rob_head].uop.quarantined &&
                          !rob[rob_head].fault;
    wire [RW-1:0] head1_idx = rob_head + RW'(1);
    wire head0_will_flush = head0_ret_base && (
        (rob[rob_head].cond_pass && (
            (rob[rob_head].uop.uclass inside {UOP_SVC_SMC, UOP_CP15, UOP_SYS_PSR, UOP_BARRIER}) ||
            (rob[rob_head].uop.rd_write && rob[rob_head].uop.rd == 4'd15) ||
            ((rob[rob_head].uop.uclass inside {UOP_BRANCH, UOP_BX}) &&
                !((rob[rob_head].target_pc == rob[rob_head].pred_pc) && (rob[rob_head].target_t == cpsr_t))) ||
            (!(rob[rob_head].uop.uclass inside {UOP_BRANCH, UOP_BX}) && rob[rob_head].is_ctrl_redirect))) ||
        (!rob[rob_head].cond_pass && (rob[rob_head].pred_pc != rob[rob_head].seq_pc))
    );
    wire head1_ret_base = head0_ret_base && !head0_will_flush && !it_is_active(cpsr_it) &&
                          (rob_count >= 4'd2) && rob[head1_idx].busy && rob[head1_idx].ready &&
                          !rob[head1_idx].fault && !is_serializing(rob[head1_idx].uop) &&
                          (rob[head1_idx].uop.uclass != UOP_BX) &&
                          !vfp_is_str64(rob[head1_idx].uop) && !(sb_h0_hit && sb_h1_hit);

    assign bp_upd0_valid = PERFORMANCE && head0_ret_base && (rob[rob_head].uop.uclass == UOP_BRANCH);
    assign bp_upd0_key   = rob[rob_head].dir_key;
    assign bp_upd0_pc    = rob[rob_head].uop.pc;
    assign bp_upd0_taken = rob[rob_head].cond_pass && rob[rob_head].is_ctrl_redirect;

    assign bp_upd1_valid = PERFORMANCE && head1_ret_base && (rob[head1_idx].uop.uclass == UOP_BRANCH);
    assign bp_upd1_key   = rob[head1_idx].dir_key;
    assign bp_upd1_pc    = rob[head1_idx].uop.pc;
    assign bp_upd1_taken = rob[head1_idx].cond_pass && rob[head1_idx].is_ctrl_redirect;

    // Same-cycle CP15 TLB / Cache maintenance & DSB / I$ fill triggers
    wire head0_commit_ok = head0_ret_base && rob[rob_head].cond_pass;
    wire head0_cp15_wr   = head0_commit_ok && (rob[rob_head].uop.uclass == UOP_CP15) &&
                           !rob[rob_head].uop.cp_read && (cpsr_mode != MODE_USR);
    wire [10:0] head0_cp15_op = {rob[rob_head].uop.cp_crn, rob[rob_head].uop.cp_crm, rob[rob_head].uop.cp_opc2};

    assign cp15_ic_inv_all       = head0_cp15_wr && (head0_cp15_op == {4'd7, 4'd5, 3'd0});
    assign cp15_dc_inv_all       = head0_cp15_wr && ((head0_cp15_op == {4'd7, 4'd6, 3'd0}) || (head0_cp15_op == {4'd7, 4'd14, 3'd0}));
    assign cp15_dc_inv_line      = head0_cp15_wr && ((head0_cp15_op == {4'd7, 4'd6, 3'd1}) || (head0_cp15_op == {4'd7, 4'd14, 3'd1}));
    assign cp15_dc_inv_word      = rob[rob_head].rn_val[31:2];
    assign cp15_tlb_inv_all      = head0_cp15_wr && (head0_cp15_op == {4'd8, 4'd7, 3'd0});
    assign cp15_tlb_inv_mva      = head0_cp15_wr && (head0_cp15_op == {4'd8, 4'd7, 3'd1});
    assign cp15_tlb_inv_va       = rob[rob_head].rn_val;
    assign cp15_tlb_inv_asid     = head0_cp15_wr && (head0_cp15_op == {4'd8, 4'd7, 3'd2});
    assign cp15_tlb_inv_asid_val = rob[rob_head].rn_val[7:0];

    wire head0_barrier = head0_commit_ok && (rob[rob_head].uop.uclass == UOP_BARRIER);
    assign ic_fill_en  = rst_n && !hold_store && (mem_state == MEM_IDLE) &&
                         cp15_sctlr[12] && if_tlb_hit && !if_tlb_fault && !ic_hit;
    assign dsb_inv_all = (SMP && (scu_inv_all || snoop_valid)) ||
                         cp15_ic_inv_all || cp15_tlb_inv_all || cp15_tlb_inv_mva || cp15_tlb_inv_asid ||
                         head0_barrier || (head0_cp15_wr && head0_cp15_op == {4'd1, 4'd0, 3'd0});
    assign dsb_fill_en = rst_n && !hold_store && (mem_state == MEM_IDLE) && (int'(rob_count) < DEPTH);

    // Combinational Read Address for Zero-Wait Single-Cycle Load & Fast OOO LSU!
    assign dbus_rpaddr = (mem_state == MEM_IDLE) ?
                         (ldr64_pending ? {ldr64_va_hi[31:2], 2'b00} :
                          (fast_ld_comb || fast_ld_sram) ? {ls_ld_addr[31:2], 2'b00} :
                          {d_tlb_pa[31:2], 2'b00}) :
                         dbus_paddr;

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

    // Predicated integer operations use Ra for the old destination. Other
    // operations can require all three inputs and must serialize on failure.
    function automatic logic blocks_rename(input leg_uop_t u);
        logic merge_old;
        merge_old = (u.uclass inside {UOP_ALU,UOP_MOVT,UOP_MISC}) && !u.sh_by_reg && u.rd!=15;
        return fp_ext_serial(u) ||
               (u.uclass inside {UOP_DIV,UOP_IT,UOP_MULL,UOP_MULTI_MEM,UOP_DUAL_MEM}) ||
               (u.uclass==UOP_VFP && (u.vfp_op inside {VFP_MRS,VFP_MSR})) ||
               (u.cond<4'he && u.uclass==UOP_VFP && u_writes_vfp32(u)) ||
               (u.cond<4'he && (u.rd_write || u.set_flags || u.branch_link) && !merge_old);
    endfunction

    // Base writeback is renamed via rat_hi/res_hi for unconditional loads/stores.
    // Conditional mem_wb falls back to pending_base serialization.
    function automatic logic wb_renamable(input leg_uop_t u);
        return u.mem_wb && (u.uclass inside {UOP_LOAD, UOP_STORE}) &&
               (u.cond == 4'he) && (u.rn < 4'd15) && !(u.rd_write && u.rn == u.rd);
    endfunction
    logic [15:0] pending_base;
    function automatic logic [15:0] base_mask(input leg_uop_t u);
        return (u.mem_wb && (u.uclass inside {UOP_LOAD, UOP_STORE}) && !wb_renamable(u)) ? (16'b1<<u.rn) : 0;
    endfunction
    function automatic logic base_conflict(input leg_uop_t u,input logic [15:0] mask);
        return mask[u.rn] || (!u.use_imm && mask[u.rm]) ||
               (u.rd_write && mask[u.rd]) ||
               ((u.uclass inside {UOP_STORE,UOP_MUL,UOP_MULL,UOP_BITFIELD} || u.sh_by_reg) && mask[u.ra]);
    endfunction

    function automatic logic is_serializing(input leg_uop_t u);
        return u.illegal || u.quarantined || fp_ext_serial(u) ||
               (u.uclass inside {UOP_MULTI_MEM, UOP_DUAL_MEM, UOP_DIV, UOP_TBB, UOP_CP15, UOP_SYS_PSR, UOP_SVC_SMC, UOP_IT, UOP_BARRIER}) ||
               (u.uclass==UOP_MULL && u.sub_op[0]) ||
               (u.uclass == UOP_VFP && (u.vfp_op inside {VFP_MRS,VFP_MSR})) ||
               (u.rd_write && u.rd == 4'd15);
    endfunction

    // Operations that can safely enter ROB behind older ops (executing in-order at rob_head)
    // without draining the entire ROB prior to dispatch.
    function automatic logic pre_serializing(input leg_uop_t u);
        return is_serializing(u) && !(u.uclass inside {UOP_MULTI_MEM, UOP_DUAL_MEM, UOP_DIV});
    endfunction

    function automatic logic u_writes_gpr(input leg_uop_t u, input logic [3:0] r);
        return (r < 4'd15) &&
               ((u.rd_write && u.rd == r) ||
                (u.uclass == UOP_MULL && u.ra == r) ||
                (u.branch_link && r == 4'd14));
    endfunction

    function automatic logic u_writes_gpr_hi(input leg_uop_t u, input logic [3:0] r);
        return (r < 4'd15) && wb_renamable(u) && (u.rn == r);
    endfunction

    // Exceptions are taken only at an instruction boundary. Stop filling the
    // ROB when a level IRQ is pending, otherwise a busy loop can starve it.
    wire drain_irq = (ext_irq && !cpsr_i) || (ext_fiq && !cpsr_f);
    task automatic flush_ooo_pipeline(input logic [31:0] new_pc);
        for (int i = 0; i < DEPTH; i++) rob[i].busy <= 1'b0;
        for (int i = 0; i < 15; i++) begin rat_v[i] <= 1'b0; rat_hi[i] <= 1'b0; end
        for (int i = 0; i < 32; i++) begin vrat_v[i] <= 1'b0; vrat_hi[i] <= 1'b0; end
        pending_base <= 0;
        sync_ld_pending <= 1'b0;
        ldr64_pending <= 1'b0;
        ldr64_sram_phase <= 1'b0;
        fpdiv_busy <= 1'b0;
        frat_v     <= 1'b0;
        rob_head   <= 3'd0;
        rob_tail   <= 3'd0;
        rob_count  <= 4'd0;
        mul_vfp_s1.valid <= 0;
        mul_vfp_s2.valid <= 0;
        mem_state   <= MEM_IDLE;
        ras_flush_r <= 1'b1;
        fetch_pc    <= new_pc;
        arch_pc     <= new_pc;
    endtask

    // =========================================================================
    task automatic enter_prefetch_abort(input logic [31:0] va,input logic [4:0] fs);
        cp15_ifar<=va;
        cp15_ifsr<={21'd0,fs[4],6'd0,fs[3:0]};
        spsr_abt<=pack_cpsr();
        abt_lr<=va+4;
        cpsr_mode<=MODE_ABT;
        cpsr_i<=1;
        cpsr_t<=0;
        cpsr_it<=0;
        flush_ooo_pipeline(32'h0000_000c);
    endtask
    // 6. Main 2-Wide Superscalar Out-of-Order Sequential Pipeline
    // =========================================================================
    wire ls_ooo_mode  = PERFORMANCE &&  OOO_RAM && !SMP && !cp15_sctlr[0] &&
                        !cp15_sctlr[2] && !cpsr_t && mem_state==MEM_IDLE;
    wire ls_fast_mode = PERFORMANCE && !OOO_RAM && !SMP && !cp15_sctlr[0] &&
                        !cp15_sctlr[2] && mem_state==MEM_IDLE;
    wire ls_enabled   = ls_ooo_mode || ls_fast_mode;
    // Only a non-faulting memory operation at the ROB head may reserve a word.
    // Verification can delay an eligible access without freezing other pipes.
`ifdef LEG_LSU_WAIT
    logic sim_wait;
    wire sim_access = ls_fast_mode ? ls_fast_want :
        (mem_state==MEM_IDLE && rob_count!=0 && rob[rob_head].busy &&
        !rob[rob_head].ready && !rob[rob_head].issued && rob[rob_head].rn_rdy &&
        rob[rob_head].rm_rdy && rob[rob_head].ra_rdy && rob[rob_head].flg_rdy &&
        (rob[rob_head].uop.uclass inside {UOP_LOAD,UOP_STORE}));
`endif
    // Speculative stores never leave the core before reaching the ROB head.
    // Unified OOO LSU works across OOO_RAM=1, zero-wait RAM, and SYNC_DMEM=1,
    // supporting pre/post-index mem_wb, register offsets, and SB-to-Load forwarding.
    localparam int MID_W = ULTRA ? 3 : 2;
    localparam int NM = ULTRA ? 8 : (PERFORMANCE ? 4 : 2);
    logic stalled_req;
    logic [MID_W-1:0] stalled_id;
    typedef struct packed {
        logic valid;
        logic hi;
        logic [RW-1:0] tag;
        logic [31:0] addr, data;
        logic [3:0] mask;
    } store_t;
    typedef struct packed {
        logic valid, sent, killed;
        logic [RW-1:0] tag;
        logic [31:0] addr, data;
        logic [3:0] mask;
    } miss_t;
    store_t sb[0:SB_ENTRIES-1];
    miss_t misses[0:NM-1];
    logic sb_push, sb_push2, sb_pop, ld_alloc, ld_forward, ld_complete;
    logic [SB_W-1:0] sb_slot, sb_slot2, sb_head_slot;
    logic [MID_W-1:0] free_id;
    logic mshr_blocked, sb_blocked, lsu_stopped;
    logic [31:0] rob_full, mshr_full, sb_full, iq_bank_full, lsu_stop_cycles;
    // Occupancy and scan-stop cycles can overlap. IQ counts denied first slots.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rob_full <= 0;
            mshr_full <= 0;
            sb_full <= 0;
            iq_bank_full <= 0;
            lsu_stop_cycles <= 0;
        end else if (PERFORMANCE) begin
            if (int'(rob_count)==DEPTH) rob_full <= rob_full+1;
            if (mshr_blocked) mshr_full <= mshr_full+1;
            if (sb_blocked) sb_full <= sb_full+1;
            if (fe_uop0.valid && !admit[0]) iq_bank_full <= iq_bank_full+1;
            if (lsu_stopped) lsu_stop_cycles <= lsu_stop_cycles+1;
        end
    end
    logic [RW-1:0] ls_st_tag, ls_ld_tag, return_tag;
    logic [31:0] ls_st_addr, forward_data;
    logic ls_owns_head;
    logic [3:0] forward_mask, store_mask;
    logic [31:0] merged_data, return_addr;
    always_comb begin : sb_commit_lookup
        logic h0_lo, h0_hi;
        logic [SB_W-1:0] h0_lo_slot, h0_hi_slot;
        h0_lo = 1'b0; h0_hi = 1'b0; h0_lo_slot = '0; h0_hi_slot = '0;
        sb_h0_hit  = 1'b0; sb_h0_more = 1'b0; sb_h0_slot = '0;
        sb_h1_hit  = 1'b0; sb_h1_slot = '0;
        sb_h2_hit  = 1'b0; sb_h2_slot = '0;
        sb_h3_hit  = 1'b0; sb_h3_slot = '0;
        if (ls_fast_mode || (PERFORMANCE && !OOO_RAM && !SMP)) begin
            for (int s = 0; s < SB_ENTRIES; s++) begin
                if (sb[s].valid && rob_count > 4'd0 && sb[s].tag == rob_head) begin
                    if (sb[s].hi) begin h0_hi = 1'b1; h0_hi_slot = SB_W'(s); end
                    else          begin h0_lo = 1'b1; h0_lo_slot = SB_W'(s); end
                end
                if (sb[s].valid && rob_count >= 4'd2 && sb[s].tag == head1_idx) begin
                    sb_h1_hit = 1'b1; sb_h1_slot = SB_W'(s);
                end
                if (ULTRA && sb[s].valid && rob_count >= 4'd3 && sb[s].tag == (rob_head + RW'(2))) begin
                    sb_h2_hit = 1'b1; sb_h2_slot = SB_W'(s);
                end
                if (ULTRA && sb[s].valid && rob_count >= 4'd4 && sb[s].tag == (rob_head + RW'(3))) begin
                    sb_h3_hit = 1'b1; sb_h3_slot = SB_W'(s);
                end
            end
            sb_h0_hit  = h0_lo || h0_hi;
            sb_h0_more = h0_lo && h0_hi;
            sb_h0_slot = h0_lo ? h0_lo_slot : h0_hi_slot;
        end
    end
    function automatic logic [3:0] lanes(input logic [1:0] size, offset);
        case(size)
            0: return 4'b0001 << offset;
            1: return 4'b0011 << offset;
            default: return 4'b1111;
        endcase
    endfunction
    function automatic logic [31:0] extract_load(input leg_uop_t u,
            input logic [31:0] word_in, input logic [1:0] offset);
        logic [31:0] v;
        v=word_in >> (offset*8);
        case(u.mem_size)
            0: return {{24{u.mem_signed && v[7]}},v[7:0]};
            1: return {{16{u.mem_signed && v[15]}},v[15:0]};
            default: return v;
        endcase
    endfunction
    function automatic logic [31:0] calc_ls_off(input leg_uop_t u, input logic [31:0] rm_v);
        if (u.use_imm) return u.imm32;
        case (u.sh_type)
            2'b00: return rm_v << u.sh_amt;
            2'b01: return rm_v >> u.sh_amt;
            2'b10: return $unsigned($signed(rm_v) >>> u.sh_amt);
            default: return (rm_v >> u.sh_amt) | (rm_v << (6'd32 - {1'b0, u.sh_amt}));
        endcase
    endfunction
    always_comb begin : select_mem
        localparam int MAX_PEND_ST = 8;
        logic stop, have_sb, have_sb2, have_id, ld_picked, wait_blk;
        logic [RW-1:0] age[4];
        logic [3:0] sb_fwd_mask;
        logic [SB_ENTRIES-1:0] occupied;
        logic [3:0]  pend_st_cnt;
        logic [29:0] pend_st_w0 [0:MAX_PEND_ST-1];
        logic        pend_st_is64 [0:MAX_PEND_ST-1];
        stop = !ls_enabled || ldr64_pending;
`ifdef LEG_LSU_WAIT
        wait_blk = ls_fast_mode && sim_wait;
`else
        wait_blk = 1'b0;
`endif
        have_sb=0; have_sb2=0; have_id=0; ld_picked=0; forward_mask=0; sb_fwd_mask=0; store_mask=0;
        pend_st_cnt = 4'd0;
        for(int p=0;p<MAX_PEND_ST;p++) begin pend_st_w0[p]=30'd0; pend_st_is64[p]=1'b0; end
        for(int b=0;b<4;b++) age[b]=0;
        merged_data=rd_rsp_data; return_addr=0;
        sb_push=0; sb_push2=0; sb_pop=0; ld_alloc=0; ld_forward=0; ls_owns_head=0;
        fast_ld_comb=0; fast_ld_fwd=0; fast_ld_sram=0; ls_fast_want=0;
        sb_slot='0; sb_slot2='0; sb_head_slot='0; free_id=0;
        ls_st_tag='0; ls_ld_tag='0; return_tag='0;
        ls_st_addr=0; ls_ld_addr=0; ls_st_wb=0; ls_ld_wb=0; forward_data=0;
        rd_valid=0; rd_id=0; rd_addr=0;
        rd_rsp_ready=rst_n && PERFORMANCE && OOO_RAM && !SMP && mem_state==MEM_IDLE;
        ld_complete=0;
        if (OOO_RAM) begin
            for(int m=0;m<NM;m++) begin
                if(!misses[m].valid) begin have_id=1; free_id=MID_W'(m); end
                if(misses[m].valid && !misses[m].sent &&
                   (!stalled_req || stalled_id==MID_W'(m))) begin
                    rd_valid=rst_n; rd_id=MID_W'(m); rd_addr={misses[m].addr[31:2],2'b0};
                end
                if(rd_rsp_ready && rd_rsp_valid && rd_rsp_id==MID_W'(m) &&
                   misses[m].valid && misses[m].sent && !misses[m].killed) begin
                    ld_complete=1; return_tag=misses[m].tag;
                    return_addr=misses[m].addr;
                    for(int b=0;b<4;b++) if(misses[m].mask[b])
                        merged_data[8*b+:8]=misses[m].data[8*b+:8];
                end
            end
        end
        for(int s=0;s<SB_ENTRIES;s++) begin
            occupied[s]=sb[s].valid;
            if(!sb[s].valid) begin
                if (!have_sb) begin have_sb=1; sb_slot=SB_W'(s); end
                else if (!have_sb2) begin have_sb2=1; sb_slot2=SB_W'(s); end
            end
        end
        for(int i=0;i<DEPTH;i++) begin
            logic [RW-1:0] t;
            logic [31:0] addr, addr_hi, off, wb_addr;
            logic match_sb, eligible, is_fp_ld64, is_fp_st64, is_any_ld, is_any_st;
            logic [SB_W-1:0] slot;
            leg_uop_t u;
            t=rob_head+RW'(i);
            u=rob[t].uop;
            is_fp_ld64 = ls_fast_mode && vfp_is_ldr64(u);
            is_fp_st64 = ls_fast_mode && vfp_is_str64(u);
            is_any_ld  = (u.uclass == UOP_LOAD)  || is_fp_ld64;
            is_any_st  = (u.uclass == UOP_STORE) || is_fp_st64;
            off=calc_ls_off(u, rob[t].rm_val);
            wb_addr=u.mem_add ? rob[t].rn_val+off : rob[t].rn_val-off;
            addr=(u.uclass == UOP_VFP || u.mem_pre) ? wb_addr : rob[t].rn_val;
            addr_hi=addr+32'd4;
            eligible=rob[t].rn_rdy && rob[t].rm_rdy && rob[t].flg_rdy &&
                u.cond==4'he && !u.mem_excl && !u.sh_by_reg && u.rd!=4'd15 &&
                !(u.mem_wb && u.rn==4'd15) &&
                ((is_fp_ld64 || is_fp_st64)
                    ? (addr[1:0]==2'b00 && addr[31:18]==RAM_BASE[31:18] && addr_hi[31:18]==RAM_BASE[31:18])
                    : ((u.mem_size==0 || (u.mem_size==1 && !addr[0]) || (u.mem_size==2 && addr[1:0]==0)) &&
                       addr[31:18]==RAM_BASE[31:18]));
            match_sb=0; slot='0;
            for(int s=0;s<SB_ENTRIES;s++) if(occupied[s] && sb[s].tag==t) begin
                match_sb=1; slot=SB_W'(s);
            end
            // Ineligible head access in fast mode still reports sim_access for wait-state tests
            if (ls_fast_mode && i==0 && rob_count!=0 && rob[t].busy && !rob[t].ready && !rob[t].issued &&
                rob[t].rn_rdy && rob[t].rm_rdy && rob[t].ra_rdy && rob[t].flg_rdy &&
                (u.uclass inside {UOP_LOAD, UOP_STORE}) && !eligible)
                ls_fast_want = 1'b1;
            // A completed fence or device access can still be waiting for retirement.
            if(i<int'(rob_count) && rob[t].busy &&
               (is_serializing(u) ||
                (vfp_is_ls(u) && !(is_fp_ld64 || is_fp_st64)) ||
                (!rob[t].ready && (is_any_ld || is_any_st) && !eligible))) stop=1;
            if(!stop && i<int'(rob_count) && rob[t].busy && !rob[t].ready) begin
                if(is_any_st) begin
                    if(!eligible) stop=1;
                    else if(!match_sb) begin
                        if (!rob[t].ra_rdy || (is_fp_st64 && !rob[t].ra2_rdy)) begin
                            // Address known, data pending: disambiguate non-aliasing younger loads in fast mode.
                            if (ls_fast_mode && int'(pend_st_cnt) < MAX_PEND_ST) begin
                                pend_st_w0[pend_st_cnt[2:0]]   = addr[31:2];
                                pend_st_is64[pend_st_cnt[2:0]] = is_fp_st64;
                                pend_st_cnt = pend_st_cnt + 4'd1;
                            end else begin
                                stop = 1;
                            end
                        end else if (!sb_push && (is_fp_st64 ? have_sb2 : have_sb)) begin
                            if (ls_fast_mode) ls_fast_want = 1'b1;
                            if (!wait_blk) begin
                                store_mask = is_fp_st64 ? 4'hF : lanes(u.mem_size,addr[1:0]);
                                sb_push=1; sb_push2=is_fp_st64;
                                ls_st_tag=t; ls_st_addr=addr; ls_st_wb=wb_addr;
                            end
                            if (i==0) ls_owns_head=1;
                            if (wait_blk) begin
                                stop = 1;
                            end else if (ls_fast_mode) begin
                                if (int'(pend_st_cnt) < MAX_PEND_ST) begin
                                    pend_st_w0[pend_st_cnt[2:0]]   = addr[31:2];
                                    pend_st_is64[pend_st_cnt[2:0]] = is_fp_st64;
                                    pend_st_cnt = pend_st_cnt + 4'd1;
                                end else begin
                                    stop = 1;
                                end
                            end
                        end else begin
                            // Second unbuffered store or full SB: disambiguate non-aliasing loads in fast mode.
                            if (ls_fast_mode && int'(pend_st_cnt) < MAX_PEND_ST) begin
                                pend_st_w0[pend_st_cnt[2:0]]   = addr[31:2];
                                pend_st_is64[pend_st_cnt[2:0]] = is_fp_st64;
                                pend_st_cnt = pend_st_cnt + 4'd1;
                            end else begin
                                stop = 1;
                            end
                        end
                    end else if(i==0 && ls_ooo_mode) begin
                        sb_head_slot=slot; sb_pop=!ld_complete;
                    end
                end else if(is_any_ld && !rob[t].issued && !ld_picked) begin
                    logic st_alias;
                    st_alias = 1'b0;
                    for (int p = 0; p < MAX_PEND_ST; p++) begin
                        if (p < int'(pend_st_cnt)) begin
                            if (addr[31:2] == pend_st_w0[p] ||
                                (pend_st_is64[p] && addr[31:2] == (pend_st_w0[p] + 30'd1)) ||
                                (is_fp_ld64 && (addr_hi[31:2] == pend_st_w0[p] ||
                                                (pend_st_is64[p] && addr_hi[31:2] == (pend_st_w0[p] + 30'd1)))))
                                st_alias = 1'b1;
                        end
                    end
                    if(!eligible || !rob[t].ra_rdy) stop=1;
                    else if(st_alias) begin
                        // Alias with an older unbuffered store: skip this load and keep scanning independent loads.
                    end
                    else if(sb_push && wb_renamable(rob[ls_st_tag].uop) && wb_renamable(u)) stop=1;
                    else begin
                        // 1. Oldest: in-flight committing write on dbus_req && dbus_we
                        if (dbus_req && dbus_we && dbus_paddr[31:2]==addr[31:2]) begin
                            for(int b=0;b<4;b++) if(dbus_be[b]) begin
                                forward_mask[b]=1;
                                forward_data[8*b+:8]=dbus_wdata[8*b+:8];
                            end
                        end
                        // 2. Middle: valid SB entries older than this load (youngest wins per byte)
                        for(int j=0;j<SB_ENTRIES;j++) if(occupied[j] && sb[j].addr[31:2]==addr[31:2] &&
                            (sb[j].tag-rob_head)<RW'(i)) begin
                            for(int b=0;b<4;b++) if(sb[j].mask[b] &&
                                (!sb_fwd_mask[b] || (sb[j].tag-rob_head)>age[b])) begin
                                age[b]=sb[j].tag-rob_head;
                                sb_fwd_mask[b]=1;
                                forward_mask[b]=1;
                                forward_data[8*b+:8]=sb[j].data[8*((b+4-int'(sb[j].addr[1:0]))%4)+:8];
                            end
                        end
                        // 3. Youngest: same-cycle sb_push older than this load
                        if (sb_push && ls_st_addr[31:2]==addr[31:2] && (ls_st_tag-rob_head)<RW'(i)) begin
                            for(int b=0;b<4;b++) if(store_mask[b] &&
                                (!sb_fwd_mask[b] || (ls_st_tag-rob_head)>age[b])) begin
                                age[b]=ls_st_tag-rob_head;
                                sb_fwd_mask[b]=1;
                                forward_mask[b]=1;
                                forward_data[8*b+:8]=rob[ls_st_tag].ra_val[8*((b+4-int'(ls_st_addr[1:0]))%4)+:8];
                            end
                        end
                        ls_ld_tag=t; ls_ld_addr=addr; ls_ld_wb=wb_addr; ld_picked=1;
                        if (ls_ooo_mode) begin
                            if((forward_mask & lanes(u.mem_size,addr[1:0]))==lanes(u.mem_size,addr[1:0]))
                                ld_forward=!ld_complete;
                            else ld_alloc=have_id;
                        end else begin
                            ls_fast_want = 1'b1;
                            if (!wait_blk) begin
                                if (!SYNC_DMEM) begin
                                    fast_ld_comb = 1'b1;
                                end else if (!is_fp_ld64 && (forward_mask & lanes(u.mem_size,addr[1:0]))==lanes(u.mem_size,addr[1:0]) && !sync_ld_pending) begin
                                    fast_ld_fwd = 1'b1;
                                end else begin
                                    fast_ld_sram = 1'b1;
                                end
                            end
                        end
                        if (i==0) ls_owns_head=1;
                        stop=1;
                    end
                end
            end
        end
        mshr_blocked = ls_ooo_mode && !have_id;
        sb_blocked = ls_enabled && !have_sb;
        lsu_stopped = ls_enabled && stop;
    end
    // A stalled transaction owns the bus, not the remaining miss slots.
    // A redirect marks its response killed but must not withdraw VALID.
    always_ff @(posedge clk) begin
        if (!rst_n) stalled_req <= 0;
        else begin
            stalled_req <= rd_valid && !rd_ready;
            if (rd_valid && !rd_ready) stalled_id <= rd_id;
        end
    end

    // Normal loads present an address at edge N and consume the SRAM output at N+1.
    // PTW and multi-register reads already have a registered request address.
    logic [31:0] load_pa;
    wire sync_request = SYNC_DMEM && rst_n && mem_state==MEM_IDLE &&
        rob_count!=0 && rob[rob_head].busy && !rob[rob_head].issued && !rob[rob_head].ready &&
        rob[rob_head].rn_rdy && rob[rob_head].rm_rdy && rob[rob_head].ra_rdy &&
        rob[rob_head].flg_rdy && !rob[rob_head].uop.illegal && !rob[rob_head].uop.quarantined &&
        eval_cond(rob[rob_head].uop.cond,rob[rob_head].flg_val) &&
        (rob[rob_head].uop.uclass==UOP_LOAD ||
         (rob[rob_head].uop.uclass==UOP_VFP && rob[rob_head].uop.vfp_op==VFP_LDR_32 && !rob[rob_head].uop.sub_op[3])) &&
        !ls_owns_head && !ld_complete && !sync_ld_pending && !ldr64_pending && !fast_ld_sram &&
        d_tlb_hit && !d_tlb_fault && !dbus_req
`ifdef LEG_LSU_WAIT
        && !sim_wait
`endif
        ;
    assign dbus_ren = fast_ld_sram || (ldr64_pending && !ldr64_sram_phase) || sync_request || (dbus_req && !dbus_we);
    assign coherent_en = SMP && cp15_sctlr[2];
    wire local_match = excl_armed && excl_paddr==d_tlb_pa[31:2] &&
                       excl_offset==d_tlb_pa[1:0] && excl_size==rob[rob_head].uop.mem_size;
    assign excl_word = d_tlb_pa[31:2];
    always_comb begin
        excl_op = 2'b00;
        if (SMP && rst_n && !hold_store && mem_state == MEM_IDLE && rob_count != 0 &&
            rob[rob_head].busy && !rob[rob_head].ready && !rob[rob_head].issued &&
            rob[rob_head].rn_rdy && rob[rob_head].rm_rdy && rob[rob_head].ra_rdy &&
            rob[rob_head].flg_rdy && !rob[rob_head].uop.illegal && !rob[rob_head].uop.quarantined &&
            eval_cond(rob[rob_head].uop.cond, rob[rob_head].flg_val) &&
            rob[rob_head].uop.mem_excl && d_tlb_hit && !d_tlb_fault) begin
            if (rob[rob_head].uop.uclass == UOP_LOAD) excl_op = 2'b01;
            if (rob[rob_head].uop.uclass == UOP_STORE)
                excl_op = local_match ? 2'b10 : 2'b11;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 15; i++) begin usr_r[i] <= 32'd0; rat_v[i] <= 1'b0; rat_tag[i] <= 3'd0; rat_hi[i] <= 1'b0; end
            for (int i = 8; i < 15; i++) fiq_r8_14[i] <= 32'd0;
            for (int i = 0; i < 32; i++) begin if (i<16) vfp_d[i] <= 64'd0; vrat_v[i] <= 1'b0; vrat_tag[i] <= 3'd0; vrat_hi[i] <= 1'b0; end
            for (int i=0; i<DEPTH; i++) rob[i] <= '0;
            for (int i=0; i<(1<<BW); i++) begin
                bp_btb_valid[i] <= 0;
                bp_btb_tag[i] <= '0;
                bp_btb_target[i] <= 0;
            end
            for (int bank=1;bank<=BP_BANKS;bank++) bank_hits[bank]<=0;
            branches<=0; redirects<=0; tagged_hits<=0;
            ras_push0 <= 1'b0; ras_push0_pc <= 32'd0; ras_push0_t <= 1'b0;
            ras_push1 <= 1'b0; ras_push1_pc <= 32'd0; ras_push1_t <= 1'b0;
            ras_pop0 <= 1'b0; ras_pop1 <= 1'b0; ras_flush_r <= 1'b0;
            arch_ras_push0 <= 1'b0; arch_ras_push0_pc <= 32'd0; arch_ras_push0_t <= 1'b0;
            arch_ras_pop0 <= 1'b0;
            arch_ras_push1 <= 1'b0; arch_ras_push1_pc <= 32'd0; arch_ras_push1_t <= 1'b0;
            dc_fill_en_r <= 1'b0; dc_fill_pa_r <= 32'd0; dc_fill_data_r <= 32'd0;
            for (int i = 0; i < 32; i++) bp_pht[i] <= 2'b10;
            bp_ghr         <= 5'd0;
            for(int m=0;m<NM;m++) misses[m] <= '0;
            for(int s=0;s<SB_ENTRIES;s++) sb[s] <= '0;
            sync_ld_pending <= 1'b0; sync_ld_tag <= '0;
            sync_ld_addr <= 32'd0; sync_ld_fwd_data <= 32'd0; sync_ld_fwd_mask <= 4'd0;
            lsu_fault_dfsr <= 32'd0;
            lsu_fault_dfar <= 32'd0;
            svc_sp <= 32'h0000_3F00; svc_lr <= 32'd0;
            mon_sp <= 32'h0000_3E00; mon_lr <= 32'd0;
            irq_sp <= 32'h0000_3D00; irq_lr <= 32'd0;
            abt_sp <= 32'h0000_3C00; abt_lr <= 32'd0;
            und_sp <= 32'h0000_3B00; und_lr <= 32'd0;
            arch_pc   <= RESET_PC;
            fetch_pc  <= RESET_PC;
            cpsr_nzcv <= 4'b0000; cpsr_q <= 1'b0; cpsr_it <= 8'h00;
            cpsr_a    <= 1'b1;
            cpsr_i    <= 1'b1;    cpsr_f <= 1'b1; cpsr_t  <= 1'b0;
            cpsr_mode <= MODE_SVC;
            spsr_fiq  <= 32'd0; spsr_irq <= 32'd0; spsr_svc <= 32'd0;
            spsr_mon  <= 32'd0; spsr_abt <= 32'd0; spsr_und <= 32'd0;
            fpscr_nzcv <= 4'b0000;
            fpscr_low <= 0;
            fpexc <= 32'h40000000;
            excl_offset <= 0;
            excl_size <= 0;
            multi_fp <= 0;
            multi_fp_ooo64 <= 0;
            multi_pair <= 0;
            multi_fp_left <= 0;
            multi_fp_reg <= 0;
            ldr64_pending <= 1'b0;
            ldr64_sram_phase <= 1'b0;
            fpdiv_busy <= 1'b0;
            fpdiv_dp <= 1'b0;
            fpdiv_rob_idx <= '0;
            excl_armed <= 1'b0; excl_paddr <= 30'd0;
            cp15_sctlr <= 32'd0; cp15_scr <= 32'd0; cp15_ttbr0 <= 32'd0; cp15_dacr <= 32'd0;
            cp15_dfsr  <= 32'd0; cp15_ifsr<= 32'd0; cp15_dfar  <= 32'd0; cp15_ifar <= 32'd0;
            cp15_contextidr <= 32'd0;
            pending_base <= 0;
        frat_v     <= 1'b0; frat_tag <= 3'd0;
            rob_head   <= 3'd0; rob_tail <= 3'd0; rob_count <= 4'd0;
            mul_vfp_s1.valid <= 0; mul_vfp_s2.valid <= 0;
            mem_state  <= MEM_IDLE;
            dbus_req   <= 1'b0; dbus_we <= 1'b0; dbus_be <= 4'b0000;
            dbus_paddr <= 32'd0; dbus_wdata <= 32'd0;
            perf_cycles       <= 32'd0;
            perf_instret      <= 32'd0;
            perf_dual_retires <= 32'd0;
            pf_uses<=0;
            perf_dispatch_packets <= 0; perf_quad_packets <= 0;
            steer <= 0;
            for(int q=0;q<4;q++) begin
                iq_valid[q]<='0;
                for(int l=0;l<IQ_SIZE;l++) iq_tag[q][l]<='0;
            end
            dispatched_width <= 0;
            issued_width <= 0;
            perf_ooo_execs    <= 32'd0;
            perf_bp_hits      <= 32'd0;
            perf_tlb_walks    <= 32'd0;
        end else if (hold_store) begin
            issued_width <= 0;
            dispatched_width <= 0;
            // Keep address, data, byte enables and ROB stable until accepted.
            perf_cycles <= perf_cycles + 1;
        end else begin
            logic       pipeline_flushed;
            logic [2:0] num_dispatched;
            logic [2:0] num_retired;

            // 5 Common Data Buses: CDB0 (ALU0), CDB1 (ALU1), CDB2 (MUL/VFP64), CDB3 (LSU/VLDR64), CDB4 (VDIV/VSQRT)
            logic        cdb0_v, cdb0_flg_v;
            logic [RW-1:0]  cdb0_tag;
            logic [31:0] cdb0_val;
            logic [3:0]  cdb0_flg;

            logic        cdb1_v, cdb1_flg_v;
            logic [RW-1:0]  cdb1_tag;
            logic [31:0] cdb1_val;
            logic [3:0]  cdb1_flg;

            logic        cdb2_v, cdb2_flg_v, cdb2_vfp_v;
            logic [RW-1:0]  cdb2_tag;
            logic [31:0] cdb2_val, cdb2_hi_val;
            logic [3:0]  cdb2_flg;

            logic        cdb3_v, cdb3_vfp_v;
            logic [RW-1:0]  cdb3_tag;
            logic [31:0] cdb3_val, cdb3_vfp_hi_val;
            logic        cdb3_hi_v;
            logic [RW-1:0]  cdb3_hi_tag;
            logic [31:0] cdb3_hi_val;

            logic        cdb4_vfp_v;
            logic [RW-1:0]  cdb4_tag;
            logic [31:0] cdb4_val, cdb4_hi_val;
            logic        head0_sb_pop, head1_sb_pop, head2_sb_pop, head3_sb_pop;

            perf_cycles      <= perf_cycles + 32'd1;
            dbus_req         <= 1'b0;
            dbus_we          <= 1'b0;
            arch_ras_push0 <= 1'b0; arch_ras_pop0 <= 1'b0; arch_ras_push1 <= 1'b0;
            ras_push0 <= 1'b0; ras_push1 <= 1'b0; ras_pop0 <= 1'b0; ras_pop1 <= 1'b0;
            ras_flush_r <= 1'b0;
            dc_fill_en_r <= 1'b0;
            pipeline_flushed = 1'b0;
            num_dispatched   = 2'd0;
            num_retired      = 2'd0;

            cdb0_v = 1'b0; cdb0_flg_v = 1'b0; cdb0_tag = fast0_idx; cdb0_val = 32'd0; cdb0_flg = 4'd0;
            cdb1_v = 1'b0; cdb1_flg_v = 1'b0; cdb1_tag = fast1_idx; cdb1_val = 32'd0; cdb1_flg = 4'd0;
            cdb2_v = 1'b0; cdb2_flg_v = 1'b0; cdb2_vfp_v = 1'b0; cdb2_tag = mul_vfp_s2.rob_idx;
            cdb2_val = 32'd0; cdb2_hi_val = 32'd0; cdb2_flg = 4'd0;
            cdb3_v = 1'b0; cdb3_vfp_v = 1'b0; cdb3_tag = rob_head; cdb3_val = 32'd0; cdb3_vfp_hi_val = 32'd0;
            cdb3_hi_v = 1'b0; cdb3_hi_tag = rob_head; cdb3_hi_val = 32'd0;
            cdb4_vfp_v = 1'b0; cdb4_tag = fpdiv_rob_idx; cdb4_val = 32'd0; cdb4_hi_val = 32'd0;
            head0_sb_pop = 1'b0; head1_sb_pop = 1'b0; head2_sb_pop = 1'b0; head3_sb_pop = 1'b0;

            // -----------------------------------------------------------------
            // Stage A: External Interrupts
            // -----------------------------------------------------------------
            if ((ext_fiq && !cpsr_f) && rob_count == 4'd0 && mem_state == MEM_IDLE) begin
                spsr_fiq <= pack_cpsr(); fiq_r8_14[14] <= arch_pc + 32'd4;
                cpsr_mode <= MODE_FIQ; cpsr_i <= 1'b1; cpsr_f <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                flush_ooo_pipeline(32'h0000_001C);
                pipeline_flushed = 1'b1;
            end else if ((ext_irq && !cpsr_i) && rob_count == 4'd0 && mem_state == MEM_IDLE) begin
                spsr_irq <= pack_cpsr(); irq_lr <= arch_pc + 32'd4;
                cpsr_mode <= MODE_IRQ; cpsr_i <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                flush_ooo_pipeline(32'h0000_0018);
                pipeline_flushed = 1'b1;
            end

            // -----------------------------------------------------------------
            // Count actual scheduler selections, including speculative work.
            issued_width <= pipeline_flushed ? 0 :
                3'(ld_alloc || ld_forward || fast_ld_comb || fast_ld_fwd || fast_ld_sram || sb_push) +
                3'(fast0_valid) + 3'(fast1_valid) + 3'(slow_sel_valid) + 3'(branch_valid) + 3'(narrow_v[0]) + 3'(narrow_v[1]);
            for (int j=0; j<2; j++) begin
                if (ULTRA && !pipeline_flushed && narrow_v[j]) begin
                    rob[narrow_idx[j]].issued <= 1;
                    rob[narrow_idx[j]].ready <= 1;
                    rob[narrow_idx[j]].cond_pass <= 1;
                    rob[narrow_idx[j]].res_lo <= narrow_val[j];
                end
            end
            if (!pipeline_flushed && branch_valid) begin
                logic pass_cond, taken;
                leg_uop_t br;
                br = rob[branch_idx].uop;
                pass_cond = eval_cond(br.cond,rob[branch_idx].flg_val);
                taken = pass_cond && (!br.cbz_check ||
                    ((rob[branch_idx].rn_val != 0) == br.cbz_nz));
                rob[branch_idx].issued <= 1;
                rob[branch_idx].ready <= 1;
                rob[branch_idx].cond_pass <= pass_cond;
                rob[branch_idx].is_ctrl_redirect <= taken;
                rob[branch_idx].target_t <= cpsr_t || (taken && br.sub_op == 1);
                rob[branch_idx].target_pc <= taken ?
                    ((br.pc + (cpsr_t ? 4 : 8) + br.imm32) &
                    ((br.sub_op == 1 || cpsr_t) ? 32'hffff_fffe : 32'hffff_fffc)) :
                    rob[branch_idx].seq_pc;
            end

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
                        if (rob[fast0_idx].uop.branch_link) begin
                            cdb0_v   = 1'b1;
                            cdb0_val = cpsr_t ? (rob[fast0_idx].seq_pc | 32'd1) : rob[fast0_idx].seq_pc;
                        end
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
                        if (rob[fast0_idx].uop.branch_link) begin
                            cdb0_v   = 1'b1;
                            cdb0_val = cpsr_t ? (rob[fast0_idx].seq_pc | 32'd1) : rob[fast0_idx].seq_pc;
                        end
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
            // Stage B1: Fast Integer Pipe 1 (CDB1 - Concurrent 2nd Integer Pipe!)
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
            // Stage C: 3-Cycle Pipelined MUL / FP32+FP64 VFPv3-D16 (CDB2)
            //          + Decoupled Radix-16 VDIV/VSQRT (CDB4)
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                if (slow_wb.valid) begin
                    rob[slow_wb.rob_idx].ready          <= 1'b1;
                    rob[slow_wb.rob_idx].cond_pass      <= slow_wb.cond_pass;
                    rob[slow_wb.rob_idx].res_lo         <= slow_wb.res_lo;
                    rob[slow_wb.rob_idx].res_hi         <= slow_wb.res_hi;
                    rob[slow_wb.rob_idx].res_q          <= slow_wb.res_q;
                    rob[slow_wb.rob_idx].res_nzcv       <= slow_wb.res_nzcv;
                    rob[slow_wb.rob_idx].vfp_wr         <= slow_wb.vfp_wr;
                    rob[slow_wb.rob_idx].vfp_wr64       <= slow_wb.vfp_wr64;
                    rob[slow_wb.rob_idx].res_fpscr_nzcv <= slow_wb.res_fpscr;
                    rob[slow_wb.rob_idx].fp_exc <= slow_wb.cond_pass ? slow_wb.fp_exc : 5'd0;
                    rob[slow_wb.rob_idx].fpscr_wr       <= slow_wb.fpscr_wr;

                    cdb2_v      = slow_wb.uop.rd_write;
                    cdb2_val    = slow_wb.res_lo;
                    cdb2_hi_val = slow_wb.res_hi;
                    cdb2_flg_v  = slow_wb.uop.set_flags;
                    cdb2_flg    = slow_wb.res_nzcv;
                    cdb2_vfp_v  = slow_wb.vfp_wr || slow_wb.vfp_wr64;
                end

                mul_vfp_s2.valid <= mul_vfp_s1.valid;
                if (mul_vfp_s1.valid) begin
                    logic edp;
                    leg_fp::op_t efn, mul_op;
                    leg_fp::number_t fx, fy;
                    leg_fp::result_t fp_product;
                    edp    = (mul_vfp_s1.uop.uclass == FP_EXT) && mul_vfp_s1.uop.sysm[5];
                    efn    = leg_fp::op_t'(mul_vfp_s1.uop.sysm[4:0]);
                    mul_op = (mul_vfp_s1.uop.uclass == FP_EXT && efn == leg_fp::NMUL) ? leg_fp::NMUL : leg_fp::MUL;
                    fx     = leg_fp::unpack_fp(src_a, edp, fpscr_low[24]);
                    fy     = leg_fp::unpack_fp(src_b, edp, fpscr_low[24]);
                    fp_product = leg_fp::arithmetic(mul_op, edp, fpscr_low[25], fpscr_low[24],
                        fpscr_low[23:22], fx, fy, fx.m * fy.m);
                    mul_vfp_s2 <= mul_vfp_s1;
                    acc_low_q  <= acc_low;
                    acc_high_q <= src_c[31:0];
                    add_a      <= src_a;
                    add_b      <= src_b;
                    if (mul_vfp_s1.uop.uclass == UOP_VFP) begin
                        case (mul_vfp_s1.uop.vfp_op)
                            VFP_MLA_F32, VFP_MLS_F32: begin
                                add_a <= src_c;
                                add_b <= {32'd0, fp_product.bits[31:0]};
                                mul_vfp_s2.fp_exc <= fp_product.flags;
                            end
                            VFP_MUL_F32: begin
                                mul_vfp_s2.res_lo <= fp_product.bits[31:0];
                                mul_vfp_s2.fp_exc <= fp_product.flags;
                            end
                            default: ;
                        endcase
                    end else if (mul_vfp_s1.uop.uclass == FP_EXT) begin
                        if (!mul_vfp_s1.uop.sysm[7]) begin
                            case (efn)
                                leg_fp::MLA, leg_fp::MLS, leg_fp::NMLA, leg_fp::NMLS: begin
                                    logic [63:0] acc_v;
                                    acc_v = src_c;
                                    if (efn inside {leg_fp::NMLA, leg_fp::NMLS})
                                        acc_v[edp ? 63 : 31] = ~acc_v[edp ? 63 : 31];
                                    add_a <= acc_v;
                                    add_b <= fp_product.bits;
                                    mul_vfp_s2.fp_exc <= fp_product.flags;
                                end
                                leg_fp::MUL, leg_fp::NMUL: begin
                                    mul_vfp_s2.res_lo <= fp_product.bits[31:0];
                                    mul_vfp_s2.res_hi <= fp_product.bits[63:32];
                                    mul_vfp_s2.fp_exc <= fp_product.flags;
                                end
                                default: ;
                            endcase
                        end
                    end else begin
                        mul_vfp_s2.res_lo <= slow_mul_res;
                        mul_vfp_s2.res_hi <= slow_mul_hi;
                    end
                end

                mul_vfp_s1.valid <= slow_sel_valid;
                if (slow_sel_valid) begin
                    rob_entry_t e;
                    logic scpass;
                    e = rob[slow_sel_idx];
                    scpass = eval_cond(e.uop.cond, e.flg_val);
                    rob[slow_sel_idx].issued <= 1'b1;
                    mul_vfp_s1.rob_idx <= slow_sel_idx;
                    mul_vfp_s1.uop <= e.uop;
                    mul_vfp_s1.cond_pass <= scpass;
                    mul_vfp_s1.vfp_wr <= scpass && (
                        (e.uop.uclass == UOP_VFP &&
                         (e.uop.vfp_op inside {VFP_ADD_F32, VFP_SUB_F32, VFP_MUL_F32, VFP_MLA_F32,
                                               VFP_MLS_F32, VFP_ABS, VFP_MOV_G2S, VFP_MOV_S2S})) ||
                        (fp_ext_pipelined(e.uop) && !e.uop.sub_op[2]));
                    mul_vfp_s1.vfp_wr64 <= scpass && fp_ext_pipelined(e.uop) && e.uop.sub_op[2];
                    mul_vfp_s1.fpscr_wr <= scpass && e.uop.uclass == UOP_VFP &&
                        (e.uop.vfp_op inside {VFP_CMP_F32, VFP_CMPZ_F32});
                    mul_vfp_s1.fp_exc <= 5'd0;
                    mul_vfp_s1.res_nzcv <= e.flg_val;
                    mul_vfp_s1.res_q <= 1'b0;
                    if (fp_ext_pipelined(e.uop)) begin
                        logic [7:0]  fimm;
                        logic        edp;
                        logic [63:0] ea, eb, ec, ev;
                        fimm = {e.uop.imm32[19:16], e.uop.imm32[3:0]};
                        edp  = e.uop.sysm[5];
                        ea   = edp ? {e.vn2_val, e.vn_val} : {32'd0, e.vn_val};
                        eb   = e.uop.sub_op[1] ? {e.rm2_val, e.rm_val} : {32'd0, e.rm_val};
                        ec   = e.uop.sub_op[2] ? {e.ra2_val, e.ra_val} : {32'd0, e.ra_val};
                        src_a <= ea;
                        src_b <= eb;
                        src_c <= ec;
                        if (e.uop.sysm[7]) begin
                            ev = edp ? {fimm[7], ~fimm[6], {8{fimm[6]}}, fimm[5:0], 48'd0}
                                     : {32'd0, fimm[7], ~fimm[6], {5{fimm[6]}}, fimm[5:0], 19'd0};
                        end else begin
                            ev = eb;
                            if (leg_fp::op_t'(e.uop.sysm[4:0]) == leg_fp::ABS) ev[edp ? 63 : 31] = 1'b0;
                            if (leg_fp::op_t'(e.uop.sysm[4:0]) == leg_fp::NEG) ev[edp ? 63 : 31] = ~ev[edp ? 63 : 31];
                        end
                        mul_vfp_s1.res_lo <= ev[31:0];
                        mul_vfp_s1.res_hi <= ev[63:32];
                    end else begin
                        src_a <= {32'd0, (e.uop.uclass == UOP_VFP ? e.vn_val : e.rn_val)};
                        src_b <= {32'd0, e.rm_val};
                        src_c <= {32'd0, e.ra_val};
                        acc_low <= read_banked_gpr(e.uop.rd, cpsr_mode, cpsr_t, e.uop.pc);
                        mul_vfp_s1.res_hi <= 32'd0;
                        case (e.uop.vfp_op)
                            VFP_ABS: mul_vfp_s1.res_lo <= {1'b0, e.rm_val[30:0]};
                            VFP_MOV_G2S: mul_vfp_s1.res_lo <= e.rn_val;
                            VFP_MOV_S2G: mul_vfp_s1.res_lo <= e.vn_val;
                            VFP_MRS: begin
                                mul_vfp_s1.res_lo <= e.uop.sub_op == 8 ? fpexc : {fpscr_nzcv, fpscr_low};
                                if (scpass) mul_vfp_s1.res_nzcv <= fpscr_nzcv;
                            end
                            default: mul_vfp_s1.res_lo <= e.rm_val;
                        endcase
                    end
                end

                // Decoupled Radix-16 VDIV/VSQRT Launch & CDB4 Completion
                if (fpdiv_start) begin
                    rob[fpdiv_sel_idx].issued <= 1'b1;
                    fpdiv_busy    <= 1'b1;
                    fpdiv_dp      <= rob[fpdiv_sel_idx].uop.sub_op[2];
                    fpdiv_rob_idx <= fpdiv_sel_idx;
                end
                if (fpdiv_busy && fp_done) begin
                    rob[fpdiv_rob_idx].ready     <= 1'b1;
                    rob[fpdiv_rob_idx].cond_pass <= 1'b1;
                    rob[fpdiv_rob_idx].res_lo    <= fp_result[31:0];
                    rob[fpdiv_rob_idx].res_hi    <= fp_result[63:32];
                    rob[fpdiv_rob_idx].vfp_wr    <= !fpdiv_dp;
                    rob[fpdiv_rob_idx].vfp_wr64  <= fpdiv_dp;
                    rob[fpdiv_rob_idx].fp_exc    <= fp_status[4:0];
                    cdb4_vfp_v  = 1'b1;
                    cdb4_tag    = fpdiv_rob_idx;
                    cdb4_val    = fp_result[31:0];
                    cdb4_hi_val = fp_result[63:32];
                    fpdiv_busy  <= 1'b0;
                end
            end

            // -----------------------------------------------------------------
            // Stage D: Zero-Wait Single-Cycle LSU + 2-Level VMSAv7 PTW (CDB3)
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                case (mem_state)
                    MEM_IDLE: begin
                        if (if_tlb_fault && rob_count == 0) begin
                            enter_prefetch_abort(fetch_pc,if_fs);
                            pipeline_flushed=1;
                        end else if (cp15_sctlr[0] && !if_tlb_hit && rob_count == 4'd0) begin
                            ptw_for_ifetch <= 1'b1;
                            ptw_va         <= fetch_pc;
                            dbus_req       <= 1'b1;
                            dbus_we        <= 1'b0;
                            dbus_paddr     <= {cp15_ttbr0[31:14], fetch_pc[31:20], 2'b00};
                            perf_tlb_walks <= perf_tlb_walks + 32'd1;
                            mem_state      <= MEM_PTW_L1;
                        end

                        if (rob_count > 4'd0 && rob[rob_head].busy && !rob[rob_head].ready && !rob[rob_head].issued &&
                            rob[rob_head].rn_rdy && rob[rob_head].rm_rdy && rob[rob_head].ra_rdy &&
                            (!vfp_is_str64(rob[rob_head].uop) || rob[rob_head].ra2_rdy) &&
                            rob[rob_head].flg_rdy &&
                            !(cp15_sctlr[0] && !if_tlb_hit && rob_count == 4'd0)) begin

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
                            end else if (hu.uclass == UOP_LOAD || hu.uclass == UOP_STORE ||
                                        (hu.uclass == UOP_VFP && (hu.vfp_op inside {VFP_LDR_32, VFP_STR_32}))) begin
`ifdef LEG_LSU_WAIT
                                if (sim_wait && !sb_pop) begin
                                    // Hold only the head access until the model accepts it.
                                end else
`endif
                                if (ls_owns_head || ld_complete || sync_ld_pending || ldr64_pending || fast_ld_comb || fast_ld_fwd || fast_ld_sram ||
                                    (SYNC_DMEM && dbus_req && !head_is_store)) begin
                                    // Shared CDB3 gives priority to returning reads.
                                end else if (!d_tlb_hit) begin
                                    ptw_for_ifetch <= 1'b0;
                                    ptw_va         <= head_ls_va;
                                    dbus_req       <= 1'b1;
                                    dbus_we        <= 1'b0;
                                    dbus_paddr     <= {cp15_ttbr0[31:14], head_ls_va[31:20], 2'b00};
                                    perf_tlb_walks <= perf_tlb_walks + 32'd1;
                                    mem_state      <= MEM_PTW_L1;
                                end else if (d_tlb_fault) begin
                                    rob[rob_head].issued <= 1'b1;
                                    rob[rob_head].ready  <= 1'b1;
                                    rob[rob_head].fault  <= 1'b1;
                                    lsu_fault_dfsr       <= {20'd0, head_is_store, 2'b00, d_tlb_fs[4], d_tlb_dom, d_tlb_fs[3:0]};
                                    lsu_fault_dfar       <= head_ls_va;
                                end else if (vfp_is_ls64(hu)) begin
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    multi_mask              <= 16'd0;
                                    multi_is_load           <= vfp_is_ldr64(hu);
                                    multi_do_wb             <= 1'b0;
                                    multi_pair              <= 1'b0;
                                    multi_fp                <= 1'b1;
                                    multi_fp_ooo64          <= 1'b1;
                                    multi_fp_reg            <= hu.vfp_vd;
                                    multi_fp_left           <= 6'd2;
                                    multi_va                <= head_ls_va;
                                    mem_state               <= MEM_MULTI_RUN;
                                end else begin
                                    rob[rob_head].issued    <= 1'b1;
                                    rob[rob_head].cond_pass <= 1'b1;
                                    issued_width <= 3'd1 + 3'(fast0_valid) + 3'(fast1_valid)
                                                    + 3'(slow_sel_valid) + 3'(branch_valid) + 3'(narrow_v[0]) + 3'(narrow_v[1]);
                                    rob[rob_head].ready     <= 1'b1; // Single-cycle 0-wait completion!

                                    if (hu.mem_wb && hu.uclass!=UOP_VFP) begin
                                        rob[rob_head].res_hi <= head_ls_wb;
                                        rob[rob_head].wb_rdy <= 1'b1;
                                        if (wb_renamable(hu)) begin
                                            cdb3_hi_v   = 1'b1;
                                            cdb3_hi_tag = rob_head;
                                            cdb3_hi_val = head_ls_wb;
                                        end
                                    end
                                    if (head_is_store) begin
                                        logic [31:0] wval;
                                        wval = sb_pop ? sb[sb_head_slot].data : rob[rob_head].ra_val;
                                        if (hu.mem_excl) begin
                                            excl_armed <= 1'b0;
                                            if (local_match && (!SMP || strex_ok)) begin
                                                rob[rob_head].res_lo <= 32'd0;
                                                cdb3_v = 1'b1; cdb3_val = 32'd0;
                                                excl_armed <= 1'b0;
                                                dbus_req <= 1; dbus_we <= 1;
                                                dbus_be <= lanes(hu.mem_size,d_tlb_pa[1:0]);
                                                dbus_paddr <= {d_tlb_pa[31:2],2'b00};
                                                case (hu.mem_size)
                                                    0: dbus_wdata <= {4{wval[7:0]}};
                                                    1: dbus_wdata <= {2{wval[15:0]}};
                                                    default: dbus_wdata <= wval;
                                                endcase
                                            end else begin
                                                rob[rob_head].res_lo <= 32'd1;
                                                cdb3_v = 1'b1; cdb3_val = 32'd1;
                                            end
                                        end else begin
                                            dbus_req   <= 1'b1; dbus_we <= 1'b1;
                                            dbus_paddr <= {d_tlb_pa[31:2], 2'b00};
                                            case (hu.mem_size)
                                                2'b00: begin dbus_be <= (4'b0001 << d_tlb_pa[1:0]); dbus_wdata <= {4{wval[7:0]}}; end
                                                2'b01: begin dbus_be <= d_tlb_pa[1] ? 4'b1100 : 4'b0011; dbus_wdata <= {2{wval[15:0]}}; end
                                                default: begin
                                                    dbus_be    <= 4'b1111;
                                                    dbus_wdata <= wval;
                                                end
                                            endcase
                                        end
                                    end else if (SYNC_DMEM) begin
                                        rob[rob_head].ready <= 0;
                                        load_pa <= d_tlb_pa;
                                        mem_state <= LOAD_RETURN;
                                        if (hu.mem_excl) begin
                                            excl_armed <= 1;
                                            excl_paddr <= d_tlb_pa[31:2];
                                            excl_offset <= d_tlb_pa[1:0];
                                            excl_size <= hu.mem_size;
                                        end
                                    end else begin
                                        // Zero-Wait Single-Cycle Load (L1/L2/L3 Cache or Combinational dbus_rpaddr!)
                                        logic [31:0] raw_w, rval;
                                        logic [7:0]  rb;
                                        logic [15:0] rh;
                                        if (hu.mem_excl) begin
                                            excl_armed <= 1'b1;
                                            excl_paddr <= d_tlb_pa[31:2];
                                            excl_offset <= d_tlb_pa[1:0];
                                            excl_size <= hu.mem_size;
                                        end
                                        if (cp15_sctlr[2] && (!SMP || (d_tlb_pa[31:28] == 4'h2 && !hu.mem_excl &&
                                            !scu_inv_all && !(snoop_valid && snoop_paddr == d_tlb_pa[31:2]))) && dc_hit)
                                            raw_w = dc_rdata;
                                        else begin
                                            raw_w = dbus_rdata;
                                            if (dbus_req && dbus_we && dbus_paddr[31:2] == d_tlb_pa[31:2]) begin
                                                for (int b = 0; b < 4; b++)
                                                    if (dbus_be[b]) raw_w[8*b +: 8] = dbus_wdata[8*b +: 8];
                                            end
                                            if (cp15_sctlr[2] && (!SMP || d_tlb_pa[31:28] == 4'h2) && hu.mem_size == 2'b10) begin
                                                dc_fill_en_r   <= 1'b1;
                                                dc_fill_pa_r   <= {d_tlb_pa[31:2], 2'b00};
                                                dc_fill_data_r <= dbus_rdata;
                                            end
                                        end
                                        rb = (raw_w >> (d_tlb_pa[1:0] * 8)) & 8'hFF;
                                        rh = d_tlb_pa[1] ? raw_w[31:16] : raw_w[15:0];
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
                                end
                            end else if (fp_ext_serial(hu)) begin
                                if (fp_start_serial) begin
                                    rob[rob_head].issued <= 1;
                                    rob[rob_head].cond_pass <= 1;
                                    mem_state <= FP_RUN;
                                end
                            end else if (hu.uclass == UOP_DIV) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                mem_state               <= DIV_RUN;
                            end else if (hu.uclass inside {UOP_MULTI_MEM,UOP_DUAL_MEM}) begin
                                logic [4:0] nregs;
                                nregs                   = popcount16(hu.reglist);
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                                multi_mask              <= hu.reglist;
                                multi_is_load           <= hu.sub_op[0];
                                multi_do_wb             <= hu.mem_wb;
                                multi_pair <= hu.uclass==UOP_DUAL_MEM;
                                multi_fp <= hu.sub_op[2];
                                multi_fp_ooo64 <= 1'b0;
                                multi_fp_reg <= hu.vfp_vd;
                                multi_fp_left <= hu.sub_op[3] ? 6'd2 : hu.imm32[7:2];
                                if (hu.uclass==UOP_DUAL_MEM) begin
                                    multi_mask <= 16'h3;
                                    multi_va <= head_ls_va;
                                    multi_wb_val <= head_ls_wb;
                                end else if (hu.sub_op[2]) begin
                                    multi_va <= hu.sub_op[3] ? head_ls_va : (hu.mem_add ? rob[rob_head].rn_val : head_ls_wb);
                                    multi_wb_val <= head_ls_wb;
                                end else if (hu.mem_add) begin
                                    multi_va     <= rob[rob_head].rn_val + (hu.mem_pre ? 32'd4 : 32'd0);
                                    multi_wb_val <= rob[rob_head].rn_val + {25'd0, nregs, 2'b00};
                                end else begin
                                    multi_va     <= rob[rob_head].rn_val - {25'd0, nregs, 2'b00} + (hu.mem_pre ? 32'd0 : 32'd4);
                                    multi_wb_val <= rob[rob_head].rn_val - {25'd0, nregs, 2'b00};
                                end
                                mem_state <= MEM_MULTI_RUN;
                            end else if (is_serializing(hu) && hu.uclass!=UOP_VFP && hu.uclass!=UOP_MULL) begin
                                rob[rob_head].issued    <= 1'b1;
                                rob[rob_head].ready     <= 1'b1;
                                rob[rob_head].cond_pass <= 1'b1;
                            end
                        end
                    end

                    LOAD_RETURN: begin
                        cdb3_val = extract_load(rob[rob_head].uop,dbus_rdata,load_pa[1:0]);
                        cdb3_vfp_v = rob[rob_head].uop.uclass==UOP_VFP;
                        cdb3_v = !cdb3_vfp_v;
                        rob[rob_head].ready <= 1;
                        rob[rob_head].res_lo <= cdb3_val;
                        rob[rob_head].vfp_wr <= cdb3_vfp_v;
                        mem_state <= MEM_IDLE;
                    end
                    FP_RUN: if (fp_done) begin
                        rob[rob_head].res_lo <= fp_result[31:0];
                        rob[rob_head].res_hi <= fp_result[63:32];
                        fp_status_q <= fp_status;
                        rob[rob_head].ready <= 1;
                        mem_state <= MEM_IDLE;
                    end
                    DIV_RUN: begin
                        if (div_done) begin
                            cdb3_v               = 1'b1;
                            cdb3_val             = div_quot_out;
                            rob[rob_head].res_lo <= div_quot_out;
                            rob[rob_head].ready  <= 1'b1;
                            mem_state            <= MEM_IDLE;
                        end
                    end
                    MEM_PTW_L1: if (!SYNC_DMEM || !dbus_req) begin
                        if (dbus_rdata[1:0] == 2'b00) begin
                            if (ptw_for_ifetch) begin
                                enter_prefetch_abort(ptw_va,5'd5);
                                pipeline_flushed=1;
                            end else begin
                                rob[rob_head].issued <= 1'b1;
                                rob[rob_head].ready  <= 1'b1;
                                rob[rob_head].fault  <= 1'b1;
                                lsu_fault_dfsr       <= {20'd0, head_is_store, 6'd0, 5'b00101};
                                lsu_fault_dfar       <= ptw_va;
                            end
                            mem_state <= MEM_IDLE;
                        end else if (dbus_rdata[1:0] == 2'b10) begin
                            mem_state <= MEM_IDLE;
                        end else if (dbus_rdata[1:0] == 2'b01) begin
                            ptw_l1_domain <= dbus_rdata[8:5];
                            dbus_req      <= 1'b1;
                            dbus_we       <= 1'b0;
                            dbus_paddr    <= {dbus_rdata[31:10], ptw_va[19:12], 2'b00};
                            mem_state     <= MEM_PTW_L2;
                        end else begin
                            mem_state <= MEM_IDLE;
                        end
                    end

                    MEM_PTW_L2: if (!SYNC_DMEM || !dbus_req) begin
                        if (dbus_rdata[1:0] == 2'b00) begin
                            if (ptw_for_ifetch) begin
                                enter_prefetch_abort(ptw_va,5'd7);
                                pipeline_flushed=1;
                            end else begin
                                rob[rob_head].issued <= 1'b1;
                                rob[rob_head].ready  <= 1'b1;
                                rob[rob_head].fault  <= 1'b1;
                                lsu_fault_dfsr       <= {20'd0, head_is_store, 3'd0, ptw_l1_domain, 4'b0111};
                                lsu_fault_dfar       <= ptw_va;
                            end
                        end else begin
                            // Refilled combinationally into u_tlb on this edge
                        end
                        mem_state <= MEM_IDLE;
                    end

                    MEM_MULTI_RUN: begin
                        if (multi_fp ? multi_fp_left==0 : multi_mask==0) begin
                            if (multi_do_wb)
                                write_arch_gpr(rob[rob_head].uop.rn, cpsr_mode, multi_wb_val);
                            rob[rob_head].ready <= 1'b1;
                            multi_fp_ooo64      <= 1'b0;
                            mem_state           <= MEM_IDLE;
                        end else begin
                            logic [3:0]  r;
                            logic [31:0] m_pa;
                            r    = multi_pair ? (multi_mask[0] ? rob[rob_head].uop.rd : rob[rob_head].uop.ra)
                                              : lowest_bit16(multi_mask);
                            m_pa = d_tlb_pa;
                            if (multi_fp) multi_fp_left <= multi_fp_left-1;
                            multi_mask <= multi_pair ? (multi_mask << 1) & 16'h2 : multi_mask & ~(16'd1 << r);
                            multi_va   <= multi_va + 32'd4;
                            if (multi_is_load) begin
                                if (!multi_fp && !multi_pair && multi_do_wb && multi_mask == (16'd1 << r) && rob[rob_head].uop.rn != r) begin
                                    write_arch_gpr(rob[rob_head].uop.rn, cpsr_mode, multi_wb_val);
                                    multi_do_wb <= 1'b0;
                                end
                                multi_cur_reg <= r;
                                dbus_req      <= 1'b1;
                                dbus_we       <= 1'b0;
                                dbus_paddr    <= {m_pa[31:2], 2'b00};
                                mem_state     <= MEM_MULTI_W;
                            end else begin
                                dbus_req            <= 1'b1;
                                dbus_we             <= 1'b1;
                                dbus_be             <= 4'b1111;
                                dbus_paddr          <= {m_pa[31:2], 2'b00};
                                if (multi_fp) multi_fp_reg <= multi_fp_reg+1;
                                dbus_wdata          <= multi_fp_ooo64 ? ((multi_fp_left == 6'd2) ? rob[rob_head].ra_val : rob[rob_head].ra2_val)
                                                       : (multi_fp ? vfp_s[multi_fp_reg] : read_banked_gpr(r, cpsr_mode, cpsr_t, rob[rob_head].uop.pc));
                            end
                        end
                    end

                    MEM_MULTI_W: if (!SYNC_DMEM || !dbus_req) begin
                        if (multi_fp_ooo64) begin
                            if (multi_fp_left != 6'd0) begin
                                rob[rob_head].res_lo <= dbus_rdata;
                                mem_state            <= MEM_MULTI_RUN;
                            end else begin
                                rob[rob_head].res_hi   <= dbus_rdata;
                                rob[rob_head].vfp_wr64 <= 1'b1;
                                rob[rob_head].ready    <= 1'b1;
                                multi_fp_ooo64         <= 1'b0;
                                mem_state              <= MEM_IDLE;
                                cdb3_vfp_v      = 1'b1;
                                cdb3_tag        = rob_head;
                                cdb3_val        = rob[rob_head].res_lo;
                                cdb3_vfp_hi_val = dbus_rdata;
                            end
                        end else if (multi_fp) begin
                            vfp_d[multi_fp_reg[4:1]][32*multi_fp_reg[0]+:32] <= dbus_rdata;
                            multi_fp_reg <= multi_fp_reg+1;
                            mem_state <= MEM_MULTI_RUN;
                        end else if (multi_cur_reg == 4'd15) begin
                            rob[rob_head].is_ctrl_redirect <= 1'b1;
                            rob[rob_head].target_t         <= dbus_rdata[0];
                            rob[rob_head].target_pc        <= dbus_rdata[0] ? {dbus_rdata[31:1], 1'b0} : {dbus_rdata[31:2], 2'b00};
                            rob[rob_head].ready            <= 1'b1;
                            mem_state                      <= MEM_IDLE;
                        end else begin
                            write_arch_gpr(multi_cur_reg, cpsr_mode, dbus_rdata);
                            mem_state <= MEM_MULTI_RUN;
                        end
                    end

                    default: mem_state <= MEM_IDLE;
                endcase
            end

            // -----------------------------------------------------------------
            // Stage E: 4-Bus Common Data Bus (CDB0..CDB3 + CDB3_HI) Snooping Across ROB
            // -----------------------------------------------------------------
            if (!pipeline_flushed) begin
                // 1. OOO_RAM completion or forward
                if (ld_complete || ld_forward) begin
                    cdb3_v=1;
                    cdb3_tag=ld_complete ? return_tag : ls_ld_tag;
                    cdb3_val=extract_load(rob[cdb3_tag].uop,ld_complete ? merged_data : forward_data,
                                         ld_complete ? return_addr[1:0] : ls_ld_addr[1:0]);
                    rob[cdb3_tag].issued <= 1;
                    rob[cdb3_tag].ready <= 1;
                    rob[cdb3_tag].cond_pass <= 1;
                    rob[cdb3_tag].res_lo <= cdb3_val;
                end
                // 2a. Speculative 64-bit VLDR.64 second beat (zero-wait and SYNC_DMEM)
                if (ldr64_pending) begin
                    logic [31:0] hi_fwd_data, sw_word;
                    logic [3:0]  hi_fwd_mask, hi_sb_mask;
                    logic [RW-1:0] hi_age[4], l64_age;
                    hi_fwd_mask = 4'd0; hi_sb_mask = 4'd0; hi_fwd_data = 32'd0;
                    for (int b = 0; b < 4; b++) hi_age[b] = '0;
                    l64_age = ldr64_tag - rob_head;
                    if (dbus_req && dbus_we && dbus_paddr[31:2] == ldr64_va_hi[31:2]) begin
                        for (int b = 0; b < 4; b++) if (dbus_be[b]) begin
                            hi_fwd_mask[b] = 1'b1;
                            hi_fwd_data[8*b +: 8] = dbus_wdata[8*b +: 8];
                        end
                    end
                    for (int j = 0; j < SB_ENTRIES; j++) if (sb[j].valid && sb[j].addr[31:2] == ldr64_va_hi[31:2] &&
                        (sb[j].tag - rob_head) < l64_age) begin
                        for (int b = 0; b < 4; b++) if (sb[j].mask[b] &&
                            (!hi_sb_mask[b] || (sb[j].tag - rob_head) > hi_age[b])) begin
                            hi_age[b] = sb[j].tag - rob_head;
                            hi_sb_mask[b] = 1'b1;
                            hi_fwd_mask[b] = 1'b1;
                            hi_fwd_data[8*b +: 8] = sb[j].data[8*((b + 4 - int'(sb[j].addr[1:0])) % 4) +: 8];
                        end
                    end
                    if (!SYNC_DMEM) begin
                        sw_word = dbus_rdata;
                        for (int b = 0; b < 4; b++)
                            if (hi_fwd_mask[b]) sw_word[8*b +: 8] = hi_fwd_data[8*b +: 8];
                        cdb3_vfp_v      = 1'b1;
                        cdb3_tag        = ldr64_tag;
                        cdb3_val        = ldr64_lo;
                        cdb3_vfp_hi_val = sw_word;
                        rob[ldr64_tag].ready    <= 1'b1;
                        rob[ldr64_tag].res_lo   <= ldr64_lo;
                        rob[ldr64_tag].res_hi   <= sw_word;
                        rob[ldr64_tag].vfp_wr64 <= 1'b1;
                        ldr64_pending           <= 1'b0;
                    end else if (!ldr64_sram_phase) begin
                        sw_word = dbus_rdata;
                        for (int b = 0; b < 4; b++)
                            if (ldr64_fwd_mask[b]) sw_word[8*b +: 8] = ldr64_fwd_data[8*b +: 8];
                        ldr64_lo         <= sw_word;
                        ldr64_fwd_mask   <= hi_fwd_mask;
                        ldr64_fwd_data   <= hi_fwd_data;
                        ldr64_sram_phase <= 1'b1;
                    end else begin
                        sw_word = dbus_rdata;
                        for (int b = 0; b < 4; b++)
                            if (ldr64_fwd_mask[b]) sw_word[8*b +: 8] = ldr64_fwd_data[8*b +: 8];
                        cdb3_vfp_v      = 1'b1;
                        cdb3_tag        = ldr64_tag;
                        cdb3_val        = ldr64_lo;
                        cdb3_vfp_hi_val = sw_word;
                        rob[ldr64_tag].ready    <= 1'b1;
                        rob[ldr64_tag].res_lo   <= ldr64_lo;
                        rob[ldr64_tag].res_hi   <= sw_word;
                        rob[ldr64_tag].vfp_wr64 <= 1'b1;
                        ldr64_pending           <= 1'b0;
                        ldr64_sram_phase        <= 1'b0;
                    end
                end
                // 2. SYNC_DMEM pipelined non-head load return
                if (sync_ld_pending) begin
                    logic [31:0] sw;
                    sw = dbus_rdata;
                    for (int b = 0; b < 4; b++)
                        if (sync_ld_fwd_mask[b]) sw[8*b +: 8] = sync_ld_fwd_data[8*b +: 8];
                    cdb3_v   = 1'b1;
                    cdb3_tag = sync_ld_tag;
                    cdb3_val = extract_load(rob[sync_ld_tag].uop, sw, sync_ld_addr[1:0]);
                    rob[sync_ld_tag].ready  <= 1'b1;
                    rob[sync_ld_tag].res_lo <= cdb3_val;
                    sync_ld_pending         <= 1'b0;
                end
                // 3. Zero-wait or SYNC_DMEM full-SB-forward non-head load
                if (fast_ld_comb || fast_ld_fwd) begin
                    logic [31:0] fw;
                    fw = fast_ld_comb ? dbus_rdata : forward_data;
                    if (fast_ld_comb) begin
                        for (int b = 0; b < 4; b++)
                            if (forward_mask[b]) fw[8*b +: 8] = forward_data[8*b +: 8];
                    end
                    if (vfp_is_ldr64(rob[ls_ld_tag].uop)) begin
                        rob[ls_ld_tag].issued    <= 1'b1;
                        rob[ls_ld_tag].cond_pass <= 1'b1;
                        ldr64_pending            <= 1'b1;
                        ldr64_sram_phase         <= 1'b0;
                        ldr64_tag                <= ls_ld_tag;
                        ldr64_lo                 <= fw;
                        ldr64_va_hi              <= ls_ld_addr + 32'd4;
                    end else begin
                        cdb3_v   = 1'b1;
                        cdb3_tag = ls_ld_tag;
                        cdb3_val = extract_load(rob[ls_ld_tag].uop, fw, ls_ld_addr[1:0]);
                        rob[ls_ld_tag].issued    <= 1'b1;
                        rob[ls_ld_tag].ready     <= 1'b1;
                        rob[ls_ld_tag].cond_pass <= 1'b1;
                        rob[ls_ld_tag].res_lo    <= cdb3_val;
                    end
                end
                // 4. SYNC_DMEM pipelined non-head load launch
                if (fast_ld_sram) begin
                    rob[ls_ld_tag].issued    <= 1'b1;
                    rob[ls_ld_tag].cond_pass <= 1'b1;
                    if (vfp_is_ldr64(rob[ls_ld_tag].uop)) begin
                        ldr64_pending    <= 1'b1;
                        ldr64_sram_phase <= 1'b0;
                        ldr64_tag        <= ls_ld_tag;
                        ldr64_va_hi      <= ls_ld_addr + 32'd4;
                        ldr64_fwd_mask   <= forward_mask;
                        ldr64_fwd_data   <= forward_data;
                    end else begin
                        sync_ld_pending  <= 1'b1;
                        sync_ld_tag      <= ls_ld_tag;
                        sync_ld_addr     <= ls_ld_addr;
                        sync_ld_fwd_mask <= forward_mask;
                        sync_ld_fwd_data <= forward_data;
                    end
                end
                // 5. Fast-mode speculative store push into SB (commits on head0/head1)
                if (sb_push && ls_fast_mode) begin
                    rob[ls_st_tag].issued    <= 1'b1;
                    rob[ls_st_tag].ready     <= 1'b1;
                    rob[ls_st_tag].cond_pass <= 1'b1;
                end
                // 6. Base writeback (mem_wb) early result broadcast on CDB3_HI
                if (sb_push && rob[ls_st_tag].uop.mem_wb) begin
                    rob[ls_st_tag].res_hi <= ls_st_wb;
                    rob[ls_st_tag].wb_rdy <= 1'b1;
                    if (wb_renamable(rob[ls_st_tag].uop)) begin
                        cdb3_hi_v   = 1'b1;
                        cdb3_hi_tag = ls_st_tag;
                        cdb3_hi_val = ls_st_wb;
                    end
                end
                if ((ld_forward || ld_alloc || fast_ld_comb || fast_ld_fwd || fast_ld_sram) &&
                    rob[ls_ld_tag].uop.mem_wb) begin
                    rob[ls_ld_tag].res_hi <= ls_ld_wb;
                    rob[ls_ld_tag].wb_rdy <= 1'b1;
                    if (wb_renamable(rob[ls_ld_tag].uop)) begin
                        cdb3_hi_v   = 1'b1;
                        cdb3_hi_tag = ls_ld_tag;
                        cdb3_hi_val = ls_ld_wb;
                    end
                end
            end
            if (!pipeline_flushed) begin
                for (int i = 0; i < DEPTH; i++) begin
                    if (rob[i].busy) begin
                        if (!rob[i].rn_rdy) begin
                            if (rob[i].rn_hi) begin
                                if (cdb3_hi_v && rob[i].rn_tag == cdb3_hi_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb3_hi_val; end
                            end else begin
                                if (cdb0_v && rob[i].rn_tag == cdb0_tag)      begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb0_val; end
                                else if (narrow_v[0] && rob[i].rn_tag == narrow_idx[0])      begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= narrow_val[0]; end
                                else if (narrow_v[1] && rob[i].rn_tag == narrow_idx[1])      begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= narrow_val[1]; end
                                else if (cdb1_v && rob[i].rn_tag == cdb1_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb1_val; end
                                else if (cdb2_v && rob[i].rn_tag == cdb2_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb2_val; end
                                else if (cdb3_v && rob[i].rn_tag == cdb3_tag) begin rob[i].rn_rdy <= 1'b1; rob[i].rn_val <= cdb3_val; end
                            end
                        end
                        if (!rob[i].rm_rdy) begin
                            if (u_uses_vfp(rob[i].uop)) begin
                                if (cdb2_vfp_v && rob[i].rm_tag == cdb2_tag)      begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= rob[i].rm_hi ? cdb2_hi_val : cdb2_val; end
                                else if (cdb3_vfp_v && rob[i].rm_tag == cdb3_tag) begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= rob[i].rm_hi ? cdb3_vfp_hi_val : cdb3_val; end
                                else if (cdb4_vfp_v && rob[i].rm_tag == cdb4_tag) begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= rob[i].rm_hi ? cdb4_hi_val : cdb4_val; end
                            end else if (rob[i].rm_hi) begin
                                if (cdb3_hi_v && rob[i].rm_tag == cdb3_hi_tag)    begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb3_hi_val; end
                            end else begin
                                if (cdb0_v && rob[i].rm_tag == cdb0_tag)          begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb0_val; end
                                else if (narrow_v[0] && rob[i].rm_tag == narrow_idx[0])          begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= narrow_val[0]; end
                                else if (narrow_v[1] && rob[i].rm_tag == narrow_idx[1])          begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= narrow_val[1]; end
                                else if (cdb1_v && rob[i].rm_tag == cdb1_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb1_val; end
                                else if (cdb2_v && rob[i].rm_tag == cdb2_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb2_val; end
                                else if (cdb3_v && rob[i].rm_tag == cdb3_tag)     begin rob[i].rm_rdy <= 1'b1; rob[i].rm_val <= cdb3_val; end
                            end
                        end
                        if (!rob[i].rm2_rdy) begin
                            if (cdb2_vfp_v && rob[i].rm2_tag == cdb2_tag)      begin rob[i].rm2_rdy <= 1'b1; rob[i].rm2_val <= rob[i].rm2_hi ? cdb2_hi_val : cdb2_val; end
                            else if (cdb3_vfp_v && rob[i].rm2_tag == cdb3_tag) begin rob[i].rm2_rdy <= 1'b1; rob[i].rm2_val <= rob[i].rm2_hi ? cdb3_vfp_hi_val : cdb3_val; end
                            else if (cdb4_vfp_v && rob[i].rm2_tag == cdb4_tag) begin rob[i].rm2_rdy <= 1'b1; rob[i].rm2_val <= rob[i].rm2_hi ? cdb4_hi_val : cdb4_val; end
                        end
                        if (!rob[i].ra_rdy) begin
                            if (u_uses_vfp(rob[i].uop)) begin
                                if (cdb2_vfp_v && rob[i].ra_tag == cdb2_tag)      begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= rob[i].ra_hi ? cdb2_hi_val : cdb2_val; end
                                else if (cdb3_vfp_v && rob[i].ra_tag == cdb3_tag) begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= rob[i].ra_hi ? cdb3_vfp_hi_val : cdb3_val; end
                                else if (cdb4_vfp_v && rob[i].ra_tag == cdb4_tag) begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= rob[i].ra_hi ? cdb4_hi_val : cdb4_val; end
                            end else if (rob[i].ra_hi) begin
                                if (cdb3_hi_v && rob[i].ra_tag == cdb3_hi_tag)    begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb3_hi_val; end
                            end else begin
                                if (cdb0_v && rob[i].ra_tag == cdb0_tag)          begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb0_val; end
                                else if (narrow_v[0] && rob[i].ra_tag == narrow_idx[0])          begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= narrow_val[0]; end
                                else if (narrow_v[1] && rob[i].ra_tag == narrow_idx[1])          begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= narrow_val[1]; end
                                else if (cdb1_v && rob[i].ra_tag == cdb1_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb1_val; end
                                else if (cdb2_v && rob[i].ra_tag == cdb2_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb2_val; end
                                else if (cdb3_v && rob[i].ra_tag == cdb3_tag)     begin rob[i].ra_rdy <= 1'b1; rob[i].ra_val <= cdb3_val; end
                            end
                        end
                        if (!rob[i].ra2_rdy) begin
                            if (cdb2_vfp_v && rob[i].ra2_tag == cdb2_tag)      begin rob[i].ra2_rdy <= 1'b1; rob[i].ra2_val <= rob[i].ra2_hi ? cdb2_hi_val : cdb2_val; end
                            else if (cdb3_vfp_v && rob[i].ra2_tag == cdb3_tag) begin rob[i].ra2_rdy <= 1'b1; rob[i].ra2_val <= rob[i].ra2_hi ? cdb3_vfp_hi_val : cdb3_val; end
                            else if (cdb4_vfp_v && rob[i].ra2_tag == cdb4_tag) begin rob[i].ra2_rdy <= 1'b1; rob[i].ra2_val <= rob[i].ra2_hi ? cdb4_hi_val : cdb4_val; end
                        end
                        if (!rob[i].flg_rdy) begin
                            if (cdb0_flg_v && rob[i].flg_tag == cdb0_tag)      begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb0_flg; end
                            else if (cdb1_flg_v && rob[i].flg_tag == cdb1_tag) begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb1_flg; end
                            else if (cdb2_flg_v && rob[i].flg_tag == cdb2_tag) begin rob[i].flg_rdy <= 1'b1; rob[i].flg_val <= cdb2_flg; end
                        end
                        if (!rob[i].vn_rdy) begin
                            if (cdb2_vfp_v && rob[i].vn_tag == cdb2_tag)      begin rob[i].vn_rdy <= 1'b1; rob[i].vn_val <= rob[i].vn_hi ? cdb2_hi_val : cdb2_val; end
                            else if (cdb3_vfp_v && rob[i].vn_tag == cdb3_tag) begin rob[i].vn_rdy <= 1'b1; rob[i].vn_val <= rob[i].vn_hi ? cdb3_vfp_hi_val : cdb3_val; end
                            else if (cdb4_vfp_v && rob[i].vn_tag == cdb4_tag) begin rob[i].vn_rdy <= 1'b1; rob[i].vn_val <= rob[i].vn_hi ? cdb4_hi_val : cdb4_val; end
                        end
                        if (!rob[i].vn2_rdy) begin
                            if (cdb2_vfp_v && rob[i].vn2_tag == cdb2_tag)      begin rob[i].vn2_rdy <= 1'b1; rob[i].vn2_val <= rob[i].vn2_hi ? cdb2_hi_val : cdb2_val; end
                            else if (cdb3_vfp_v && rob[i].vn2_tag == cdb3_tag) begin rob[i].vn2_rdy <= 1'b1; rob[i].vn2_val <= rob[i].vn2_hi ? cdb3_vfp_hi_val : cdb3_val; end
                            else if (cdb4_vfp_v && rob[i].vn2_tag == cdb4_tag) begin rob[i].vn2_rdy <= 1'b1; rob[i].vn2_val <= rob[i].vn2_hi ? cdb4_hi_val : cdb4_val; end
                        end
                    end
                end
            end

            // -----------------------------------------------------------------
            // Stage F: 2/4-Wide Superscalar In-Order Commit (Incl. FP64 & VSTR.64)
            // -----------------------------------------------------------------
            if (!pipeline_flushed && rob_count > 4'd0 && rob[rob_head].busy && rob[rob_head].ready) begin
                if (sb_h0_more) begin
                    // First beat of 64-bit VSTR.64 commit: drain low word, keep head0 in ROB for high word next cycle.
                    head0_sb_pop = 1'b1;
                    dbus_req     <= 1'b1;
                    dbus_we      <= 1'b1;
                    dbus_be      <= sb[sb_h0_slot].mask;
                    dbus_paddr   <= {sb[sb_h0_slot].addr[31:2], 2'b00};
                    dbus_wdata   <= sb[sb_h0_slot].data;
                end else begin
                logic [RW-1:0] head0, head1;
                rob_entry_t he0, he1;
                leg_uop_t   hu0, hu1;
                logic [4:0] commit_fp_exc;
                logic       commit_fpscr_wr_all;
                head0       = rob_head;
                head1       = rob_head + 3'd1;
                he0         = rob[head0];
                hu0         = he0.uop;
                num_retired = 2'd1;
                commit_fp_exc       = 5'd0;
                commit_fpscr_wr_all = 1'b0;

                if (cpsr_t && it_is_active(cpsr_it) && hu0.uclass != UOP_IT)
                    cpsr_it <= it_advance(cpsr_it);

                if (hu0.illegal || hu0.quarantined) begin
                    spsr_und <= pack_cpsr(); und_lr <= hu0.pc + (cpsr_t ? 32'd2 : 32'd4);
                    cpsr_mode <= MODE_UND; cpsr_i <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                    flush_ooo_pipeline(32'h0000_0004);
                    pipeline_flushed = 1'b1;
                end else if (he0.fault) begin
                    cp15_dfsr <= lsu_fault_dfsr; cp15_dfar <= lsu_fault_dfar;
                    spsr_abt  <= pack_cpsr(); abt_lr <= hu0.pc + 32'd8;
                    cpsr_mode <= MODE_ABT; cpsr_i <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                    flush_ooo_pipeline(32'h0000_0010);
                    pipeline_flushed = 1'b1;
                end else begin
                    arch_pc         <= he0.seq_pc;
                    rob[head0].busy <= 1'b0;

                    if (PERFORMANCE && he0.cond_pass) begin
                        if (hu0.branch_link) begin
                            arch_ras_push0    <= 1'b1;
                            arch_ras_push0_pc <= he0.seq_pc;
                            arch_ras_push0_t  <= cpsr_t;
                        end else if ((hu0.uclass == UOP_BX && hu0.rm == 4'd14) ||
                                     (hu0.uclass == UOP_MULTI_MEM && hu0.sub_op[0] && !hu0.sub_op[2] && hu0.reglist[15])) begin
                            arch_ras_pop0 <= 1'b1;
                        end
                    end
                    if (he0.cond_pass) begin
                        if (sb_h0_hit) begin
                            head0_sb_pop = 1'b1;
                            dbus_req   <= 1'b1;
                            dbus_we    <= 1'b1;
                            dbus_be    <= sb[sb_h0_slot].mask;
                            dbus_paddr <= {sb[sb_h0_slot].addr[31:2], 2'b00};
                            case (hu0.mem_size)
                                2'b00: dbus_wdata <= {4{sb[sb_h0_slot].data[7:0]}};
                                2'b01: dbus_wdata <= {2{sb[sb_h0_slot].data[15:0]}};
                                default: dbus_wdata <= sb[sb_h0_slot].data;
                            endcase
                        end
                        if (hu0.mem_wb && (hu0.uclass inside {UOP_LOAD, UOP_STORE}) && !(hu0.rd_write && hu0.rn == hu0.rd)) begin
                            write_arch_gpr(hu0.rn, cpsr_mode, he0.res_hi);
                            if (wb_renamable(hu0) && rat_v[hu0.rn] && rat_tag[hu0.rn] == head0 && rat_hi[hu0.rn])
                                rat_v[hu0.rn] <= 1'b0;
                        end
                        if (hu0.uclass == UOP_IT) begin
                            cpsr_it <= hu0.sysm;
                        end else if (hu0.uclass == UOP_SVC_SMC) begin
                            if (hu0.sub_op == 4'd1 && cpsr_mode != MODE_USR) begin
                                spsr_mon <= pack_cpsr(); mon_lr <= he0.seq_pc;
                                cpsr_mode <= MODE_MON; cpsr_i <= 1'b1; cpsr_f <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                            end else begin
                                spsr_svc <= pack_cpsr(); svc_lr <= he0.seq_pc;
                                cpsr_mode <= MODE_SVC; cpsr_i <= 1'b1; cpsr_t <= 1'b0; cpsr_it <= 8'h00;
                            end
                            flush_ooo_pipeline(32'h0000_0008);
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_CP15) begin
                            if (cpsr_mode == MODE_USR) begin
                                spsr_und <= pack_cpsr(); und_lr <= he0.seq_pc;
                                cpsr_mode <= MODE_UND; cpsr_i <= 1'b1; cpsr_t <= 1'b0;
                                flush_ooo_pipeline(32'h0000_0004);
                            end else if (hu0.cp_read) begin
                                logic [31:0] cpv;
                                case ({hu0.cp_crn, hu0.cp_crm, hu0.cp_opc2})
                                    {4'd0, 4'd0, 3'd0}: cpv = 32'h4C07_C092; // Legv7 Max9 2-Wide OoO MIDR
                                    {4'd0, 4'd0, 3'd5}: cpv = SMP ? (32'h80000000 | CORE_ID) : 0;
                                    {4'd1, 4'd0, 3'd0}: cpv = cp15_sctlr;
                                    {4'd1, 4'd1, 3'd0}: cpv = cp15_scr;
                                    {4'd2, 4'd0, 3'd0}: cpv = cp15_ttbr0;
                                    {4'd3, 4'd0, 3'd0}: cpv = cp15_dacr;
                                    {4'd5, 4'd0, 3'd0}: cpv = cp15_dfsr;
                                    {4'd5, 4'd0, 3'd1}: cpv = cp15_ifsr;
                                    {4'd6, 4'd0, 3'd0}: cpv = cp15_dfar;
                                    {4'd6, 4'd0, 3'd2}: cpv = cp15_ifar;
                                    {4'd13, 4'd0, 3'd1}: cpv = cp15_contextidr;
                                    default:            cpv = 32'd0;
                                endcase
                                write_arch_gpr(hu0.rd, cpsr_mode, cpv);
                                flush_ooo_pipeline(he0.seq_pc);
                            end else begin
                                case ({hu0.cp_crn, hu0.cp_crm, hu0.cp_opc2})
                                    {4'd1, 4'd0, 3'd0}: cp15_sctlr <= he0.rn_val;
                                    {4'd1, 4'd1, 3'd0}: if (cpsr_mode == MODE_MON || !cp15_scr[0]) cp15_scr <= he0.rn_val;
                                    {4'd2, 4'd0, 3'd0}: cp15_ttbr0 <= he0.rn_val;
                                    {4'd3, 4'd0, 3'd0}: cp15_dacr  <= he0.rn_val;
                                    {4'd5, 4'd0, 3'd0}: cp15_dfsr  <= he0.rn_val;
                                    {4'd6, 4'd0, 3'd0}: cp15_dfar  <= he0.rn_val;
                                    {4'd13, 4'd0, 3'd1}: cp15_contextidr <= he0.rn_val;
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
                                    if (PERFORMANCE && hu0.sysm[1] && cpsr_mode != MODE_USR)
                                        cpsr_a <= mv[8];
                                    if (hu0.sysm[0] && cpsr_mode != MODE_USR) begin
                                        cpsr_i <= mv[7]; cpsr_f <= mv[6]; cpsr_mode <= arm_mode_e'(mv[4:0]);
                                    end
                                end
                            end else if (hu0.sub_op == 4'd4 && cpsr_mode != MODE_USR) begin
                                if (hu0.imm32[19]) begin
                                    if (hu0.imm32[8]) cpsr_a <= hu0.imm32[18];
                                    if (hu0.imm32[7]) cpsr_i <= hu0.imm32[18];
                                    if (hu0.imm32[6]) cpsr_f <= hu0.imm32[18];
                                end
                                if (hu0.imm32[17]) cpsr_mode <= arm_mode_e'(hu0.imm32[4:0]);
                            end
                            flush_ooo_pipeline(he0.seq_pc);
                            pipeline_flushed = 1'b1;
                        end else if (hu0.uclass == UOP_BARRIER) begin
                            if (hu0.sub_op == 4'd1 || hu0.sub_op == 4'd2) excl_armed <= 1'b0;
                            flush_ooo_pipeline(he0.seq_pc);
                            pipeline_flushed = 1'b1;
                        end else begin
                            // Commit Head 0 GPR / VFP / Flags / Branch
                            if (hu0.rd_write) begin
                                if (hu0.rd == 4'd15) begin
                                    if (hu0.set_flags && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                        logic [31:0] rpsr;
                                        rpsr = read_spsr(cpsr_mode);
                                        cpsr_nzcv <= rpsr[31:28]; cpsr_q <= rpsr[27];
                                        cpsr_it   <= {rpsr[15:10], rpsr[26:25]};
                                        cpsr_a <= rpsr[8];
                                        cpsr_i    <= rpsr[7]; cpsr_f <= rpsr[6]; cpsr_t <= rpsr[5];
                                        cpsr_mode <= arm_mode_e'(rpsr[4:0]);
                                        flush_ooo_pipeline(he0.res_lo & (rpsr[5] ? 32'hFFFF_FFFE : 32'hFFFF_FFFC));
                                    end else begin
                                        flush_ooo_pipeline(he0.res_lo & (cpsr_t ? 32'hFFFF_FFFE : 32'hFFFF_FFFC));
                                    end
                                    pipeline_flushed = 1'b1;
                                end else begin
                                    write_arch_gpr(hu0.rd, cpsr_mode, he0.res_lo);
                                    if (rat_v[hu0.rd] && rat_tag[hu0.rd] == head0 && !rat_hi[hu0.rd])
                                        rat_v[hu0.rd] <= 1'b0;
                                end
                            end
                            if (hu0.uclass == UOP_MULL) begin
                                write_arch_gpr(hu0.ra, cpsr_mode, he0.res_hi);
                                if (rat_v[hu0.ra] && rat_tag[hu0.ra] == head0)
                                    rat_v[hu0.ra] <= 1'b0;
                            end
                            if (fp_ext_serial(hu0)) begin
                                {fpscr_nzcv,fpscr_low} <= fp_status_q;
                                commit_fpscr_wr_all = 1'b1;
                                if (hu0.sysm[6] && hu0.sub_op[0]) begin
                                    write_arch_gpr(hu0.rn,cpsr_mode,he0.res_lo);
                                    write_arch_gpr(hu0.rm,cpsr_mode,he0.res_hi);
                                end else if (!(hu0.sysm[4:0] inside {leg_fp::CMP,leg_fp::CMPE})) begin
                                    if (hu0.sub_op[2]) begin
                                        vfp_d[hu0.vfp_vd[4:1]][31:0]  <= he0.res_lo;
                                        vfp_d[hu0.vfp_vd[4:1]][63:32] <= he0.res_hi;
                                    end else vfp_d[hu0.vfp_vd[4:1]][32*hu0.vfp_vd[0]+:32] <= he0.res_lo;
                                end
                            end
                            if (he0.vfp_wr64) begin
                                logic [4:0] dlo, dhi;
                                dlo = {hu0.vfp_vd[4:1], 1'b0};
                                dhi = {hu0.vfp_vd[4:1], 1'b1};
                                vfp_d[hu0.vfp_vd[4:1]][31:0]  <= he0.res_lo;
                                vfp_d[hu0.vfp_vd[4:1]][63:32] <= he0.res_hi;
                                if (vrat_v[dlo] && vrat_tag[dlo] == head0 && !vrat_hi[dlo]) vrat_v[dlo] <= 1'b0;
                                if (vrat_v[dhi] && vrat_tag[dhi] == head0 &&  vrat_hi[dhi]) vrat_v[dhi] <= 1'b0;
                            end else if (he0.vfp_wr) begin
                                vfp_d[hu0.vfp_vd[4:1]][32*hu0.vfp_vd[0]+:32] <= he0.res_lo;
                                if (vrat_v[hu0.vfp_vd] && vrat_tag[hu0.vfp_vd] == head0 && !vrat_hi[hu0.vfp_vd])
                                    vrat_v[hu0.vfp_vd] <= 1'b0;
                            end
                            if (hu0.uclass==UOP_VFP && hu0.vfp_op==VFP_MSR) begin
                                if (hu0.sub_op==8) fpexc <= he0.rn_val & 32'h40000000;
                                else begin
                                    {fpscr_nzcv,fpscr_low} <= he0.rn_val;
                                    commit_fpscr_wr_all = 1'b1;
                                end
                            end
                            commit_fp_exc |= he0.fp_exc;
                            if (he0.fpscr_wr) fpscr_nzcv <= he0.res_fpscr_nzcv;
                            if (hu0.set_flags && !(hu0.rd_write && hu0.rd == 4'd15)) begin
                                cpsr_nzcv <= he0.res_nzcv;
                                if (frat_v && frat_tag == head0) frat_v <= 1'b0;
                            end
                            if ((hu0.uclass==UOP_MISC || (hu0.uclass==UOP_MUL && hu0.sub_op==4)) &&
                                he0.res_q) cpsr_q <= 1'b1;

                            if (hu0.uclass == UOP_BRANCH || hu0.uclass == UOP_BX) begin
                                logic [4:0] u_pht_idx;
                                u_pht_idx = hu0.pc[6:2] ^ bp_ghr;
                                if (hu0.branch_link) begin
                                    write_arch_gpr(4'd14, cpsr_mode, he0.res_lo);
                                    if (rat_v[14] && rat_tag[14] == head0 && !rat_hi[14]) rat_v[14] <= 1'b0;
                                end
                                if (hu0.uclass == UOP_BRANCH) begin
                                    if (he0.is_ctrl_redirect) begin
                                        if (bp_pht[u_pht_idx] != 2'b11) bp_pht[u_pht_idx] <= bp_pht[u_pht_idx] + 2'd1;
                                        bp_btb_valid[hu0.pc[BW+1:2]]  <= 1'b1;
                                        bp_btb_tag[hu0.pc[BW+1:2]]    <= hu0.pc[31:BW+2];
                                        bp_btb_target[hu0.pc[BW+1:2]] <= he0.target_pc;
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
                                cpsr_t <= he0.target_t; cpsr_it <= 8'h00;
                                flush_ooo_pipeline(he0.target_pc);
                                pipeline_flushed = 1'b1;
                            end
                        end
                    end else begin
                        if (hu0.rd_write && hu0.rd < 4'd15 && rat_v[hu0.rd] && rat_tag[hu0.rd] == head0 && !rat_hi[hu0.rd]) rat_v[hu0.rd] <= 1'b0;
                        if (u_writes_vfp32(hu0) && vrat_v[hu0.vfp_vd] && vrat_tag[hu0.vfp_vd] == head0 && !vrat_hi[hu0.vfp_vd]) vrat_v[hu0.vfp_vd] <= 1'b0;
                        if (u_writes_vfp64(hu0)) begin
                            if (vrat_v[{hu0.vfp_vd[4:1],1'b0}] && vrat_tag[{hu0.vfp_vd[4:1],1'b0}] == head0 && !vrat_hi[{hu0.vfp_vd[4:1],1'b0}]) vrat_v[{hu0.vfp_vd[4:1],1'b0}] <= 1'b0;
                            if (vrat_v[{hu0.vfp_vd[4:1],1'b1}] && vrat_tag[{hu0.vfp_vd[4:1],1'b1}] == head0 &&  vrat_hi[{hu0.vfp_vd[4:1],1'b1}]) vrat_v[{hu0.vfp_vd[4:1],1'b1}] <= 1'b0;
                        end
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
                        !he1.fault && !is_serializing(hu1) && (hu1.uclass != UOP_BX) &&
                        !vfp_is_str64(hu1) && !(sb_h0_hit && sb_h1_hit)) begin

                        num_retired       = 2'd2;
                        perf_dual_retires <= perf_dual_retires + 32'd1;
                        rob[head1].busy   <= 1'b0;
                        arch_pc           <= he1.seq_pc;

                        if (PERFORMANCE && he1.cond_pass && hu1.branch_link) begin
                            arch_ras_push1    <= 1'b1;
                            arch_ras_push1_pc <= he1.seq_pc;
                            arch_ras_push1_t  <= cpsr_t;
                        end
                        if (he1.cond_pass) begin
                            if (sb_h1_hit && !sb_h0_hit) begin
                                head1_sb_pop = 1'b1;
                                dbus_req   <= 1'b1;
                                dbus_we    <= 1'b1;
                                dbus_be    <= sb[sb_h1_slot].mask;
                                dbus_paddr <= {sb[sb_h1_slot].addr[31:2], 2'b00};
                                case (hu1.mem_size)
                                    2'b00: dbus_wdata <= {4{sb[sb_h1_slot].data[7:0]}};
                                    2'b01: dbus_wdata <= {2{sb[sb_h1_slot].data[15:0]}};
                                    default: dbus_wdata <= sb[sb_h1_slot].data;
                                endcase
                            end
                            if (hu1.mem_wb && (hu1.uclass inside {UOP_LOAD, UOP_STORE}) && !(hu1.rd_write && hu1.rn == hu1.rd)) begin
                                write_arch_gpr(hu1.rn, cpsr_mode, he1.res_hi);
                                if (wb_renamable(hu1) && rat_v[hu1.rn] && rat_tag[hu1.rn] == head1 && rat_hi[hu1.rn])
                                    rat_v[hu1.rn] <= 1'b0;
                            end
                            if (hu1.rd_write && hu1.rd < 4'd15) begin
                                write_arch_gpr(hu1.rd, cpsr_mode, he1.res_lo);
                                if (rat_v[hu1.rd] && rat_tag[hu1.rd] == head1 && !rat_hi[hu1.rd])
                                    rat_v[hu1.rd] <= 1'b0;
                            end
                            if (hu1.uclass == UOP_MULL) begin
                                write_arch_gpr(hu1.ra, cpsr_mode, he1.res_hi);
                                if (rat_v[hu1.ra] && rat_tag[hu1.ra] == head1)
                                    rat_v[hu1.ra] <= 1'b0;
                            end
                            if (he1.vfp_wr64) begin
                                logic [4:0] dlo1, dhi1;
                                dlo1 = {hu1.vfp_vd[4:1], 1'b0};
                                dhi1 = {hu1.vfp_vd[4:1], 1'b1};
                                vfp_d[hu1.vfp_vd[4:1]][31:0]  <= he1.res_lo;
                                vfp_d[hu1.vfp_vd[4:1]][63:32] <= he1.res_hi;
                                if (vrat_v[dlo1] && vrat_tag[dlo1] == head1 && !vrat_hi[dlo1]) vrat_v[dlo1] <= 1'b0;
                                if (vrat_v[dhi1] && vrat_tag[dhi1] == head1 &&  vrat_hi[dhi1]) vrat_v[dhi1] <= 1'b0;
                            end else if (he1.vfp_wr) begin
                                vfp_d[hu1.vfp_vd[4:1]][32*hu1.vfp_vd[0]+:32] <= he1.res_lo;
                                if (vrat_v[hu1.vfp_vd] && vrat_tag[hu1.vfp_vd] == head1 && !vrat_hi[hu1.vfp_vd])
                                    vrat_v[hu1.vfp_vd] <= 1'b0;
                            end
                            commit_fp_exc |= he1.fp_exc;
                            if (he1.fpscr_wr) fpscr_nzcv <= he1.res_fpscr_nzcv;
                            if (hu1.set_flags) begin
                                cpsr_nzcv <= he1.res_nzcv;
                                if (frat_v && frat_tag == head1) frat_v <= 1'b0;
                            end
                            if ((hu1.uclass==UOP_MISC || (hu1.uclass==UOP_MUL && hu1.sub_op==4)) &&
                                he1.res_q) cpsr_q <= 1'b1;

                            if (hu1.uclass == UOP_BRANCH) begin
                                logic [4:0] u_pht1;
                                logic       curr_g0;
                                curr_g0 = (hu0.uclass == UOP_BRANCH && he0.cond_pass);
                                u_pht1  = hu1.pc[6:2] ^ (curr_g0 ? {bp_ghr[3:0], he0.is_ctrl_redirect} : bp_ghr);
                                if (hu1.branch_link) begin
                                    write_arch_gpr(4'd14, cpsr_mode, he1.res_lo);
                                    if (rat_v[14] && rat_tag[14] == head1 && !rat_hi[14]) rat_v[14] <= 1'b0;
                                end
                                if (he1.is_ctrl_redirect) begin
                                    if (bp_pht[u_pht1] != 2'b11) bp_pht[u_pht1] <= bp_pht[u_pht1] + 2'd1;
                                    bp_btb_valid[hu1.pc[BW+1:2]]  <= 1'b1;
                                    bp_btb_tag[hu1.pc[BW+1:2]]    <= hu1.pc[31:BW+2];
                                    bp_btb_target[hu1.pc[BW+1:2]] <= he1.target_pc;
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
                            if (hu1.rd_write && hu1.rd < 4'd15 && rat_v[hu1.rd] && rat_tag[hu1.rd] == head1 && !rat_hi[hu1.rd]) rat_v[hu1.rd] <= 1'b0;
                            if (u_writes_vfp32(hu1) && vrat_v[hu1.vfp_vd] && vrat_tag[hu1.vfp_vd] == head1 && !vrat_hi[hu1.vfp_vd]) vrat_v[hu1.vfp_vd] <= 1'b0;
                            if (u_writes_vfp64(hu1)) begin
                                if (vrat_v[{hu1.vfp_vd[4:1],1'b0}] && vrat_tag[{hu1.vfp_vd[4:1],1'b0}] == head1 && !vrat_hi[{hu1.vfp_vd[4:1],1'b0}]) vrat_v[{hu1.vfp_vd[4:1],1'b0}] <= 1'b0;
                                if (vrat_v[{hu1.vfp_vd[4:1],1'b1}] && vrat_tag[{hu1.vfp_vd[4:1],1'b1}] == head1 &&  vrat_hi[{hu1.vfp_vd[4:1],1'b1}]) vrat_v[{hu1.vfp_vd[4:1],1'b1}] <= 1'b0;
                            end
                            if (hu1.set_flags && frat_v && frat_tag == head1) frat_v <= 1'b0;
                            if (he1.pred_pc != he1.seq_pc) begin
                                flush_ooo_pipeline(he1.seq_pc);
                                pipeline_flushed = 1'b1;
                            end
                        end
                    end
                end

                // General 3rd/4th retirement slots for Max9Ultra (non-branch, non-trapping, incl. FP32/FP64, up to 1 SB store total)
                if (ULTRA && !pipeline_flushed && num_retired==2 && !cpsr_t && !it_is_active(cpsr_it) &&
                    !(hu0.uclass inside {UOP_BRANCH, UOP_BX}) && !(hu1.uclass inside {UOP_BRANCH, UOP_BX})) begin
                    logic dwrite_used;
                    dwrite_used = head0_sb_pop || head1_sb_pop;
                    for (int k=2; k<4; k++) begin
                        logic [RW-1:0] idx;
                        rob_entry_t ek;
                        leg_uop_t   uk;
                        logic       sb_hk;
                        logic [SB_W-1:0] sb_ks;
                        idx   = rob_head + RW'(k);
                        ek    = rob[idx];
                        uk    = ek.uop;
                        sb_hk = (k == 2) ? sb_h2_hit  : sb_h3_hit;
                        sb_ks = (k == 2) ? sb_h2_slot : sb_h3_slot;
                        if (num_retired==k && int'(rob_count)>k && ek.busy && ek.ready &&
                            !ek.fault && !is_serializing(uk) &&
                            !(uk.uclass inside {UOP_BRANCH, UOP_BX, UOP_MULL}) &&
                            !(uk.uclass == UOP_VFP && (uk.vfp_op inside {VFP_STR_32, VFP_MRS, VFP_MSR, VFP_CMP_F32, VFP_CMPZ_F32})) &&
                            (uk.uclass != UOP_STORE || (sb_hk && !dwrite_used))) begin
                            if (ek.cond_pass) begin
                                if (sb_hk) begin
                                    dwrite_used = 1'b1;
                                    if (k == 2) head2_sb_pop = 1'b1; else head3_sb_pop = 1'b1;
                                    dbus_req   <= 1'b1;
                                    dbus_we    <= 1'b1;
                                    dbus_be    <= sb[sb_ks].mask;
                                    dbus_paddr <= {sb[sb_ks].addr[31:2], 2'b00};
                                    case (uk.mem_size)
                                        2'b00: dbus_wdata <= {4{sb[sb_ks].data[7:0]}};
                                        2'b01: dbus_wdata <= {2{sb[sb_ks].data[15:0]}};
                                        default: dbus_wdata <= sb[sb_ks].data;
                                    endcase
                                end
                                if (uk.mem_wb && (uk.uclass inside {UOP_LOAD, UOP_STORE}) && !(uk.rd_write && uk.rn == uk.rd)) begin
                                    write_arch_gpr(uk.rn, cpsr_mode, ek.res_hi);
                                    if (wb_renamable(uk) && rat_v[uk.rn] && rat_tag[uk.rn] == idx && rat_hi[uk.rn])
                                        rat_v[uk.rn] <= 1'b0;
                                end
                                if (uk.rd_write && uk.rd < 4'd15) begin
                                    write_arch_gpr(uk.rd, cpsr_mode, ek.res_lo);
                                    if (rat_v[uk.rd] && rat_tag[uk.rd] == idx && !rat_hi[uk.rd])
                                        rat_v[uk.rd] <= 1'b0;
                                end
                                if (ek.vfp_wr64) begin
                                    logic [4:0] dlok, dhik;
                                    dlok = {uk.vfp_vd[4:1], 1'b0};
                                    dhik = {uk.vfp_vd[4:1], 1'b1};
                                    vfp_d[uk.vfp_vd[4:1]][31:0]  <= ek.res_lo;
                                    vfp_d[uk.vfp_vd[4:1]][63:32] <= ek.res_hi;
                                    if (vrat_v[dlok] && vrat_tag[dlok] == idx && !vrat_hi[dlok]) vrat_v[dlok] <= 1'b0;
                                    if (vrat_v[dhik] && vrat_tag[dhik] == idx &&  vrat_hi[dhik]) vrat_v[dhik] <= 1'b0;
                                end else if (ek.vfp_wr) begin
                                    vfp_d[uk.vfp_vd[4:1]][32*uk.vfp_vd[0]+:32] <= ek.res_lo;
                                    if (vrat_v[uk.vfp_vd] && vrat_tag[uk.vfp_vd] == idx && !vrat_hi[uk.vfp_vd])
                                        vrat_v[uk.vfp_vd] <= 1'b0;
                                end
                                commit_fp_exc |= ek.fp_exc;
                                if (uk.set_flags) begin
                                    cpsr_nzcv <= ek.res_nzcv;
                                    if (frat_v && frat_tag == idx) frat_v <= 1'b0;
                                end
                                if ((uk.uclass == UOP_MISC || (uk.uclass == UOP_MUL && uk.sub_op == 4)) && ek.res_q)
                                    cpsr_q <= 1'b1;
                            end else begin
                                if (uk.rd_write && uk.rd < 4'd15 && rat_v[uk.rd] && rat_tag[uk.rd] == idx && !rat_hi[uk.rd])
                                    rat_v[uk.rd] <= 1'b0;
                                if (u_writes_vfp32(uk) && vrat_v[uk.vfp_vd] && vrat_tag[uk.vfp_vd] == idx && !vrat_hi[uk.vfp_vd])
                                    vrat_v[uk.vfp_vd] <= 1'b0;
                                if (u_writes_vfp64(uk)) begin
                                    if (vrat_v[{uk.vfp_vd[4:1],1'b0}] && vrat_tag[{uk.vfp_vd[4:1],1'b0}] == idx && !vrat_hi[{uk.vfp_vd[4:1],1'b0}]) vrat_v[{uk.vfp_vd[4:1],1'b0}] <= 1'b0;
                                    if (vrat_v[{uk.vfp_vd[4:1],1'b1}] && vrat_tag[{uk.vfp_vd[4:1],1'b1}] == idx &&  vrat_hi[{uk.vfp_vd[4:1],1'b1}]) vrat_v[{uk.vfp_vd[4:1],1'b1}] <= 1'b0;
                                end
                                if (uk.set_flags && frat_v && frat_tag == idx)
                                    frat_v <= 1'b0;
                            end
                            arch_pc <= ek.seq_pc;
                            rob[idx].busy <= 1'b0;
                            num_retired = num_retired + 1;
                        end
                    end
                end
                if (!commit_fpscr_wr_all && (|commit_fp_exc))
                    fpscr_low[4:0] <= fpscr_low[4:0] | commit_fp_exc;
                if(PERFORMANCE && !cpsr_t) begin
                    logic b0,b1;
                    b0=hu0.uclass==UOP_BRANCH && !he0.fault;
                    b1=num_retired>=2 && hu1.uclass==UOP_BRANCH;
                    branches<=branches+32'(b0)+32'(b1);
                    for (int bank=1;bank<=BP_BANKS;bank++)
                        bank_hits[bank]<=bank_hits[bank]+32'(b0 && he0.dir_key.provider_id==bank)
                                                       +32'(b1 && he1.dir_key.provider_id==bank);
                    tagged_hits<=tagged_hits+32'(b0 && he0.dir_key.provider_id!=0)
                                +32'(b1 && he1.dir_key.provider_id!=0);
                    redirects<=redirects+32'(b0 && he0.pred_pc!=(he0.cond_pass ? he0.target_pc : he0.seq_pc))
                                +32'(b1 && he1.pred_pc!=(he1.cond_pass ? he1.target_pc : he1.seq_pc));
                end
                perf_instret <= perf_instret + 32'(num_retired);
                end
            end

            // -----------------------------------------------------------------
            // Stage G: 2-Wide Superscalar Fetch -> Tomasulo Rename -> ROB Dispatch
            // -----------------------------------------------------------------
            if (!pipeline_flushed && !drain_irq && if_tlb_hit && !if_tlb_fault) begin
                logic [RW-1:0] tail0, tail1;
                logic       ser0_ok, can_disp0, can_disp1;
                tail0     = rob_tail;
                tail1     = rob_tail + 3'd1;
                ser0_ok   = !pre_serializing(fe_uop0) && !it_is_active(cpsr_it);
                can_disp0 = !base_conflict(fe_uop0,pending_base) && (rob_count==0 || !blocks_rename(rob[rob_tail-RW'(1)].uop)) &&
                            admit[0] && ((int'(rob_count) - int'(num_retired)) < DEPTH) && (ser0_ok || (rob_count == 4'd0 && num_retired == 2'd0));
                can_disp1 = !base_conflict(fe_uop1,pending_base | base_mask(fe_uop0)) && admit[1] && can_disp0 &&
                            !is_serializing(fe_uop0) && !it_is_active(cpsr_it) && !blocks_rename(fe_uop0) && ((int'(rob_count) - int'(num_retired)) <= DEPTH-2) &&
                            slot1_fetch_valid && !is_serializing(fe_uop1) &&
                            !bp_pred_taken0 && (fe_uop0.uclass != UOP_BX);

                if (can_disp0) begin
                    logic [31:0] spec_next0, spec_next1;
                    rob_entry_t  ne0, ne1;

                    spec_next0 = bp_pred_taken0 ? bp_pred_target0 : (ras_ret0 ? ras_top_pc : pc_slot1);
                    spec_next1 = bp_pred_taken1 ? bp_pred_target1 : (ras_ret1 ? ras_top_pc : pc_after_s1);
                    num_dispatched = can_disp1 ? 2'd2 : 2'd1;
                    fetch_pc       <= can_disp1 ? spec_next1 : spec_next0;
                    if (PERFORMANCE) begin
                        if (fe_uop0.branch_link) begin
                            ras_push0    <= 1'b1;
                            ras_push0_pc <= pc_slot1;
                            ras_push0_t  <= cpsr_t;
                        end else if (ras_ret0) begin
                            ras_pop0 <= 1'b1;
                        end
                        if (can_disp1) begin
                            if (fe_uop1.branch_link) begin
                                ras_push1    <= 1'b1;
                                ras_push1_pc <= pc_after_s1;
                                ras_push1_t  <= cpsr_t;
                            end else if (ras_ret1) begin
                                ras_pop1 <= 1'b1;
                            end
                        end
                    end

                    // ---------------- Slot 0 Rename & Dispatch ----------------
                    ne0         = '0;
                    ne0.busy    = 1'b1;
                    ne0.uop     = fe_uop0;
                    ne0.seq_pc  = pc_slot1;
                    ne0.pred_pc = spec_next0;
                    ne0.dir_key = pred0;

                    // Slot 0 Rn
                    if (fe_uop0.rn == 4'd15) begin
                        ne0.rn_rdy = 1'b1;
                        ne0.rn_val = (cpsr_t && (fe_uop0.uclass == UOP_LOAD ||
                                                 (fe_uop0.uclass == UOP_ALU && fe_uop0.alu_op == ALU_ADD) ||
                                                 (fe_uop0.uclass == UOP_VFP && fe_uop0.vfp_op == VFP_LDR_32) ||
                                                 (fe_uop0.uclass == UOP_MULTI_MEM && fe_uop0.sub_op[3:2] == 2'b11))) ?
                                     ((fetch_pc + 32'd4) & 32'hFFFF_FFFC) : (fetch_pc + (cpsr_t ? 32'd4 : 32'd8));
                    end else if (rat_v[fe_uop0.rn]) begin
                        logic [RW-1:0] t; t = rat_tag[fe_uop0.rn];
                        if (rat_hi[fe_uop0.rn]) begin
                            ne0.rn_hi = 1'b1;
                            if (cdb3_hi_v && t == cdb3_hi_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb3_hi_val; end
                            else if (rob[t].wb_rdy)            begin ne0.rn_rdy = 1'b1; ne0.rn_val = rob[t].res_hi; end
                            else                               begin ne0.rn_rdy = 1'b0; ne0.rn_tag = t; end
                        end else begin
                            if (cdb0_v && t == cdb0_tag)      begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb0_val; end
                            else if (narrow_v[0] && t == narrow_idx[0])      begin ne0.rn_rdy = 1'b1; ne0.rn_val = narrow_val[0]; end
                            else if (narrow_v[1] && t == narrow_idx[1])      begin ne0.rn_rdy = 1'b1; ne0.rn_val = narrow_val[1]; end
                            else if (cdb1_v && t == cdb1_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb1_val; end
                            else if (cdb2_v && t == cdb2_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb2_val; end
                            else if (cdb3_v && t == cdb3_tag) begin ne0.rn_rdy = 1'b1; ne0.rn_val = cdb3_val; end
                            else if (rob[t].ready)            begin ne0.rn_rdy = 1'b1; ne0.rn_val = rob[t].res_lo; end
                            else                              begin ne0.rn_rdy = 1'b0; ne0.rn_tag = t; end
                        end
                    end else begin
                        ne0.rn_rdy = 1'b1;
                        ne0.rn_val = read_banked_gpr(fe_uop0.rn, cpsr_mode, cpsr_t, fetch_pc);
                    end

                    // Slot 0 Rm / VFP Vm & Ra / VFP Vd & VFP Vn (32-bit & 64-bit)
                    if (u_uses_vfp(fe_uop0)) begin
                        logic vn64, vm64, vd64;
                        logic [4:0] vn_lo, vn_hi_r, vm_lo, vm_hi_r, vd_lo, vd_hi_r;
                        vn64    = (fe_uop0.uclass == FP_EXT) && fe_uop0.sysm[5];
                        vm64    = (fe_uop0.uclass == FP_EXT) && fe_uop0.sub_op[1];
                        vd64    = vfp_is_str64(fe_uop0) || ((fe_uop0.uclass == FP_EXT) && fe_uop0.sub_op[2]);
                        vn_lo   = vn64 ? {fe_uop0.vfp_vn[4:1], 1'b0} : fe_uop0.vfp_vn;
                        vn_hi_r = {fe_uop0.vfp_vn[4:1], 1'b1};
                        vm_lo   = vm64 ? {fe_uop0.vfp_vm[4:1], 1'b0} : fe_uop0.vfp_vm;
                        vm_hi_r = {fe_uop0.vfp_vm[4:1], 1'b1};
                        vd_lo   = vd64 ? {fe_uop0.vfp_vd[4:1], 1'b0} : fe_uop0.vfp_vd;
                        vd_hi_r = {fe_uop0.vfp_vd[4:1], 1'b1};
                        ne0.vn_rdy = 1'b1; ne0.vn2_rdy = 1'b1;
                        ne0.rm_rdy = 1'b1; ne0.rm2_rdy = 1'b1;
                        ne0.ra_rdy = 1'b1; ne0.ra2_rdy = 1'b1;
                        if (fp_reads_vn(fe_uop0)) begin
                            if (vrat_v[vn_lo]) begin
                                logic [RW-1:0] t; logic h; t = vrat_tag[vn_lo]; h = vrat_hi[vn_lo]; ne0.vn_hi = h;
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.vn_rdy = 1'b1; ne0.vn_val = h ? cdb2_hi_val : cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.vn_rdy = 1'b1; ne0.vn_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.vn_rdy = 1'b1; ne0.vn_val = h ? cdb4_hi_val : cdb4_val; end
                                else if (rob[t].ready)                begin ne0.vn_rdy = 1'b1; ne0.vn_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                else                                  begin ne0.vn_rdy = 1'b0; ne0.vn_tag = t; end
                            end else begin ne0.vn_rdy = 1'b1; ne0.vn_val = vfp_s[vn_lo]; end
                            if (vn64) begin
                                if (vrat_v[vn_hi_r]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vn_hi_r]; h = vrat_hi[vn_hi_r]; ne0.vn2_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.vn2_rdy = 1'b1; ne0.vn2_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.vn2_rdy = 1'b1; ne0.vn2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.vn2_rdy = 1'b1; ne0.vn2_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne0.vn2_rdy = 1'b1; ne0.vn2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne0.vn2_rdy = 1'b0; ne0.vn2_tag = t; end
                                end else begin ne0.vn2_rdy = 1'b1; ne0.vn2_val = vfp_s[vn_hi_r]; end
                            end
                        end
                        if (fp_reads_vm(fe_uop0)) begin
                            if (vrat_v[vm_lo]) begin
                                logic [RW-1:0] t; logic h; t = vrat_tag[vm_lo]; h = vrat_hi[vm_lo]; ne0.rm_hi = h;
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.rm_rdy = 1'b1; ne0.rm_val = h ? cdb2_hi_val : cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = h ? cdb4_hi_val : cdb4_val; end
                                else if (rob[t].ready)                begin ne0.rm_rdy = 1'b1; ne0.rm_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                else                                  begin ne0.rm_rdy = 1'b0; ne0.rm_tag = t; end
                            end else begin ne0.rm_rdy = 1'b1; ne0.rm_val = vfp_s[vm_lo]; end
                            if (vm64) begin
                                if (vrat_v[vm_hi_r]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vm_hi_r]; h = vrat_hi[vm_hi_r]; ne0.rm2_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.rm2_rdy = 1'b1; ne0.rm2_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.rm2_rdy = 1'b1; ne0.rm2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.rm2_rdy = 1'b1; ne0.rm2_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne0.rm2_rdy = 1'b1; ne0.rm2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne0.rm2_rdy = 1'b0; ne0.rm2_tag = t; end
                                end else begin ne0.rm2_rdy = 1'b1; ne0.rm2_val = vfp_s[vm_hi_r]; end
                            end
                        end
                        if (fp_reads_vd(fe_uop0)) begin
                            if (vrat_v[vd_lo]) begin
                                logic [RW-1:0] t; logic h; t = vrat_tag[vd_lo]; h = vrat_hi[vd_lo]; ne0.ra_hi = h;
                                if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.ra_rdy = 1'b1; ne0.ra_val = h ? cdb2_hi_val : cdb2_val; end
                                else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = h ? cdb4_hi_val : cdb4_val; end
                                else if (rob[t].ready)                begin ne0.ra_rdy = 1'b1; ne0.ra_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                else                                  begin ne0.ra_rdy = 1'b0; ne0.ra_tag = t; end
                            end else begin ne0.ra_rdy = 1'b1; ne0.ra_val = vfp_s[vd_lo]; end
                            if (vd64) begin
                                if (vrat_v[vd_hi_r]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vd_hi_r]; h = vrat_hi[vd_hi_r]; ne0.ra2_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne0.ra2_rdy = 1'b1; ne0.ra2_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne0.ra2_rdy = 1'b1; ne0.ra2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne0.ra2_rdy = 1'b1; ne0.ra2_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne0.ra2_rdy = 1'b1; ne0.ra2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne0.ra2_rdy = 1'b0; ne0.ra2_tag = t; end
                                end else begin ne0.ra2_rdy = 1'b1; ne0.ra2_val = vfp_s[vd_hi_r]; end
                            end
                        end
                    end else begin
                        ne0.vn_rdy = 1'b1; ne0.vn2_rdy = 1'b1; ne0.rm2_rdy = 1'b1; ne0.ra2_rdy = 1'b1;
                        if (fe_uop0.use_imm) begin
                            ne0.rm_rdy = 1'b1; ne0.rm_val = fe_uop0.imm32;
                        end else if (fe_uop0.rm == 4'd15) begin
                            ne0.rm_rdy = 1'b1; ne0.rm_val = fetch_pc + (cpsr_t ? 32'd4 : 32'd8);
                        end else if (rat_v[fe_uop0.rm]) begin
                            logic [RW-1:0] t; t = rat_tag[fe_uop0.rm];
                            if (rat_hi[fe_uop0.rm]) begin
                                ne0.rm_hi = 1'b1;
                                if (cdb3_hi_v && t == cdb3_hi_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb3_hi_val; end
                                else if (rob[t].wb_rdy)            begin ne0.rm_rdy = 1'b1; ne0.rm_val = rob[t].res_hi; end
                                else                               begin ne0.rm_rdy = 1'b0; ne0.rm_tag = t; end
                            end else begin
                                if (cdb0_v && t == cdb0_tag)      begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb0_val; end
                                else if (narrow_v[0] && t == narrow_idx[0])      begin ne0.rm_rdy = 1'b1; ne0.rm_val = narrow_val[0]; end
                                else if (narrow_v[1] && t == narrow_idx[1])      begin ne0.rm_rdy = 1'b1; ne0.rm_val = narrow_val[1]; end
                                else if (cdb1_v && t == cdb1_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb1_val; end
                                else if (cdb2_v && t == cdb2_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb2_val; end
                                else if (cdb3_v && t == cdb3_tag) begin ne0.rm_rdy = 1'b1; ne0.rm_val = cdb3_val; end
                                else if (rob[t].ready)            begin ne0.rm_rdy = 1'b1; ne0.rm_val = rob[t].res_lo; end
                                else                              begin ne0.rm_rdy = 1'b0; ne0.rm_tag = t; end
                            end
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
                                logic [RW-1:0] t; t = rat_tag[ra0];
                                if (rat_hi[ra0]) begin
                                    ne0.ra_hi = 1'b1;
                                    if (cdb3_hi_v && t == cdb3_hi_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb3_hi_val; end
                                    else if (rob[t].wb_rdy)            begin ne0.ra_rdy = 1'b1; ne0.ra_val = rob[t].res_hi; end
                                    else                               begin ne0.ra_rdy = 1'b0; ne0.ra_tag = t; end
                                end else begin
                                    if (cdb0_v && t == cdb0_tag)      begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb0_val; end
                                    else if (narrow_v[0] && t == narrow_idx[0])      begin ne0.ra_rdy = 1'b1; ne0.ra_val = narrow_val[0]; end
                                    else if (narrow_v[1] && t == narrow_idx[1])      begin ne0.ra_rdy = 1'b1; ne0.ra_val = narrow_val[1]; end
                                    else if (cdb1_v && t == cdb1_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb1_val; end
                                    else if (cdb2_v && t == cdb2_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb2_val; end
                                    else if (cdb3_v && t == cdb3_tag) begin ne0.ra_rdy = 1'b1; ne0.ra_val = cdb3_val; end
                                    else if (rob[t].ready)            begin ne0.ra_rdy = 1'b1; ne0.ra_val = rob[t].res_lo; end
                                    else                              begin ne0.ra_rdy = 1'b0; ne0.ra_tag = t; end
                                end
                            end else begin
                                ne0.ra_rdy = 1'b1;
                                ne0.ra_val = read_banked_gpr(ra0, cpsr_mode, cpsr_t, fetch_pc);
                            end
                        end
                    end

                    // Slot 0 Flags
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

                    if (fe_uop0.rd_write && fe_uop0.rd < 4'd15) begin rat_v[fe_uop0.rd] <= 1'b1; rat_tag[fe_uop0.rd] <= tail0; rat_hi[fe_uop0.rd] <= 1'b0; end
                    if (wb_renamable(fe_uop0)) begin rat_v[fe_uop0.rn] <= 1'b1; rat_tag[fe_uop0.rn] <= tail0; rat_hi[fe_uop0.rn] <= 1'b1; end
                    if (fe_uop0.uclass == UOP_MULL && fe_uop0.ra < 4'd15) begin rat_v[fe_uop0.ra] <= 1'b1; rat_tag[fe_uop0.ra] <= tail0; rat_hi[fe_uop0.ra] <= 1'b0; end
                    if (fe_uop0.branch_link) begin rat_v[14] <= 1'b1; rat_tag[14] <= tail0; rat_hi[14] <= 1'b0; end
                    if (u_writes_vfp64(fe_uop0)) begin
                        vrat_v[{fe_uop0.vfp_vd[4:1],1'b0}] <= 1'b1; vrat_tag[{fe_uop0.vfp_vd[4:1],1'b0}] <= tail0; vrat_hi[{fe_uop0.vfp_vd[4:1],1'b0}] <= 1'b0;
                        vrat_v[{fe_uop0.vfp_vd[4:1],1'b1}] <= 1'b1; vrat_tag[{fe_uop0.vfp_vd[4:1],1'b1}] <= tail0; vrat_hi[{fe_uop0.vfp_vd[4:1],1'b1}] <= 1'b1;
                    end else if (u_writes_vfp32(fe_uop0)) begin
                        vrat_v[fe_uop0.vfp_vd] <= 1'b1; vrat_tag[fe_uop0.vfp_vd] <= tail0; vrat_hi[fe_uop0.vfp_vd] <= 1'b0;
                    end
                    if (fe_uop0.set_flags) begin frat_v <= 1'b1; frat_tag <= tail0; end

                    // ---------------- Slot 1 Co-Rename & Co-Dispatch (2.00 Peak IPC!) ----------------
                    if (can_disp1) begin
                        ne1         = '0;
                        ne1.busy    = 1'b1;
                        ne1.uop     = fe_uop1;
                        ne1.seq_pc  = pc_after_s1;
                        ne1.pred_pc = spec_next1;
                    ne1.dir_key = pred1;

                        // Slot 1 Rn (with intra-pair Slot 0 bypass check!)
                        if (fe_uop1.rn == 4'd15) begin
                            ne1.rn_rdy = 1'b1;
                            ne1.rn_val = (cpsr_t && (fe_uop1.uclass == UOP_LOAD ||
                                                     (fe_uop1.uclass == UOP_ALU && fe_uop1.alu_op == ALU_ADD) ||
                                                     (fe_uop1.uclass == UOP_VFP && fe_uop1.vfp_op == VFP_LDR_32) ||
                                                     (fe_uop1.uclass == UOP_MULTI_MEM && fe_uop1.sub_op[3:2] == 2'b11))) ?
                                         ((pc_slot1 + 32'd4) & 32'hFFFF_FFFC) : (pc_slot1 + (cpsr_t ? 32'd4 : 32'd8));
                        end else if (u_writes_gpr(fe_uop0, fe_uop1.rn)) begin
                            ne1.rn_rdy = 1'b0; ne1.rn_tag = tail0; ne1.rn_hi = 1'b0;
                        end else if (u_writes_gpr_hi(fe_uop0, fe_uop1.rn)) begin
                            ne1.rn_rdy = 1'b0; ne1.rn_tag = tail0; ne1.rn_hi = 1'b1;
                        end else if (rat_v[fe_uop1.rn]) begin
                            logic [RW-1:0] t; t = rat_tag[fe_uop1.rn];
                            if (rat_hi[fe_uop1.rn]) begin
                                ne1.rn_hi = 1'b1;
                                if (cdb3_hi_v && t == cdb3_hi_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb3_hi_val; end
                                else if (rob[t].wb_rdy)            begin ne1.rn_rdy = 1'b1; ne1.rn_val = rob[t].res_hi; end
                                else                               begin ne1.rn_rdy = 1'b0; ne1.rn_tag = t; end
                            end else begin
                                if (cdb0_v && t == cdb0_tag)      begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb0_val; end
                                else if (narrow_v[0] && t == narrow_idx[0])      begin ne1.rn_rdy = 1'b1; ne1.rn_val = narrow_val[0]; end
                                else if (narrow_v[1] && t == narrow_idx[1])      begin ne1.rn_rdy = 1'b1; ne1.rn_val = narrow_val[1]; end
                                else if (cdb1_v && t == cdb1_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb1_val; end
                                else if (cdb2_v && t == cdb2_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb2_val; end
                                else if (cdb3_v && t == cdb3_tag) begin ne1.rn_rdy = 1'b1; ne1.rn_val = cdb3_val; end
                                else if (rob[t].ready)            begin ne1.rn_rdy = 1'b1; ne1.rn_val = rob[t].res_lo; end
                                else                              begin ne1.rn_rdy = 1'b0; ne1.rn_tag = t; end
                            end
                        end else begin
                            ne1.rn_rdy = 1'b1;
                            ne1.rn_val = read_banked_gpr(fe_uop1.rn, cpsr_mode, cpsr_t, pc_slot1);
                        end

                        // Slot 1 Rm / VFP Vm & Ra / VFP Vd & VFP Vn (32-bit & 64-bit)
                        if (u_uses_vfp(fe_uop1)) begin
                            logic vn64, vm64, vd64;
                            logic [4:0] vn_lo, vn_hi_r, vm_lo, vm_hi_r, vd_lo, vd_hi_r;
                            vn64    = (fe_uop1.uclass == FP_EXT) && fe_uop1.sysm[5];
                            vm64    = (fe_uop1.uclass == FP_EXT) && fe_uop1.sub_op[1];
                            vd64    = vfp_is_str64(fe_uop1) || ((fe_uop1.uclass == FP_EXT) && fe_uop1.sub_op[2]);
                            vn_lo   = vn64 ? {fe_uop1.vfp_vn[4:1], 1'b0} : fe_uop1.vfp_vn;
                            vn_hi_r = {fe_uop1.vfp_vn[4:1], 1'b1};
                            vm_lo   = vm64 ? {fe_uop1.vfp_vm[4:1], 1'b0} : fe_uop1.vfp_vm;
                            vm_hi_r = {fe_uop1.vfp_vm[4:1], 1'b1};
                            vd_lo   = vd64 ? {fe_uop1.vfp_vd[4:1], 1'b0} : fe_uop1.vfp_vd;
                            vd_hi_r = {fe_uop1.vfp_vd[4:1], 1'b1};
                            ne1.vn_rdy = 1'b1; ne1.vn2_rdy = 1'b1;
                            ne1.rm_rdy = 1'b1; ne1.rm2_rdy = 1'b1;
                            ne1.ra_rdy = 1'b1; ne1.ra2_rdy = 1'b1;
                            if (fp_reads_vn(fe_uop1)) begin
                                if (u_writes_vfp(fe_uop0, vn_lo)) begin
                                    ne1.vn_rdy = 1'b0; ne1.vn_tag = tail0; ne1.vn_hi = u_writes_vfp_hi(fe_uop0, vn_lo);
                                end else if (vrat_v[vn_lo]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vn_lo]; h = vrat_hi[vn_lo]; ne1.vn_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.vn_rdy = 1'b1; ne1.vn_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.vn_rdy = 1'b1; ne1.vn_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.vn_rdy = 1'b1; ne1.vn_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne1.vn_rdy = 1'b1; ne1.vn_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne1.vn_rdy = 1'b0; ne1.vn_tag = t; end
                                end else begin ne1.vn_rdy = 1'b1; ne1.vn_val = vfp_s[vn_lo]; end
                                if (vn64) begin
                                    if (u_writes_vfp(fe_uop0, vn_hi_r)) begin
                                        ne1.vn2_rdy = 1'b0; ne1.vn2_tag = tail0; ne1.vn2_hi = u_writes_vfp_hi(fe_uop0, vn_hi_r);
                                    end else if (vrat_v[vn_hi_r]) begin
                                        logic [RW-1:0] t; logic h; t = vrat_tag[vn_hi_r]; h = vrat_hi[vn_hi_r]; ne1.vn2_hi = h;
                                        if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.vn2_rdy = 1'b1; ne1.vn2_val = h ? cdb2_hi_val : cdb2_val; end
                                        else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.vn2_rdy = 1'b1; ne1.vn2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                        else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.vn2_rdy = 1'b1; ne1.vn2_val = h ? cdb4_hi_val : cdb4_val; end
                                        else if (rob[t].ready)                begin ne1.vn2_rdy = 1'b1; ne1.vn2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                        else                                  begin ne1.vn2_rdy = 1'b0; ne1.vn2_tag = t; end
                                    end else begin ne1.vn2_rdy = 1'b1; ne1.vn2_val = vfp_s[vn_hi_r]; end
                                end
                            end
                            if (fp_reads_vm(fe_uop1)) begin
                                if (u_writes_vfp(fe_uop0, vm_lo)) begin
                                    ne1.rm_rdy = 1'b0; ne1.rm_tag = tail0; ne1.rm_hi = u_writes_vfp_hi(fe_uop0, vm_lo);
                                end else if (vrat_v[vm_lo]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vm_lo]; h = vrat_hi[vm_lo]; ne1.rm_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.rm_rdy = 1'b1; ne1.rm_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne1.rm_rdy = 1'b1; ne1.rm_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne1.rm_rdy = 1'b0; ne1.rm_tag = t; end
                                end else begin ne1.rm_rdy = 1'b1; ne1.rm_val = vfp_s[vm_lo]; end
                                if (vm64) begin
                                    if (u_writes_vfp(fe_uop0, vm_hi_r)) begin
                                        ne1.rm2_rdy = 1'b0; ne1.rm2_tag = tail0; ne1.rm2_hi = u_writes_vfp_hi(fe_uop0, vm_hi_r);
                                    end else if (vrat_v[vm_hi_r]) begin
                                        logic [RW-1:0] t; logic h; t = vrat_tag[vm_hi_r]; h = vrat_hi[vm_hi_r]; ne1.rm2_hi = h;
                                        if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.rm2_rdy = 1'b1; ne1.rm2_val = h ? cdb2_hi_val : cdb2_val; end
                                        else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.rm2_rdy = 1'b1; ne1.rm2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                        else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.rm2_rdy = 1'b1; ne1.rm2_val = h ? cdb4_hi_val : cdb4_val; end
                                        else if (rob[t].ready)                begin ne1.rm2_rdy = 1'b1; ne1.rm2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                        else                                  begin ne1.rm2_rdy = 1'b0; ne1.rm2_tag = t; end
                                    end else begin ne1.rm2_rdy = 1'b1; ne1.rm2_val = vfp_s[vm_hi_r]; end
                                end
                            end
                            if (fp_reads_vd(fe_uop1)) begin
                                if (u_writes_vfp(fe_uop0, vd_lo)) begin
                                    ne1.ra_rdy = 1'b0; ne1.ra_tag = tail0; ne1.ra_hi = u_writes_vfp_hi(fe_uop0, vd_lo);
                                end else if (vrat_v[vd_lo]) begin
                                    logic [RW-1:0] t; logic h; t = vrat_tag[vd_lo]; h = vrat_hi[vd_lo]; ne1.ra_hi = h;
                                    if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.ra_rdy = 1'b1; ne1.ra_val = h ? cdb2_hi_val : cdb2_val; end
                                    else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                    else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = h ? cdb4_hi_val : cdb4_val; end
                                    else if (rob[t].ready)                begin ne1.ra_rdy = 1'b1; ne1.ra_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                    else                                  begin ne1.ra_rdy = 1'b0; ne1.ra_tag = t; end
                                end else begin ne1.ra_rdy = 1'b1; ne1.ra_val = vfp_s[vd_lo]; end
                                if (vd64) begin
                                    if (u_writes_vfp(fe_uop0, vd_hi_r)) begin
                                        ne1.ra2_rdy = 1'b0; ne1.ra2_tag = tail0; ne1.ra2_hi = u_writes_vfp_hi(fe_uop0, vd_hi_r);
                                    end else if (vrat_v[vd_hi_r]) begin
                                        logic [RW-1:0] t; logic h; t = vrat_tag[vd_hi_r]; h = vrat_hi[vd_hi_r]; ne1.ra2_hi = h;
                                        if (cdb2_vfp_v && t == cdb2_tag)      begin ne1.ra2_rdy = 1'b1; ne1.ra2_val = h ? cdb2_hi_val : cdb2_val; end
                                        else if (cdb3_vfp_v && t == cdb3_tag) begin ne1.ra2_rdy = 1'b1; ne1.ra2_val = h ? cdb3_vfp_hi_val : cdb3_val; end
                                        else if (cdb4_vfp_v && t == cdb4_tag) begin ne1.ra2_rdy = 1'b1; ne1.ra2_val = h ? cdb4_hi_val : cdb4_val; end
                                        else if (rob[t].ready)                begin ne1.ra2_rdy = 1'b1; ne1.ra2_val = h ? rob[t].res_hi : rob[t].res_lo; end
                                        else                                  begin ne1.ra2_rdy = 1'b0; ne1.ra2_tag = t; end
                                    end else begin ne1.ra2_rdy = 1'b1; ne1.ra2_val = vfp_s[vd_hi_r]; end
                                end
                            end
                        end else begin
                            ne1.vn_rdy = 1'b1; ne1.vn2_rdy = 1'b1; ne1.rm2_rdy = 1'b1; ne1.ra2_rdy = 1'b1;
                            if (fe_uop1.use_imm) begin
                                ne1.rm_rdy = 1'b1; ne1.rm_val = fe_uop1.imm32;
                            end else if (fe_uop1.rm == 4'd15) begin
                                ne1.rm_rdy = 1'b1; ne1.rm_val = pc_slot1 + (cpsr_t ? 32'd4 : 32'd8);
                            end else if (u_writes_gpr(fe_uop0, fe_uop1.rm)) begin
                                ne1.rm_rdy = 1'b0; ne1.rm_tag = tail0; ne1.rm_hi = 1'b0;
                            end else if (u_writes_gpr_hi(fe_uop0, fe_uop1.rm)) begin
                                ne1.rm_rdy = 1'b0; ne1.rm_tag = tail0; ne1.rm_hi = 1'b1;
                            end else if (rat_v[fe_uop1.rm]) begin
                                logic [RW-1:0] t; t = rat_tag[fe_uop1.rm];
                                if (rat_hi[fe_uop1.rm]) begin
                                    ne1.rm_hi = 1'b1;
                                    if (cdb3_hi_v && t == cdb3_hi_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb3_hi_val; end
                                    else if (rob[t].wb_rdy)            begin ne1.rm_rdy = 1'b1; ne1.rm_val = rob[t].res_hi; end
                                    else                               begin ne1.rm_rdy = 1'b0; ne1.rm_tag = t; end
                                end else begin
                                    if (cdb0_v && t == cdb0_tag)      begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb0_val; end
                                    else if (narrow_v[0] && t == narrow_idx[0])      begin ne1.rm_rdy = 1'b1; ne1.rm_val = narrow_val[0]; end
                                    else if (narrow_v[1] && t == narrow_idx[1])      begin ne1.rm_rdy = 1'b1; ne1.rm_val = narrow_val[1]; end
                                    else if (cdb1_v && t == cdb1_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb1_val; end
                                    else if (cdb2_v && t == cdb2_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb2_val; end
                                    else if (cdb3_v && t == cdb3_tag) begin ne1.rm_rdy = 1'b1; ne1.rm_val = cdb3_val; end
                                    else if (rob[t].ready)            begin ne1.rm_rdy = 1'b1; ne1.rm_val = rob[t].res_lo; end
                                    else                              begin ne1.rm_rdy = 1'b0; ne1.rm_tag = t; end
                                end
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
                                    ne1.ra_rdy = 1'b0; ne1.ra_tag = tail0; ne1.ra_hi = 1'b0;
                                end else if (u_writes_gpr_hi(fe_uop0, ra1)) begin
                                    ne1.ra_rdy = 1'b0; ne1.ra_tag = tail0; ne1.ra_hi = 1'b1;
                                end else if (rat_v[ra1]) begin
                                    logic [RW-1:0] t; t = rat_tag[ra1];
                                    if (rat_hi[ra1]) begin
                                        ne1.ra_hi = 1'b1;
                                        if (cdb3_hi_v && t == cdb3_hi_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb3_hi_val; end
                                        else if (rob[t].wb_rdy)            begin ne1.ra_rdy = 1'b1; ne1.ra_val = rob[t].res_hi; end
                                        else                               begin ne1.ra_rdy = 1'b0; ne1.ra_tag = t; end
                                    end else begin
                                        if (cdb0_v && t == cdb0_tag)      begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb0_val; end
                                        else if (narrow_v[0] && t == narrow_idx[0])      begin ne1.ra_rdy = 1'b1; ne1.ra_val = narrow_val[0]; end
                                        else if (narrow_v[1] && t == narrow_idx[1])      begin ne1.ra_rdy = 1'b1; ne1.ra_val = narrow_val[1]; end
                                        else if (cdb1_v && t == cdb1_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb1_val; end
                                        else if (cdb2_v && t == cdb2_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb2_val; end
                                        else if (cdb3_v && t == cdb3_tag) begin ne1.ra_rdy = 1'b1; ne1.ra_val = cdb3_val; end
                                        else if (rob[t].ready)            begin ne1.ra_rdy = 1'b1; ne1.ra_val = rob[t].res_lo; end
                                        else                              begin ne1.ra_rdy = 1'b0; ne1.ra_tag = t; end
                                    end
                                end else begin
                                    ne1.ra_rdy = 1'b1;
                                    ne1.ra_val = read_banked_gpr(ra1, cpsr_mode, cpsr_t, pc_slot1);
                                end
                            end
                        end

                        // Slot 1 Flags (checks Slot 0 flag modification first!)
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

                        if (fe_uop1.rd_write && fe_uop1.rd < 4'd15) begin rat_v[fe_uop1.rd] <= 1'b1; rat_tag[fe_uop1.rd] <= tail1; rat_hi[fe_uop1.rd] <= 1'b0; end
                        if (wb_renamable(fe_uop1)) begin rat_v[fe_uop1.rn] <= 1'b1; rat_tag[fe_uop1.rn] <= tail1; rat_hi[fe_uop1.rn] <= 1'b1; end
                        if (fe_uop1.uclass == UOP_MULL && fe_uop1.ra < 4'd15) begin rat_v[fe_uop1.ra] <= 1'b1; rat_tag[fe_uop1.ra] <= tail1; rat_hi[fe_uop1.ra] <= 1'b0; end
                        if (fe_uop1.branch_link) begin rat_v[14] <= 1'b1; rat_tag[14] <= tail1; rat_hi[14] <= 1'b0; end
                        if (u_writes_vfp64(fe_uop1)) begin
                            vrat_v[{fe_uop1.vfp_vd[4:1],1'b0}] <= 1'b1; vrat_tag[{fe_uop1.vfp_vd[4:1],1'b0}] <= tail1; vrat_hi[{fe_uop1.vfp_vd[4:1],1'b0}] <= 1'b0;
                            vrat_v[{fe_uop1.vfp_vd[4:1],1'b1}] <= 1'b1; vrat_tag[{fe_uop1.vfp_vd[4:1],1'b1}] <= tail1; vrat_hi[{fe_uop1.vfp_vd[4:1],1'b1}] <= 1'b1;
                        end else if (u_writes_vfp32(fe_uop1)) begin
                            vrat_v[fe_uop1.vfp_vd] <= 1'b1; vrat_tag[fe_uop1.vfp_vd] <= tail1; vrat_hi[fe_uop1.vfp_vd] <= 1'b0;
                        end
                        if (fe_uop1.set_flags) begin frat_v <= 1'b1; frat_tag <= tail1; end

                        // General Ultra 3rd/4th lane rename & dispatch (respects page boundary & slot4 branch rule).
                        if (ULTRA && !cpsr_t && fetch_pc[11:0]<=12'hff0 &&
                            !bp_pred_taken0 && !bp_pred_taken1 && !ras_ret0 && !ras_ret1 &&
                            (fe_uop0.uclass != UOP_BX) && (fe_uop1.uclass != UOP_BX) &&
                            !blocks_rename(fe_uop0) && !blocks_rename(fe_uop1) &&
                            (extra_uop[1].uclass != UOP_BRANCH) && wide_slot_ok(extra_uop[0])) begin
                            for (int j=0;j<2;j++) begin
                                logic [RW-1:0] dest;
                                rob_entry_t entry;
                                dest = rob_tail + RW'(j+2);
                                if (admit[j+2] && num_dispatched==j+2 && ((int'(rob_count) - int'(num_retired))+j+3)<=DEPTH &&
                                    !base_conflict(extra_uop[j], pending_base | base_mask(fe_uop0) | base_mask(fe_uop1)) &&
                                    wide_slot_ok(extra_uop[j])) begin
                                    entry = '0;
                                    entry.busy = 1'b1;
                                    entry.uop = extra_uop[j];
                                    entry.seq_pc = fetch_pc + (j+3)*4;
                                    entry.pred_pc = entry.seq_pc;
                                    entry.vn_rdy  = 1'b1; entry.vn2_rdy = 1'b1;
                                    entry.rm_rdy  = 1'b1; entry.rm2_rdy = 1'b1;
                                    entry.ra_rdy  = 1'b1; entry.ra2_rdy = 1'b1;
                                    for (int src=0;src<3;src++) begin
                                        logic [3:0] regno;
                                        logic [RW-1:0] tag_id;
                                        logic rdy, rhi, need_reg;
                                        logic [31:0] val;
                                        if (src == 0) begin
                                            regno = entry.uop.rn; need_reg = 1'b1;
                                        end else if (src == 1) begin
                                            regno = entry.uop.rm; need_reg = !u_uses_vfp(entry.uop) && !entry.uop.use_imm;
                                        end else begin
                                            regno = entry.uop.ra;
                                            need_reg = !u_uses_vfp(entry.uop) && ((entry.uop.uclass inside {UOP_STORE, UOP_MUL, UOP_BITFIELD}) || entry.uop.sh_by_reg);
                                        end
                                        rdy = 1'b1; rhi = 1'b0; val = (src == 1 && !u_uses_vfp(entry.uop) && entry.uop.use_imm) ? entry.uop.imm32 : 32'd0; tag_id = '0;
                                        if (need_reg) begin
                                            if (regno == 4'd15) begin
                                                val = entry.uop.pc + 32'd8; rdy = 1'b1;
                                            end else begin
                                                val = read_banked_gpr(regno,cpsr_mode,1'b0,entry.uop.pc);
                                                if (rat_v[regno]) begin
                                                    tag_id = rat_tag[regno];
                                                    if (rat_hi[regno]) begin
                                                        rhi = 1'b1;
                                                        rdy = rob[tag_id].wb_rdy;
                                                        val = rob[tag_id].res_hi;
                                                        if (cdb3_hi_v && cdb3_hi_tag==tag_id) begin val=cdb3_hi_val; rdy=1'b1; end
                                                    end else begin
                                                        rdy = rob[tag_id].ready;
                                                        val = rob[tag_id].res_lo;
                                                        if (cdb0_v && cdb0_tag==tag_id) begin val=cdb0_val; rdy=1'b1; end
                                                        if (cdb1_v && cdb1_tag==tag_id) begin val=cdb1_val; rdy=1'b1; end
                                                        if (cdb2_v && cdb2_tag==tag_id) begin val=cdb2_val; rdy=1'b1; end
                                                        if (cdb3_v && cdb3_tag==tag_id) begin val=cdb3_val; rdy=1'b1; end
                                                        for (int n=0;n<2;n++)
                                                            if (narrow_v[n] && narrow_idx[n]==tag_id) begin val=narrow_val[n]; rdy=1'b1; end
                                                    end
                                                end
                                                if (u_writes_gpr(fe_uop0, regno))         begin tag_id=tail0; rdy=1'b0; rhi=1'b0; end
                                                else if (u_writes_gpr_hi(fe_uop0, regno)) begin tag_id=tail0; rdy=1'b0; rhi=1'b1; end
                                                if (u_writes_gpr(fe_uop1, regno))         begin tag_id=tail1; rdy=1'b0; rhi=1'b0; end
                                                else if (u_writes_gpr_hi(fe_uop1, regno)) begin tag_id=tail1; rdy=1'b0; rhi=1'b1; end
                                                if (j==1) begin
                                                    if (u_writes_gpr(extra_uop[0], regno))         begin tag_id=tail0+RW'(2); rdy=1'b0; rhi=1'b0; end
                                                    else if (u_writes_gpr_hi(extra_uop[0], regno)) begin tag_id=tail0+RW'(2); rdy=1'b0; rhi=1'b1; end
                                                end
                                            end
                                        end
                                        if (src==0)      begin entry.rn_rdy=rdy; entry.rn_hi=rhi; entry.rn_val=val; entry.rn_tag=tag_id; end
                                        else if (src==1) begin entry.rm_rdy=rdy; entry.rm_hi=rhi; entry.rm_val=val; entry.rm_tag=tag_id; end
                                        else             begin entry.ra_rdy=rdy; entry.ra_hi=rhi; entry.ra_val=val; entry.ra_tag=tag_id; end
                                    end
                                    // VFP 32/64-bit operand rename for Ultra lanes 2 & 3
                                    if (u_uses_vfp(entry.uop)) begin
                                        logic vn64, vm64, vd64;
                                        vn64 = (entry.uop.uclass == FP_EXT) && entry.uop.sysm[5];
                                        vm64 = (entry.uop.uclass == FP_EXT) && entry.uop.sub_op[1];
                                        vd64 = vfp_is_str64(entry.uop) || ((entry.uop.uclass == FP_EXT) && entry.uop.sub_op[2]);
                                        for (int vs=0; vs<6; vs++) begin
                                            logic need_v, vrdy, vhi;
                                            logic [4:0] sreg;
                                            logic [RW-1:0] vtag;
                                            logic [31:0] vval;
                                            case (vs)
                                                0: begin need_v = fp_reads_vn(entry.uop);          sreg = vn64 ? {entry.uop.vfp_vn[4:1],1'b0} : entry.uop.vfp_vn; end
                                                1: begin need_v = fp_reads_vn(entry.uop) && vn64;  sreg = {entry.uop.vfp_vn[4:1],1'b1}; end
                                                2: begin need_v = fp_reads_vm(entry.uop);          sreg = vm64 ? {entry.uop.vfp_vm[4:1],1'b0} : entry.uop.vfp_vm; end
                                                3: begin need_v = fp_reads_vm(entry.uop) && vm64;  sreg = {entry.uop.vfp_vm[4:1],1'b1}; end
                                                4: begin need_v = fp_reads_vd(entry.uop);          sreg = vd64 ? {entry.uop.vfp_vd[4:1],1'b0} : entry.uop.vfp_vd; end
                                                default: begin need_v = fp_reads_vd(entry.uop) && vd64; sreg = {entry.uop.vfp_vd[4:1],1'b1}; end
                                            endcase
                                            vrdy = 1'b1; vhi = 1'b0; vtag = '0; vval = 32'd0;
                                            if (need_v) begin
                                                vval = vfp_s[sreg];
                                                if (vrat_v[sreg]) begin
                                                    vtag = vrat_tag[sreg]; vhi = vrat_hi[sreg];
                                                    if (cdb2_vfp_v && vtag == cdb2_tag)      begin vrdy = 1'b1; vval = vhi ? cdb2_hi_val : cdb2_val; end
                                                    else if (cdb3_vfp_v && vtag == cdb3_tag) begin vrdy = 1'b1; vval = vhi ? cdb3_vfp_hi_val : cdb3_val; end
                                                    else if (cdb4_vfp_v && vtag == cdb4_tag) begin vrdy = 1'b1; vval = vhi ? cdb4_hi_val : cdb4_val; end
                                                    else if (rob[vtag].ready)                begin vrdy = 1'b1; vval = vhi ? rob[vtag].res_hi : rob[vtag].res_lo; end
                                                    else                                     begin vrdy = 1'b0; end
                                                end
                                                if (u_writes_vfp(fe_uop0, sreg)) begin vtag = tail0; vrdy = 1'b0; vhi = u_writes_vfp_hi(fe_uop0, sreg); end
                                                if (u_writes_vfp(fe_uop1, sreg)) begin vtag = tail1; vrdy = 1'b0; vhi = u_writes_vfp_hi(fe_uop1, sreg); end
                                                if (j==1 && u_writes_vfp(extra_uop[0], sreg)) begin vtag = tail0+RW'(2); vrdy = 1'b0; vhi = u_writes_vfp_hi(extra_uop[0], sreg); end
                                            end
                                            case (vs)
                                                0: begin entry.vn_rdy=vrdy;  entry.vn_hi=vhi;  entry.vn_tag=vtag;  entry.vn_val=vval; end
                                                1: begin entry.vn2_rdy=vrdy; entry.vn2_hi=vhi; entry.vn2_tag=vtag; entry.vn2_val=vval; end
                                                2: begin entry.rm_rdy=vrdy;  entry.rm_hi=vhi;  entry.rm_tag=vtag;  entry.rm_val=vval; end
                                                3: begin entry.rm2_rdy=vrdy; entry.rm2_hi=vhi; entry.rm2_tag=vtag; entry.rm2_val=vval; end
                                                4: begin entry.ra_rdy=vrdy;  entry.ra_hi=vhi;  entry.ra_tag=vtag;  entry.ra_val=vval; end
                                                default: begin entry.ra2_rdy=vrdy; entry.ra2_hi=vhi; entry.ra2_tag=vtag; entry.ra2_val=vval; end
                                            endcase
                                        end
                                    end
                                    // Flags for slot j+2
                                    begin
                                        logic nfj;
                                        nfj = entry.uop.set_flags ||
                                              (entry.uop.uclass == UOP_ALU && ((entry.uop.alu_op inside {ALU_ADC, ALU_SBC, ALU_RSC}) || entry.uop.is_rrx));
                                        if (!nfj) begin
                                            entry.flg_rdy = 1'b1; entry.flg_val = cpsr_nzcv;
                                        end else if (j==1 && extra_uop[0].set_flags) begin
                                            entry.flg_rdy = 1'b0; entry.flg_tag = tail0 + RW'(2);
                                        end else if (fe_uop1.set_flags) begin
                                            entry.flg_rdy = 1'b0; entry.flg_tag = tail1;
                                        end else if (fe_uop0.set_flags) begin
                                            entry.flg_rdy = 1'b0; entry.flg_tag = tail0;
                                        end else if (!frat_v) begin
                                            entry.flg_rdy = 1'b1; entry.flg_val = cpsr_nzcv;
                                        end else begin
                                            if (cdb0_flg_v && frat_tag == cdb0_tag)      begin entry.flg_rdy = 1'b1; entry.flg_val = cdb0_flg; end
                                            else if (cdb1_flg_v && frat_tag == cdb1_tag) begin entry.flg_rdy = 1'b1; entry.flg_val = cdb1_flg; end
                                            else if (cdb2_flg_v && frat_tag == cdb2_tag) begin entry.flg_rdy = 1'b1; entry.flg_val = cdb2_flg; end
                                            else if (rob[frat_tag].ready)                begin entry.flg_rdy = 1'b1; entry.flg_val = rob[frat_tag].res_nzcv; end
                                            else                                         begin entry.flg_rdy = 1'b0; entry.flg_tag = frat_tag; end
                                        end
                                    end
                                    rob[dest] <= entry;
                                    if (entry.uop.rd_write && entry.uop.rd < 4'd15) begin
                                        rat_v[entry.uop.rd] <= 1'b1; rat_tag[entry.uop.rd] <= dest; rat_hi[entry.uop.rd] <= 1'b0;
                                    end
                                    if (wb_renamable(entry.uop)) begin
                                        rat_v[entry.uop.rn] <= 1'b1; rat_tag[entry.uop.rn] <= dest; rat_hi[entry.uop.rn] <= 1'b1;
                                    end
                                    if (u_writes_vfp64(entry.uop)) begin
                                        vrat_v[{entry.uop.vfp_vd[4:1],1'b0}] <= 1'b1; vrat_tag[{entry.uop.vfp_vd[4:1],1'b0}] <= dest; vrat_hi[{entry.uop.vfp_vd[4:1],1'b0}] <= 1'b0;
                                        vrat_v[{entry.uop.vfp_vd[4:1],1'b1}] <= 1'b1; vrat_tag[{entry.uop.vfp_vd[4:1],1'b1}] <= dest; vrat_hi[{entry.uop.vfp_vd[4:1],1'b1}] <= 1'b1;
                                    end else if (u_writes_vfp32(entry.uop)) begin
                                        vrat_v[entry.uop.vfp_vd] <= 1'b1; vrat_tag[entry.uop.vfp_vd] <= dest; vrat_hi[entry.uop.vfp_vd] <= 1'b0;
                                    end
                                    if (entry.uop.set_flags) begin frat_v <= 1'b1; frat_tag <= dest; end
                                    fetch_pc <= entry.seq_pc;
                                    num_dispatched = num_dispatched + 1;
                                end
                            end
                        end
                    end
                end
            end

            if(PERFORMANCE) begin
                for(int q=0;q<4;q++) begin
                    for(int l=0;l<IQ_SIZE;l++) begin
                        logic [RW-1:0] t;
                        t=iq_tag[q][l];
                        if(pipeline_flushed || !rob[t].busy || rob[t].issued || rob[t].ready ||
                            (chosen[q] && winner[q]==t) || (narrow_v[0] && narrow_idx[0]==t) ||
                            (narrow_v[1] && narrow_idx[1]==t))
                            iq_valid[q][l]<=0;
                    end
                end
                for(int j=0;j<4;j++) begin
                    if(j<num_dispatched && !pipeline_flushed) begin
                        steer<=steer_after[j];
                        if(iq_bank[j]<4) begin
                            iq_valid[iq_bank[j][1:0]][iq_slot[j]]<=1;
                            iq_tag[iq_bank[j][1:0]][iq_slot[j]]<=rob_tail+RW'(j);
                        end
                    end
                end
            end
            if(num_dispatched!=0 && buffered(ibus_paddr)) pf_uses<=pf_uses+1;
            if (ULTRA && num_dispatched!=0) begin
                perf_dispatch_packets<=perf_dispatch_packets+1;
                if(num_dispatched==4) perf_quad_packets<=perf_quad_packets+1;
            end
            if (PERFORMANCE && !SMP) begin
                if (OOO_RAM) begin
                    if(rd_valid && rd_ready) misses[rd_id].sent <= 1;
                    for(int m=0;m<NM;m++) begin
                        if(rd_rsp_valid && rd_rsp_ready && rd_rsp_id==MID_W'(m) && misses[m].sent)
                            misses[m].valid <= 0;
                        if(pipeline_flushed) misses[m].killed <= 1;
                    end
                end
                if(pipeline_flushed) begin
                    for(int s=0;s<SB_ENTRIES;s++) sb[s].valid <= 0;
                    sync_ld_pending  <= 1'b0;
                    ldr64_pending    <= 1'b0;
                    ldr64_sram_phase <= 1'b0;
                end else begin
                    if(sb_push) sb[sb_slot] <= {1'b1, 1'b0, ls_st_tag, ls_st_addr, rob[ls_st_tag].ra_val, store_mask};
                    if(sb_push && sb_push2) sb[sb_slot2] <= {1'b1, 1'b1, ls_st_tag, ls_st_addr + 32'd4, rob[ls_st_tag].ra2_val, 4'hF};
                    if(sb_pop) sb[sb_head_slot].valid <= 0;
                    if(head0_sb_pop) sb[sb_h0_slot].valid <= 0;
                    if(head1_sb_pop) sb[sb_h1_slot].valid <= 0;
                    if(head2_sb_pop) sb[sb_h2_slot].valid <= 0;
                    if(head3_sb_pop) sb[sb_h3_slot].valid <= 0;
                    if(OOO_RAM && ld_alloc) begin
                        misses[free_id] <= {3'b100,ls_ld_tag,ls_ld_addr,forward_data,forward_mask};
                        rob[ls_ld_tag].issued <= 1;
                    end
                end
            end
            dispatched_width <= num_dispatched;
            // Update ROB Pointers & Occupancy
            if (!pipeline_flushed) begin
                pending_base <= (pending_base &
                    ~(num_retired!=0 ? base_mask(rob[rob_head].uop) : 16'd0) &
                    ~(num_retired>=2 ? base_mask(rob[rob_head + RW'(1)].uop) : 16'd0)) |
                    (num_dispatched!=0 ? base_mask(fe_uop0) : 16'd0) |
                    (num_dispatched>=2 ? base_mask(fe_uop1) : 16'd0);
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
