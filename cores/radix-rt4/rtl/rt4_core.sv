`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// rt4_core.sv
// Clean-Room Legv7Realtime Real-Time Processor Core ("Leg Radix-RT4")
//
// Architectural & Microarchitectural Features (2026-12-16 Patent-Clear):
// - Dual A32 + T16/T32 Interworking ISA (BX/BLX switches CPSR.T dynamically)
// - Hardware SDIV/UDIV, Saturating DSP (QADD/QSUB/QDADD/QDSUB), CLZ, Bitfields
// - Dual-Issue In-Order Superscalar Execution (Slot 0 + Slot 1 parallel issue
//   when hazard-free, tracked via perf_dual_issues hardware counter)
// - Zero-Wait-State ITCM (Instruction TCM) & DTCM (Data TCM) interfaces
// - 8-Region PMSAv7 Hardware Memory Protection Unit (MPU via CP15 c6/c1)
//   with precise Data Abort / Prefetch Abort exception generation (DFSR/DFAR)
// - Banked Real-Time Register File including fast FIQ banked R8_fiq..R14_fiq
// - Clean-room dual-issue in-order pipeline (zero delayed-lockstep or RMW-ECC retry logic).
////////////////////////////////////////////////////////////////////////////////

module rt4_core
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter logic [31:0] RESET_PC = 32'h0000_0000
)(
    input  logic        clk,
    input  logic        rst_n,

    // 64-bit Dual-Instruction ITCM Interface (2 consecutive 32-bit words at {pc[31:2], 2'b00})
    output logic [31:0] itcm_addr,
    input  logic [31:0] itcm_rdata0, // word at itcm_addr
    input  logic [31:0] itcm_rdata1, // word at itcm_addr + 4

    // Single-Cycle Deterministic Zero-Wait-State DTCM Interface
    output logic [31:0] dtcm_raddr,
    output logic        dtcm_req,
    output logic        dtcm_we,
    output logic [3:0]  dtcm_be,
    output logic [31:0] dtcm_addr,
    output logic [31:0] dtcm_wdata,
    input  logic [31:0] dtcm_rdata,

    // Fast Real-Time Interrupts
    input  logic        ext_fiq,
    input  logic        ext_irq,

    // Hardware Telemetry & Debug Readback
    output logic [31:0] dbg_pc,
    output logic [31:0] dbg_cpsr,
    output logic [31:0] dbg_r0,
    output logic [31:0] dbg_r1,
    output logic [31:0] dbg_r2,
    output logic [31:0] dbg_r3,
    output logic [31:0] dbg_dfsr,
    output logic [31:0] dbg_dfar,
    output logic [31:0] perf_cycles,
    output logic [31:0] perf_instret,
    output logic [31:0] perf_dual_issues,
    output logic [31:0] perf_mpu_aborts
);

    // Banked Architectural Register File
    logic [31:0] usr_r [0:14];
    logic [31:0] fiq_r8, fiq_r9, fiq_r10, fiq_r11, fiq_r12, fiq_sp, fiq_lr; // Fast FIQ banked R8..R14!
    logic [31:0] svc_sp, svc_lr;
    logic [31:0] irq_sp, irq_lr;
    logic [31:0] abt_sp, abt_lr;
    logic [31:0] und_sp, und_lr;
    logic [31:0] pc;

    // CPSR & Banked SPSRs
    // CPSR layout: [31:28]=NZCV, [27]=Q, [15:10]=IT[7:2], [7]=I, [6]=F, [5]=T, [4:0]=mode
    logic [3:0]  cpsr_nzcv;
    logic        cpsr_q;
    logic [7:0]  cpsr_it;
    logic        cpsr_i, cpsr_f, cpsr_t;
    arm_mode_e   cpsr_mode;

    logic [31:0] spsr_fiq, spsr_irq, spsr_svc, spsr_abt, spsr_und;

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
            default:  return pack_cpsr();
        endcase
    endfunction

    `define RT4_MUX_GPR(IDX, MODE, TBIT, CUR_PC, DST) begin \
        case (IDX) \
            4'd0:  DST = usr_r[0]; \
            4'd1:  DST = usr_r[1]; \
            4'd2:  DST = usr_r[2]; \
            4'd3:  DST = usr_r[3]; \
            4'd4:  DST = usr_r[4]; \
            4'd5:  DST = usr_r[5]; \
            4'd6:  DST = usr_r[6]; \
            4'd7:  DST = usr_r[7]; \
            4'd8:  DST = ((MODE) == MODE_FIQ) ? fiq_r8  : usr_r[8]; \
            4'd9:  DST = ((MODE) == MODE_FIQ) ? fiq_r9  : usr_r[9]; \
            4'd10: DST = ((MODE) == MODE_FIQ) ? fiq_r10 : usr_r[10]; \
            4'd11: DST = ((MODE) == MODE_FIQ) ? fiq_r11 : usr_r[11]; \
            4'd12: DST = ((MODE) == MODE_FIQ) ? fiq_r12 : usr_r[12]; \
            4'd13: case (MODE) \
                       MODE_FIQ: DST = fiq_sp; \
                       MODE_SVC: DST = svc_sp; \
                       MODE_IRQ: DST = irq_sp; \
                       MODE_ABT: DST = abt_sp; \
                       MODE_UND: DST = und_sp; \
                       default:  DST = usr_r[13]; \
                   endcase \
            4'd14: case (MODE) \
                       MODE_FIQ: DST = fiq_lr; \
                       MODE_SVC: DST = svc_lr; \
                       MODE_IRQ: DST = irq_lr; \
                       MODE_ABT: DST = abt_lr; \
                       MODE_UND: DST = und_lr; \
                       default:  DST = usr_r[14]; \
                   endcase \
            default: DST = (CUR_PC) + ((TBIT) ? 32'd4 : 32'd8); \
        endcase \
    end

    function automatic logic [31:0] read_gpr(input logic [3:0] idx, input arm_mode_e m, input logic t_bit, input logic [31:0] cur_pc);
        if (idx == 4'd15)
            return cur_pc + (t_bit ? 32'd4 : 32'd8);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) begin
            case (idx)
                4'd8:    return fiq_r8;
                4'd9:    return fiq_r9;
                4'd10:   return fiq_r10;
                4'd11:   return fiq_r11;
                4'd12:   return fiq_r12;
                4'd13:   return fiq_sp;
                default: return fiq_lr;
            endcase
        end
        if (idx == 4'd13) begin
            case (m)
                MODE_SVC: return svc_sp;
                MODE_IRQ: return irq_sp;
                MODE_ABT: return abt_sp;
                MODE_UND: return und_sp;
                default:  return usr_r[13];
            endcase
        end
        if (idx == 4'd14) begin
            case (m)
                MODE_SVC: return svc_lr;
                MODE_IRQ: return irq_lr;
                MODE_ABT: return abt_lr;
                MODE_UND: return und_lr;
                default:  return usr_r[14];
            endcase
        end
        return usr_r[idx];
    endfunction

    // Local Exclusive Monitor
    logic [3:0] excl_access;
    logic        excl_armed;
    logic [31:2] excl_addr;

    // CP15 & 8-Region PMSAv7 Hardware MPU
    logic [31:0] cp15_sctlr; // bit[0] = MPU Enable
    logic [2:0]  mpu_rgnr;
    logic [31:0] mpu_drbar [0:7];
    logic [31:0] mpu_drsr  [0:7]; // bit[0] = EN, bits[5:1] = size_exp (size = 2^(size_exp+1))
    logic [31:0] mpu_dracr [0:7]; // bits[10:8] = AP[2:0], bit[12] = XN
    logic [31:0] cp15_dfsr, cp15_dfar;
    logic [31:0] cp15_ifsr, cp15_ifar;

    // PMSAv7 MPU lookup (highest matching enabled region wins; 8 subregions for >=256B regions).
    // Returns {fault, FS[4:0]}: FS = 0b01101 permission fault, 0b00000 background fault.
    // Instruction fetches require read permission and XN=0. SCTLR.BR (bit17) enables the
    // privileged background region.
    function automatic logic [5:0] mpu_access(
        input logic [31:0] addr,
        input logic        is_write,
        input logic        is_priv,
        input logic        is_fetch
    );
        logic        hit, xn, perm;
        logic [2:0]  ap;
        logic [31:0] mask;
        logic [5:0]  sexp;
        logic [2:0]  sub;
        if (!cp15_sctlr[0]) return 6'd0;
        hit = 1'b0;
        ap  = 3'b000;
        xn  = 1'b0;
        for (int r = 0; r < 8; r++) begin
            if (mpu_drsr[r][0]) begin
                sexp = {1'b0, mpu_drsr[r][5:1]} + 6'd1;
                if (sexp >= 6'd32) mask = 32'h0000_0000;
                else               mask = ~(32'hFFFF_FFFF >> (6'd32 - sexp));
                if ((addr & mask) == (mpu_drbar[r] & mask)) begin
                    sub = (sexp >= 6'd8) ? 3'((addr >> (sexp - 6'd3)) & 32'd7) : 3'd0;
                    if (!(sexp >= 6'd8 && mpu_drsr[r][8 + sub])) begin
                        hit = 1'b1;
                        ap  = mpu_dracr[r][10:8];
                        xn  = mpu_dracr[r][12];
                    end
                end
            end
        end
        if (!hit) return (is_priv && cp15_sctlr[17]) ? 6'd0 : {1'b1, 5'b00000};
        case (ap)
            3'b001:  perm = is_priv;                    // Privileged RW, User No-Access
            3'b010:  perm = is_priv | ~is_write;        // Privileged RW, User Read-Only
            3'b011:  perm = 1'b1;                       // Full RW
            3'b101:  perm = is_priv & ~is_write;        // Privileged RO
            3'b110,
            3'b111:  perm = ~is_write;                  // All RO
            default: perm = 1'b0;                       // 000 No access, 100 reserved
        endcase
        if (is_fetch && xn) perm = 1'b0;
        return perm ? 6'd0 : {1'b1, 5'b01101};
    endfunction

    function automatic logic mpu_check_data(
        input logic [31:0] addr,
        input logic        is_write,
        input logic        is_priv
    );
        logic [5:0] r;
        r = mpu_access(addr, is_write, is_priv, 1'b0);
        return ~r[5];
    endfunction

    // Dual-Slot Instruction Alignment & Decoders (A32 + T32)
    assign itcm_addr = {pc[31:2], 2'b00};

    logic [15:0] t_hw0_s0, t_hw1_s0, t_hw0_s1, t_hw1_s1;
    always_comb begin
        if (!pc[1]) begin
            t_hw0_s0 = itcm_rdata0[15:0];
            t_hw1_s0 = itcm_rdata0[31:16];
            // If slot 0 is 16-bit T16, slot 1 starts at pc+2 (itcm_rdata0[31:16])!
            if (t_hw0_s0[15:11] inside {5'b11101, 5'b11110, 5'b11111}) begin
                t_hw0_s1 = itcm_rdata1[15:0];
                t_hw1_s1 = itcm_rdata1[31:16];
            end else begin
                t_hw0_s1 = itcm_rdata0[31:16];
                t_hw1_s1 = itcm_rdata1[15:0];
            end
        end else begin
            t_hw0_s0 = itcm_rdata0[31:16];
            t_hw1_s0 = itcm_rdata1[15:0];
            t_hw0_s1 = itcm_rdata1[15:0];
            t_hw1_s1 = itcm_rdata1[31:16];
        end
    end

    leg_uop_t a32_uop0, a32_uop1, t32_uop0, t32_uop1;
    leg_uop_t a32_raw0, a32_raw1, t32_raw0, t32_raw1;
    leg_uop_t uop0, uop1;
    logic [31:0] pc_slot1;

    // ------------------------------------------------------------------------
    // RT4-local decode fix-up layer (2026-12 acceptance): fills ARMv7-R encodings
    // that the shared legv7_a32/t32 decoders mis-decode or lack, without breaking
    // Embedded3 / Max9.
    //   UOP_MULTI_MEM sub_op: [0]=L  [1]=S-bit(^)  [2]=LDRD/STRD pair  [3]=SRS/RFE
    //   UOP_MUL  sub_op 3..6 : SMULxy / SMLAxy / SMULWy / SMLAWy (imm32[0]=x, [1]=y)
    //   UOP_MULL sub_op[0]=accumulate (UMLAL/SMLAL), sub_op[1]=SMLALxy
    //   UOP_MISC sub_op 13=extend(UXT*/SXT*[A] with rotation & optional add Rn)
    //   UOP_BRANCH sub_op 2 = T32 BLX(imm) (Thumb -> ARM)
    // ------------------------------------------------------------------------
    localparam logic [3:0] XMISC_EXT = 4'd13;

    `define RT4_FRESH_UOP(N, U) \
        N          = '0; \
        N.valid    = 1'b1; \
        N.is_32bit = U.is_32bit; \
        N.pc       = U.pc; \
        N.cond     = U.cond; \
        N.uclass   = UOP_NOP; \
        N.mem_size = 2'b10; \
        N.mem_pre  = 1'b1; \
        N.mem_add  = 1'b1

    `define RT4_APPLY_FIX_A32(INSTR_E, U_IN, U_OUT) begin \
        logic [31:0] ins; \
        leg_uop_t n; \
        ins = (INSTR_E); \
        `RT4_FRESH_UOP(n, U_IN); \
        n.cond = ins[31:28]; \
        U_OUT = U_IN; \
        if (ins[31:28] == 4'hF) begin \
            if ((ins & 32'hFC30F000) == 32'hF410F000) begin \
                n.uclass = UOP_NOP; U_OUT = n; \
            end else if ((ins & 32'hFFFFFF00) == 32'hF57FF000) begin \
                n.uclass = UOP_BARRIER; n.sub_op = ins[7:4]; U_OUT = n; \
            end else if ((ins & 32'hFE5FFFE0) == 32'hF84D0500) begin \
                n.uclass = UOP_MULTI_MEM; n.sub_op = 4'b1000; \
                n.mem_pre = ins[24]; n.mem_add = ins[23]; n.mem_wb = ins[21]; \
                n.rn = 4'd13; n.imm32 = {27'd0, ins[4:0]}; U_OUT = n; \
            end else if ((ins & 32'hFE50FFFF) == 32'hF8100A00) begin \
                n.uclass = UOP_MULTI_MEM; n.sub_op = 4'b1001; \
                n.mem_pre = ins[24]; n.mem_add = ins[23]; n.mem_wb = ins[21]; \
                n.rn = ins[19:16]; U_OUT = n; \
            end else if (U_IN.uclass == UOP_NOP) begin \
                n.illegal = 1'b1; U_OUT = n; \
            end \
        end else if (ins[27:25] == 3'b000 && ins[20] == 1'b0 && ins[7:6] == 2'b11 && ins[4] == 1'b1 && \
                     !(ins[24] == 1'b0 && ins[21] == 1'b1)) begin \
            n.uclass = UOP_MULTI_MEM; n.sub_op = {2'b01, 1'b0, ~ins[5]}; \
            n.mem_pre = ins[24]; n.mem_add = ins[23]; n.mem_wb = ins[21] | ~ins[24]; \
            n.rn = ins[19:16]; n.rd = ins[15:12]; n.ra = ins[15:12] + 4'd1; \
            if (ins[22]) begin n.use_imm = 1'b1; n.imm32 = {24'd0, ins[11:8], ins[3:0]}; end \
            else begin n.rm = ins[3:0]; end \
            U_OUT = n; \
        end else if (ins[27:25] == 3'b100) begin \
            U_OUT.sub_op[1] = ins[22]; \
        end else if ((ins & 32'h0FF000F0) == 32'h00600090) begin \
            n.uclass = UOP_MUL; n.sub_op = 4'd2; n.rd = ins[19:16]; n.ra = ins[15:12]; \
            n.rm = ins[11:8]; n.rn = ins[3:0]; n.rd_write = 1'b1; U_OUT = n; \
        end else if ((ins & 32'h0F8000F0) == 32'h00800090) begin \
            n.uclass = UOP_MULL; n.is_signed = ins[22]; n.sub_op = {3'd0, ins[21]}; \
            n.set_flags = ins[20]; n.ra = ins[19:16]; n.rd = ins[15:12]; \
            n.rm = ins[11:8]; n.rn = ins[3:0]; n.rd_write = 1'b1; U_OUT = n; \
        end else if ((ins & 32'h0F900090) == 32'h01000080) begin \
            n.rn = ins[3:0]; n.rm = ins[11:8]; n.rd_write = 1'b1; n.imm32 = {30'd0, ins[6], ins[5]}; \
            case (ins[22:21]) \
                2'b00: begin n.uclass = UOP_MUL; n.sub_op = 4'd4; n.rd = ins[19:16]; n.ra = ins[15:12]; end \
                2'b01: begin n.uclass = UOP_MUL; n.rd = ins[19:16]; n.ra = ins[15:12]; \
                             n.sub_op = ins[5] ? 4'd5 : 4'd6; n.imm32 = {30'd0, ins[6], 1'b0}; end \
                2'b10: begin n.uclass = UOP_MULL; n.sub_op = 4'd2; n.is_signed = 1'b1; n.rd = ins[15:12]; n.ra = ins[19:16]; end \
                2'b11: begin n.uclass = UOP_MUL; n.sub_op = 4'd3; n.rd = ins[19:16]; end \
            endcase \
            U_OUT = n; \
        end else if ((ins & 32'h0F8003F0) == 32'h06800070 && ins[21] == 1'b1) begin \
            n.uclass = UOP_MISC; n.sub_op = XMISC_EXT; n.rd = ins[15:12]; n.rm = ins[3:0]; \
            n.rn = (ins[19:16] == 4'hF) ? 4'd0 : ins[19:16]; n.rd_write = 1'b1; \
            n.sh_amt = {ins[11:10], 3'b000}; \
            n.imm32 = {29'd0, (ins[19:16] != 4'hF), ~ins[22], ins[20]}; U_OUT = n; \
        end else if ((ins & 32'h0FFF0FF0) == 32'h06BF0FB0 || (ins & 32'h0FFF0FF0) == 32'h06FF0FB0 || \
                     (ins & 32'h0FFF0FF0) == 32'h06FF0F30) begin \
            n.uclass = UOP_MISC; \
            n.sub_op = (ins[22] == 1'b0) ? MISC_REV16 : (ins[7] ? MISC_REVSH : MISC_RBIT); \
            n.rd = ins[15:12]; n.rm = ins[3:0]; n.rd_write = 1'b1; U_OUT = n; \
        end \
    end

    `define RT4_APPLY_FIX_T32(HW0_E, HW1_E, U_IN, U_OUT) begin \
        logic [15:0] hw0, hw1; \
        leg_uop_t n; \
        logic wide; \
        hw0 = (HW0_E); \
        hw1 = (HW1_E); \
        `RT4_FRESH_UOP(n, U_IN); \
        U_OUT = U_IN; \
        wide = (hw0[15:11] == 5'b11101) || (hw0[15:11] == 5'b11110) || (hw0[15:11] == 5'b11111); \
        if (wide) begin \
            if (hw0[15:11] == 5'b11110 && hw1[15:14] == 2'b11 && hw1[12] == 1'b0) begin \
                logic S, I1, I2; \
                S = hw0[10]; I1 = ~(hw1[13] ^ S); I2 = ~(hw1[11] ^ S); \
                n.uclass = UOP_BRANCH; n.branch_link = 1'b1; n.sub_op = 4'd2; \
                n.imm32 = {{7{S}}, S, I1, I2, hw0[9:0], hw1[10:1], 2'b00}; U_OUT = n; \
            end else if (hw0 == 16'hF3AF && hw1[15:11] == 5'b10000 && hw1[10:8] != 3'b000) begin \
                n.uclass = UOP_SYS_PSR; n.sub_op = 4'd4; \
                n.imm32 = {12'd0, hw1[10:8], 9'd0, hw1[6:5], 1'b0, hw1[4:0]}; U_OUT = n; \
            end else if (hw0[15:5] == 11'b1111_0011_100 && hw1[15:14] == 2'b10 && hw1[12] == 1'b0 && hw1[7:0] == 8'h00) begin \
                n.uclass = UOP_SYS_PSR; n.sub_op = {2'b00, hw0[4], 1'b1}; \
                n.rn = hw0[3:0]; n.sysm = {4'd0, hw1[11:8]}; U_OUT = n; \
            end else if (hw0[15:5] == 11'b1111_0011_111 && hw0[3:0] == 4'hF && hw1[15:14] == 2'b10 && hw1[12] == 1'b0 && hw1[7:0] == 8'h00) begin \
                n.uclass = UOP_SYS_PSR; n.sub_op = {2'b00, hw0[4], 1'b0}; \
                n.rd = hw1[11:8]; n.rd_write = 1'b1; U_OUT = n; \
            end else if (hw0[15:9] == 7'b1110101 && U_IN.uclass == UOP_ALU && hw1[5:4] == 2'b11 && {hw1[14:12], hw1[7:6]} == 5'd0) begin \
                U_OUT.is_rrx = 1'b1; \
            end else if (hw0[15:9] == 7'b1110100 && hw0[6] == 1'b0 && (hw0[8:7] == 2'b00 || hw0[8:7] == 2'b11) && \
                         (hw0[4] ? (hw1 == 16'hC000) : (hw0[3:0] == 4'd13 && hw1[15:5] == 11'b1100_0000_000))) begin \
                n.uclass = UOP_MULTI_MEM; n.sub_op = {3'b100, hw0[4]}; \
                n.mem_pre = ~hw0[8]; n.mem_add = hw0[7]; n.mem_wb = hw0[5]; \
                n.rn = hw0[3:0]; n.imm32 = {27'd0, hw1[4:0]}; U_OUT = n; \
            end else if (hw0[15:9] == 7'b1110100 && hw0[6] == 1'b1 && (hw0[8] || hw0[5])) begin \
                n.uclass = UOP_MULTI_MEM; n.sub_op = {2'b01, 1'b0, hw0[4]}; \
                n.mem_pre = hw0[8]; n.mem_add = hw0[7]; n.mem_wb = hw0[5]; \
                n.rn = hw0[3:0]; n.rd = hw1[15:12]; n.ra = hw1[11:8]; \
                n.use_imm = 1'b1; n.imm32 = {22'd0, hw1[7:0], 2'b00}; U_OUT = n; \
            end else if (hw0[15:9] == 7'b1111100 && hw0[4] == 1'b1 && hw0[6:5] != 2'b10 && hw1[15:12] == 4'hF) begin \
                n.uclass = UOP_NOP; U_OUT = n; \
            end else if (hw0[15:4] == 12'hFBC && hw1[7:6] == 2'b10) begin \
                n.uclass = UOP_MULL; n.sub_op = 4'd2; n.is_signed = 1'b1; \
                n.rn = hw0[3:0]; n.rm = hw1[3:0]; n.rd = hw1[15:12]; n.ra = hw1[11:8]; \
                n.rd_write = 1'b1; n.imm32 = {30'd0, hw1[4], hw1[5]}; U_OUT = n; \
            end else if (hw0[15:4] == 12'hFB1 && hw1[7:6] == 2'b00) begin \
                n.uclass = UOP_MUL; n.sub_op = (hw1[15:12] == 4'hF) ? 4'd3 : 4'd4; \
                n.rn = hw0[3:0]; n.rm = hw1[3:0]; n.rd = hw1[11:8]; n.ra = hw1[15:12]; \
                n.rd_write = 1'b1; n.imm32 = {30'd0, hw1[4], hw1[5]}; U_OUT = n; \
            end else if (hw0[15:4] == 12'hFB3 && hw1[7:5] == 3'b000) begin \
                n.uclass = UOP_MUL; n.sub_op = (hw1[15:12] == 4'hF) ? 4'd5 : 4'd6; \
                n.rn = hw0[3:0]; n.rm = hw1[3:0]; n.rd = hw1[11:8]; n.ra = hw1[15:12]; \
                n.rd_write = 1'b1; n.imm32 = {30'd0, hw1[4], 1'b0}; U_OUT = n; \
            end else if (hw0[15:7] == 9'b1111_1010_0 && hw0[6:4] inside {3'b000, 3'b001, 3'b100, 3'b101} && \
                         hw1[15:12] == 4'hF && hw1[7:6] == 2'b10) begin \
                n.uclass = UOP_MISC; n.sub_op = XMISC_EXT; n.rd = hw1[11:8]; n.rm = hw1[3:0]; \
                n.rn = (hw0[3:0] == 4'hF) ? 4'd0 : hw0[3:0]; n.rd_write = 1'b1; \
                n.sh_amt = {hw1[5:4], 3'b000}; \
                n.imm32 = {29'd0, (hw0[3:0] != 4'hF), ~hw0[4], ~hw0[6]}; U_OUT = n; \
            end \
        end \
    end

    legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b0)) u_a32_0 (
        .instr(itcm_rdata0), .pc(pc), .cin(cpsr_nzcv[1]), .uop(a32_raw0)
    );
    legv7_a32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b0)) u_a32_1 (
        .instr(itcm_rdata1), .pc(pc + 32'd4), .cin(cpsr_nzcv[1]), .uop(a32_raw1)
    );
    legv7_t32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b0)) u_t32_0 (
        .hw0(t_hw0_s0), .hw1(t_hw1_s0), .pc(pc), .it_state(cpsr_it), .cin(cpsr_nzcv[1]), .uop(t32_raw0)
    );

    always_comb begin
        `RT4_APPLY_FIX_A32(itcm_rdata0, a32_raw0, a32_uop0);
    end
    always_comb begin
        `RT4_APPLY_FIX_A32(itcm_rdata1, a32_raw1, a32_uop1);
    end
    always_comb begin
        `RT4_APPLY_FIX_T32(t_hw0_s0, t_hw1_s0, t32_raw0, t32_uop0);
    end

    logic [7:0] it_after_s0;
    assign it_after_s0 = (t32_uop0.uclass == UOP_IT) ? t32_uop0.sysm :
                         (it_is_active(cpsr_it) ? it_advance(cpsr_it) : 8'h00);
    assign pc_slot1    = cpsr_t ? (pc + (t32_uop0.is_32bit ? 32'd4 : 32'd2)) : (pc + 32'd4);

    legv7_t32_decoder #(.PATENT_EPOCH(PATENT_EPOCH), .ALLOW_HW_DIV(1'b1), .ALLOW_VFP(1'b0)) u_t32_1 (
        .hw0(t_hw0_s1), .hw1(t_hw1_s1), .pc(pc_slot1), .it_state(it_after_s0), .cin(cpsr_nzcv[1]), .uop(t32_raw1)
    );

    always_comb begin
        `RT4_APPLY_FIX_T32(t_hw0_s1, t_hw1_s1, t32_raw1, t32_uop1);
    end

    assign uop0 = cpsr_t ? t32_uop0 : a32_uop0;
    assign uop1 = cpsr_t ? t32_uop1 : a32_uop1;

    `undef RT4_FRESH_UOP
    `undef RT4_APPLY_FIX_A32
    `undef RT4_APPLY_FIX_T32
    // In Thumb mode when pc[1]==1 and slot0 is 32-bit, slot1 starts at pc+4 which is beyond rdata1[31:16] if slot1 is 32-bit
    logic slot1_fetch_valid;
    assign slot1_fetch_valid = (!cpsr_t) || (!pc[1]) || (!t32_uop0.is_32bit && !t32_uop1.is_32bit);

    // Dual Execution Units (ALU0 for Slot 0, ALU1 for Slot 1)
    logic [31:0] s0_rn, s0_rm, s0_ra, s0_rdv, s0_res, s0_res_hi;
    logic [3:0]  s0_nzcv;
    logic        s0_q;

    always_comb begin
        `RT4_MUX_GPR(uop0.rn, cpsr_mode, cpsr_t, pc, s0_rn);
        if (cpsr_t && uop0.rn == 4'd15 && (uop0.uclass == UOP_LOAD ||
            (uop0.uclass == UOP_MULTI_MEM && uop0.sub_op[2]) ||
            (uop0.uclass == UOP_ALU && uop0.use_imm && (uop0.alu_op == ALU_ADD || uop0.alu_op == ALU_SUB))))
            s0_rn = (pc + 32'd4) & 32'hFFFF_FFFC;   // Align(PC,4) for literal loads / LDRD / ADR
        `RT4_MUX_GPR(uop0.rm, cpsr_mode, cpsr_t, pc, s0_rm);
        `RT4_MUX_GPR(uop0.ra, cpsr_mode, cpsr_t, pc, s0_ra);
        `RT4_MUX_GPR(uop0.rd, cpsr_mode, cpsr_t, pc, s0_rdv);
    end

    legv7_alu_shifter u_alu0 (
        .uop(uop0), .rn_val(s0_rn), .rm_val(s0_rm), .ra_val(s0_ra),
        .nzcv_in(cpsr_nzcv), .q_in(cpsr_q),
        .res_out(s0_res), .res_hi_out(s0_res_hi), .nzcv_out(s0_nzcv), .q_out(s0_q)
    );

    logic [31:0] s1_rn, s1_rm, s1_ra, s1_res, s1_res_hi;
    logic [3:0]  s1_nzcv;
    logic        s1_q;

    always_comb begin
        `RT4_MUX_GPR(uop1.rn, cpsr_mode, cpsr_t, pc_slot1, s1_rn);
        if (cpsr_t && uop1.rn == 4'd15 && uop1.uclass == UOP_ALU && uop1.use_imm &&
            (uop1.alu_op == ALU_ADD || uop1.alu_op == ALU_SUB))
            s1_rn = (pc_slot1 + 32'd4) & 32'hFFFF_FFFC;  // slot-1 ADR must also use Align(PC,4)
        `RT4_MUX_GPR(uop1.rm, cpsr_mode, cpsr_t, pc_slot1, s1_rm);
        `RT4_MUX_GPR(uop1.ra, cpsr_mode, cpsr_t, pc_slot1, s1_ra);
    end
    `undef RT4_MUX_GPR

    legv7_alu_shifter #(.ENABLE_MUL(1'b0), .ENABLE_DIV(1'b0)) u_alu1 (
        .uop(uop1), .rn_val(s1_rn), .rm_val(s1_rm), .ra_val(s1_ra),
        .nzcv_in(cpsr_nzcv), .q_in(cpsr_q),
        .res_out(s1_res), .res_hi_out(s1_res_hi), .nzcv_out(s1_nzcv), .q_out(s1_q)
    );

    // ---- RT4-local extended execution (results the shared ALU does not produce) ----
    function automatic logic [31:0] xshift_imm(input logic [31:0] v, input logic [1:0] t, input logic [4:0] a, input logic c);
        case (t)
            2'b00: return v << a;
            2'b01: return (a == 5'd0) ? 32'd0 : (v >> a);
            2'b10: return (a == 5'd0) ? {32{v[31]}} : $unsigned($signed(v) >>> a);
            default: return (a == 5'd0) ? {c, v[31:1]} : ((v >> a) | (v << (6'd32 - {1'b0, a})));
        endcase
    endfunction

    function automatic logic [31:0] rt4_xmisc(
        input uop_class_e  ucl,
        input logic [3:0]  sop,
        input logic [4:0]  sh,
        input logic [2:0]  m3,
        input logic [31:0] rn,
        input logic [31:0] rm,
        input logic [31:0] alu_res
    );
        logic [31:0] rot, ext;
        if (ucl == UOP_MISC && sop == XMISC_EXT) begin
            rot = (sh == 5'd0) ? rm : ((rm >> sh) | (rm << (6'd32 - {1'b0, sh})));
            if (m3[0]) ext = m3[1] ? {{16{rot[15]}}, rot[15:0]} : {16'd0, rot[15:0]};
            else       ext = m3[1] ? {{24{rot[7]}},  rot[7:0]}  : {24'd0, rot[7:0]};
            return m3[2] ? (rn + ext) : ext;
        end
        return alu_res;
    endfunction

    logic [31:0] s0_xres, s0_xres_hi, s1_xres;
    logic        s0_xq;
    logic [3:0]  s0_xnzcv;
    always_comb begin
        logic signed [31:0] ha, hb;
        logic signed [63:0] p64;
        logic        [63:0] acc;
        logic        [32:0] sum33;
        s0_xres    = rt4_xmisc(uop0.uclass, uop0.sub_op, uop0.sh_amt, uop0.imm32[2:0], s0_rn, s0_rm, s0_res);
        s0_xres_hi = s0_res_hi;
        s0_xq      = s0_q;
        s0_xnzcv   = s0_nzcv;
        ha  = $signed(uop0.imm32[0] ? {{16{s0_rn[31]}}, s0_rn[31:16]} : {{16{s0_rn[15]}}, s0_rn[15:0]});
        hb  = $signed(uop0.imm32[1] ? {{16{s0_rm[31]}}, s0_rm[31:16]} : {{16{s0_rm[15]}}, s0_rm[15:0]});
        p64 = 64'sd0;
        acc = 64'd0;
        sum33 = 33'd0;
        if (uop0.uclass == UOP_MUL && uop0.sub_op inside {4'd3, 4'd4, 4'd5, 4'd6}) begin
            if (uop0.sub_op == 4'd5 || uop0.sub_op == 4'd6) begin
                p64     = 64'($signed(s0_rn)) * 64'(hb);   // SMULWy: (Rn * Rm.h) >> 16
                s0_xres = p64[47:16];
            end else begin
                p64     = 64'(ha) * 64'(hb);               // SMULxy
                s0_xres = p64[31:0];
            end
            if (uop0.sub_op == 4'd4 || uop0.sub_op == 4'd6) begin
                sum33   = {s0_xres[31], s0_xres} + {s0_ra[31], s0_ra};
                if (sum33[32] != sum33[31]) s0_xq = 1'b1;  // signed overflow sets Q
                s0_xres = sum33[31:0];
            end
        end
        if (uop0.uclass == UOP_MULL && (uop0.sub_op[0] || uop0.sub_op[1])) begin
            if (uop0.sub_op[1]) p64 = 64'(ha) * 64'(hb);  // SMLALxy
            else                p64 = {s0_res_hi, s0_res};
            acc        = p64 + {s0_ra, s0_rdv};          // + {RdHi, RdLo}
            s0_xres    = acc[31:0];
            s0_xres_hi = acc[63:32];
            if (uop0.set_flags)
                s0_xnzcv = {acc[63], (acc == 64'd0), cpsr_nzcv[1:0]};
        end
        s1_xres = rt4_xmisc(uop1.uclass, uop1.sub_op, uop1.sh_amt, uop1.imm32[2:0], s1_rn, s1_rm, s1_res);
    end

    // Store-to-load forwarding: the DTCM write is committed one cycle after the store
    // issues, so a load in the very next cycle must see the pending write bytes.
    logic [31:0] dtcm_rdata_f;
    always_comb begin
        dtcm_rdata_f = dtcm_rdata;
        if (dtcm_req && dtcm_we && (dtcm_addr[31:2] == dtcm_raddr[31:2])) begin
            for (int b = 0; b < 4; b++)
                if (dtcm_be[b]) dtcm_rdata_f[b*8 +: 8] = dtcm_wdata[b*8 +: 8];
        end
    end

    logic [31:0] ls_off, ls_eff, ls_wb;
    logic        s0_is_ls, s0_mpu_ok;
    logic [5:0]  s0_mpu_res, fetch0_res, fetch0_hi_res, fetch1_res, fetch1_hi_res;
    logic        pabt_fault;
    logic [4:0]  pabt_fs;
    logic [31:0] pabt_far;
    logic        is_priv;
    assign is_priv = (cpsr_mode != MODE_USR);

    always_comb begin
        if (uop0.use_imm)
            ls_off = uop0.imm32;
        else
            ls_off = xshift_imm(s0_rm, uop0.sh_type, uop0.sh_amt, cpsr_nzcv[1]);
        ls_wb         = uop0.mem_add ? (s0_rn + ls_off) : (s0_rn - ls_off);
        ls_eff        = uop0.mem_pre ? ls_wb : s0_rn;
        s0_is_ls      = (uop0.uclass == UOP_LOAD || uop0.uclass == UOP_STORE);
        s0_mpu_res    = mpu_access(ls_eff, (uop0.uclass == UOP_STORE), is_priv, 1'b0);
        s0_mpu_ok     = ~s0_mpu_res[5];
        fetch0_res    = mpu_access(pc, 1'b0, is_priv, 1'b1);
        fetch0_hi_res = (cpsr_t && uop0.is_32bit && pc[1]) ? mpu_access(pc + 32'd2, 1'b0, is_priv, 1'b1) : 6'd0;
        fetch1_res    = mpu_access(pc_slot1, 1'b0, is_priv, 1'b1);
        fetch1_hi_res = (cpsr_t && uop1.is_32bit && pc_slot1[1]) ? mpu_access(pc_slot1 + 32'd2, 1'b0, is_priv, 1'b1) : 6'd0;
        pabt_fault    = fetch0_res[5] | fetch0_hi_res[5];
        pabt_fs       = fetch0_res[5] ? fetch0_res[4:0] : fetch0_hi_res[4:0];
        pabt_far      = fetch0_res[5] ? pc : (pc + 32'd2);
    end

    logic can_dual_issue;
    always_comb begin
        can_dual_issue = 1'b0;
        if (slot1_fetch_valid && !uop0.illegal && !uop1.illegal &&
            !pabt_fault && !fetch1_res[5] && !fetch1_hi_res[5] &&
            ((uop0.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC, UOP_NOP}) ||
             (s0_is_ls && !uop0.mem_excl && s0_mpu_ok)) &&
            ((uop1.uclass inside {UOP_ALU, UOP_MOVT, UOP_BITFIELD, UOP_MISC}) ||
             (uop1.uclass == UOP_BRANCH && uop1.sub_op == 4'd0))) begin
            if (!(uop0.rd_write && uop0.rd == 4'd15) && !(uop1.rd_write && uop1.rd == 4'd15) &&
                !(s0_is_ls && uop0.mem_wb && uop0.rn == 4'd15)) begin
                logic raw_hazard, wb_hazard, flag_hazard, s1_partial_flags;
                raw_hazard = uop0.rd_write && (
                    (uop1.rn == uop0.rd) ||
                    (!uop1.use_imm && uop1.rm == uop0.rd) ||
                    ((uop1.sh_by_reg || uop1.uclass == UOP_BITFIELD) && uop1.ra == uop0.rd)
                );
                wb_hazard = (s0_is_ls && uop0.mem_wb) && (
                    (uop1.rn == uop0.rn) ||
                    (!uop1.use_imm && uop1.rm == uop0.rn) ||
                    ((uop1.sh_by_reg || uop1.uclass == UOP_BITFIELD) && uop1.ra == uop0.rn)
                );
                // Slot-1 flag-setting ops that only update N/Z (C from shifter, V kept) would
                // otherwise clobber slot-0's fresh C/V with stale values -> no dual issue.
                s1_partial_flags = uop1.set_flags && !(uop1.uclass == UOP_ALU &&
                    (uop1.alu_op inside {ALU_ADD, ALU_ADC, ALU_SUB, ALU_SBC, ALU_RSB, ALU_RSC, ALU_CMP, ALU_CMN}));
                flag_hazard = uop0.set_flags && (
                    (uop1.cond != 4'hE) || s1_partial_flags ||
                    (uop1.uclass == UOP_ALU && (uop1.alu_op inside {ALU_ADC, ALU_SBC, ALU_RSC} || uop1.is_rrx))
                );
                if (!raw_hazard && !wb_hazard && !flag_hazard)
                    can_dual_issue = 1'b1;
            end
        end
    end

    // Core Sequencer State (Single-cycle dual-issue fast path + multi-cycle burst/load wait)
    typedef enum logic [2:0] {
        RT_RUN        = 3'd0,
        RT_LOAD_WAIT  = 3'd1,
        RT_MULTI_STEP = 3'd2,
        RT_MULTI_WAIT = 3'd3,
        RT_TBB_WAIT   = 3'd4
    } rt_state_e;

    rt_state_e state;

    logic [3:0]  pend_rd;
    logic [1:0]  pend_size;
    logic        pend_signed;
    logic [1:0]  pend_boff;
    logic [1:0]  multi_kind;      // 00=LDM/STM, 01=LDRD/STRD, 10=SRS/RFE
    logic        multi_user_bank; // 1=LDM^/STM^ user bank transfer
    logic        multi_exc_ret;   // 1=LDM^ with PC exception return
    logic [1:0]  multi_step_idx;  // 0..1 for 2-word LDRD/STRD/SRS/RFE
    logic [15:0] multi_mask;
    logic [31:0] multi_addr, multi_wb_val, multi_w0, multi_w1;
    logic [3:0]  multi_rn, multi_cur_reg, multi_rt2;
    arm_mode_e   multi_wb_mode;
    logic        multi_is_load, multi_do_wb;
    logic        tbb_is_half;
    logic [31:0] tbb_base_pc;

    assign dtcm_raddr = (state == RT_RUN) ? {ls_eff[31:2], 2'b00} : dtcm_addr;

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

    // Helper task to write architectural banked GPR (non-PC)
    task automatic write_banked_gpr(input logic [3:0] idx, input arm_mode_e m, input logic [31:0] val);
        if (m == MODE_FIQ && idx >= 4'd8 && idx <= 4'd14) begin
            case (idx)
                4'd8:    fiq_r8  <= val;
                4'd9:    fiq_r9  <= val;
                4'd10:   fiq_r10 <= val;
                4'd11:   fiq_r11 <= val;
                4'd12:   fiq_r12 <= val;
                4'd13:   fiq_sp  <= val;
                default: fiq_lr  <= val;
            endcase
        end else if (idx == 4'd13) begin
            case (m)
                MODE_SVC: svc_sp    <= val;
                MODE_IRQ: irq_sp    <= val;
                MODE_ABT: abt_sp    <= val;
                MODE_UND: und_sp    <= val;
                default:  usr_r[13] <= val;
            endcase
        end else if (idx == 4'd14) begin
            case (m)
                MODE_SVC: svc_lr    <= val;
                MODE_IRQ: irq_lr    <= val;
                MODE_ABT: abt_lr    <= val;
                MODE_UND: und_lr    <= val;
                default:  usr_r[14] <= val;
            endcase
        end else if (idx < 4'd15) begin
            usr_r[idx] <= val;
        end
    endtask

    `define RT4_UNPACK_CPSR(PSR_VAL) begin \
        logic [31:0] _psr; \
        _psr = (PSR_VAL); \
        cpsr_nzcv <= _psr[31:28]; \
        cpsr_q    <= _psr[27]; \
        cpsr_it   <= {_psr[15:10], _psr[26:25]}; \
        cpsr_i    <= _psr[7]; \
        cpsr_f    <= _psr[6]; \
        cpsr_t    <= _psr[5]; \
        cpsr_mode <= arm_mode_e'(_psr[4:0]); \
    end

    `define RT4_ENTER_DABT(FPC, FAR_VAL, IS_WR, FS_VAL) begin \
        logic [4:0] _fs; \
        _fs = (FS_VAL); \
        cp15_dfsr       <= {20'd0, (IS_WR), _fs[4], 6'd0, _fs[3:0]}; \
        cp15_dfar       <= (FAR_VAL); \
        spsr_abt        <= pack_cpsr(); \
        abt_lr          <= (FPC) + 32'd8; \
        cpsr_mode       <= MODE_ABT; \
        cpsr_i          <= 1'b1; \
        cpsr_t          <= 1'b0; \
        cpsr_it         <= 8'h00; \
        pc              <= 32'h0000_0010; \
        perf_mpu_aborts <= perf_mpu_aborts + 32'd1; \
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 15; i++) usr_r[i] <= 32'd0;
            fiq_r8 <= 32'd0; fiq_r9 <= 32'd0; fiq_r10 <= 32'd0;
            fiq_r11 <= 32'd0; fiq_r12 <= 32'd0; fiq_sp <= 32'd0; fiq_lr <= 32'd0;
            svc_sp <= 32'h0000_0F00; svc_lr <= 32'd0;
            irq_sp <= 32'h0000_0E00; irq_lr <= 32'd0;
            abt_sp <= 32'h0000_0D00; abt_lr <= 32'd0;
            und_sp <= 32'h0000_0C00; und_lr <= 32'd0;
            pc     <= RESET_PC;
            cpsr_nzcv <= 4'b0000;
            cpsr_q    <= 1'b0;
            cpsr_it   <= 8'h00;
            cpsr_i    <= 1'b1; // Masked at reset per ARMv7-R
            cpsr_f    <= 1'b1;
            cpsr_t    <= 1'b0; // Boots in A32 state
            cpsr_mode <= MODE_SVC;
            spsr_fiq  <= 32'd0; spsr_irq <= 32'd0; spsr_svc <= 32'd0;
            spsr_abt  <= 32'd0; spsr_und <= 32'd0;
            excl_armed <= 1'b0; excl_addr <= 30'd0;
            cp15_sctlr <= 32'd0;
            mpu_rgnr   <= 3'd0;
            for (int r = 0; r < 8; r++) begin
                mpu_drbar[r] <= 32'd0;
                mpu_drsr[r]  <= 32'd0;
                mpu_dracr[r] <= 32'd0;
            end
            cp15_dfsr <= 32'd0;
            cp15_dfar <= 32'd0;
            cp15_ifsr <= 32'd0;
            cp15_ifar <= 32'd0;
            multi_kind      <= 2'd0;
            multi_user_bank <= 1'b0;
            multi_exc_ret   <= 1'b0;
            multi_step_idx  <= 2'd0;
            multi_mask      <= 16'd0;
            multi_addr      <= 32'd0;
            multi_wb_val    <= 32'd0;
            multi_w0        <= 32'd0;
            multi_w1        <= 32'd0;
            multi_rn        <= 4'd0;
            multi_cur_reg   <= 4'd0;
            multi_rt2       <= 4'd0;
            multi_wb_mode   <= MODE_SVC;
            multi_is_load   <= 1'b0;
            multi_do_wb     <= 1'b0;
            dtcm_req  <= 1'b0;
            dtcm_we   <= 1'b0;
            dtcm_be   <= 4'b0000;
            dtcm_addr <= 32'd0;
            dtcm_wdata<= 32'd0;
            perf_cycles      <= 32'd0;
            perf_instret     <= 32'd0;
            perf_dual_issues <= 32'd0;
            perf_mpu_aborts  <= 32'd0;
            state            <= RT_RUN;
        end else begin
            perf_cycles <= perf_cycles + 32'd1;
            dtcm_req    <= 1'b0;
            dtcm_we     <= 1'b0;

            case (state)
                RT_RUN: begin
                    // 1. Fast FIQ Real-Time Preemption (Vector 0x0000_001C, zero GPR stacking needed!)
                    if (ext_fiq && !cpsr_f) begin
                        spsr_fiq       <= pack_cpsr();
                        fiq_lr         <= pc + 32'd4; // Architectural FIQ LR = interrupted_PC + 4
                        cpsr_mode      <= MODE_FIQ;
                        cpsr_i         <= 1'b1;
                        cpsr_f         <= 1'b1;
                        cpsr_t         <= 1'b0;
                        cpsr_it        <= 8'h00;
                        pc             <= 32'h0000_001C;
                    end
                    // 2. Standard IRQ Preemption (Vector 0x0000_0018)
                    else if (ext_irq && !cpsr_i) begin
                        spsr_irq  <= pack_cpsr();
                        irq_lr    <= pc + 32'd4;
                        cpsr_mode <= MODE_IRQ;
                        cpsr_i    <= 1'b1;
                        cpsr_t    <= 1'b0;
                        cpsr_it   <= 8'h00;
                        pc        <= 32'h0000_0018;
                    end
                    // 3. PMSAv7 MPU Instruction Fetch / XN Fault -> Prefetch Abort (0x0000_000C)
                    else if (pabt_fault) begin
                        cp15_ifsr       <= {21'd0, pabt_fs[4], 6'd0, pabt_fs[3:0]};
                        cp15_ifar       <= pabt_far;
                        spsr_abt        <= pack_cpsr();
                        abt_lr          <= pc + 32'd4; // Architectural PABT LR = fault_PC + 4
                        cpsr_mode       <= MODE_ABT;
                        cpsr_i          <= 1'b1;
                        cpsr_t          <= 1'b0;
                        cpsr_it         <= 8'h00;
                        pc              <= 32'h0000_000C;
                        perf_mpu_aborts <= perf_mpu_aborts + 32'd1;
                    end
                    // 4. Illegal / Patent-Quarantined Opcode -> Undefined Instruction Trap (0x0000_0004)
                    //    Per ARMv7-A/R A8.3: conditional instructions failing condition check execute as NOP!
                    else if ((uop0.illegal || uop0.quarantined) && (uop0.cond == 4'hF || eval_cond(uop0.cond, cpsr_nzcv))) begin
                        spsr_und  <= pack_cpsr();
                        und_lr    <= pc + (cpsr_t ? 32'd2 : 32'd4);
                        cpsr_mode <= MODE_UND;
                        cpsr_i    <= 1'b1;
                        cpsr_t    <= 1'b0;
                        cpsr_it   <= 8'h00;
                        pc        <= 32'h0000_0004;
                    end
                    // 5. Dual-Issue Superscalar Fast Path (Slot 0 + Slot 1 committed in 1 cycle!)
                    else if (can_dual_issue) begin
                        logic s0_pass, s1_pass;
                        logic [31:0] next_seq_pc;
                        s0_pass     = eval_cond(uop0.cond, cpsr_nzcv);
                        s1_pass     = eval_cond(uop1.cond, cpsr_nzcv);
                        next_seq_pc = pc_slot1 + (cpsr_t ? (uop1.is_32bit ? 32'd4 : 32'd2) : 32'd4);

                        perf_instret     <= perf_instret + 32'd2;
                        perf_dual_issues <= perf_dual_issues + 32'd1;

                        if (cpsr_t)
                            cpsr_it <= it_is_active(it_after_s0) ? it_advance(it_after_s0) : 8'h00;

                        // Sticky Q saturation flag accumulates across both slots
                        cpsr_q <= cpsr_q | (s0_pass ? s0_xq : 1'b0) | (s1_pass ? s1_q : 1'b0);

                        // Commit Slot 0 (ALU or Zero-Wait DTCM Load/Store!)
                        if (s0_pass) begin
                            if (uop0.uclass == UOP_LOAD) begin
                                logic [31:0] f_rval;
                                logic [7:0]  f_rb;
                                logic [15:0] f_rh;
                                if (uop0.mem_wb && uop0.rn != uop0.rd)
                                    write_banked_gpr(uop0.rn, cpsr_mode, ls_wb);
                                f_rb = (dtcm_rdata_f >> (ls_eff[1:0] * 8)) & 8'hFF;
                                f_rh = ls_eff[1] ? dtcm_rdata_f[31:16] : dtcm_rdata_f[15:0];
                                case (uop0.mem_size)
                                    2'b00: f_rval = uop0.mem_signed ? {{24{f_rb[7]}}, f_rb} : {24'd0, f_rb};
                                    2'b01: f_rval = uop0.mem_signed ? {{16{f_rh[15]}}, f_rh} : {16'd0, f_rh};
                                    default: f_rval = dtcm_rdata_f;
                                endcase
                                write_banked_gpr(uop0.rd, cpsr_mode, f_rval);
                            end else if (uop0.uclass == UOP_STORE) begin
                                if (uop0.mem_wb)
                                    write_banked_gpr(uop0.rn, cpsr_mode, ls_wb);
                                dtcm_req  <= 1'b1;
                                dtcm_we   <= 1'b1;
                                dtcm_addr <= {ls_eff[31:2], 2'b00};
                                case (uop0.mem_size)
                                    2'b00: begin dtcm_be <= (4'b0001 << ls_eff[1:0]); dtcm_wdata <= {4{s0_ra[7:0]}}; end
                                    2'b01: begin dtcm_be <= ls_eff[1] ? 4'b1100 : 4'b0011; dtcm_wdata <= {2{s0_ra[15:0]}}; end
                                    default: begin dtcm_be <= 4'b1111; dtcm_wdata <= s0_ra; end
                                endcase
                            end else begin
                                if (uop0.set_flags) cpsr_nzcv <= s0_xnzcv;
                                if (uop0.rd_write)
                                    write_banked_gpr(uop0.rd, cpsr_mode, s0_xres);
                            end
                        end

                        // Commit Slot 1 (may override same destination or branch!)
                        if (s1_pass) begin
                            if (uop1.uclass == UOP_BRANCH) begin
                                if (!uop1.cbz_check ||
                                    (!uop1.cbz_nz && s1_rn == 32'd0) ||
                                    (uop1.cbz_nz && s1_rn != 32'd0)) begin
                                    if (uop1.branch_link)
                                        write_banked_gpr(4'd14, cpsr_mode, cpsr_t ? (next_seq_pc | 32'd1) : next_seq_pc);
                                    if (uop1.sub_op == 4'd1) cpsr_t <= 1'b1;
                                    pc      <= (pc_slot1 + (cpsr_t ? 32'd4 : 32'd8) + uop1.imm32) & (cpsr_t ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                                    cpsr_it <= 8'h00;
                                end else begin
                                    pc <= next_seq_pc;
                                end
                            end else begin
                                if (uop1.set_flags) cpsr_nzcv <= s1_nzcv;
                                if (uop1.rd_write)
                                    write_banked_gpr(uop1.rd, cpsr_mode, s1_xres);
                                pc <= next_seq_pc;
                            end
                        end else begin
                            pc <= next_seq_pc;
                        end
                    end
                    // 6. Single-Issue Slot 0 Path (Mul/Div, Load/Store + MPU check, BX/Interworking, CP15, Exceptions)
                    else begin
                        logic [31:0] step_pc;
                        step_pc      = pc_slot1;
                        perf_instret <= perf_instret + 32'd1;
                        pc           <= step_pc;

                        if (cpsr_t && it_is_active(cpsr_it) && uop0.uclass != UOP_IT)
                            cpsr_it <= it_advance(cpsr_it);

                        if (eval_cond(uop0.cond, cpsr_nzcv)) begin
                            case (uop0.uclass)
                                UOP_IT: cpsr_it <= uop0.sysm;

                                UOP_ALU, UOP_MOVT, UOP_MUL, UOP_DIV, UOP_BITFIELD, UOP_MISC: begin
                                    if (uop0.set_flags && !(uop0.rd_write && uop0.rd == 4'd15))
                                        cpsr_nzcv <= s0_xnzcv;
                                    cpsr_q <= cpsr_q | s0_xq;
                                    if (uop0.rd_write) begin
                                        if (uop0.rd == 4'd15) begin
                                            if (uop0.set_flags && cpsr_mode != MODE_USR && cpsr_mode != MODE_SYS) begin
                                                // Exception return: SUBS/MOVS PC, LR, #imm -> restore CPSR <= SPSR!
                                                logic [31:0] restored;
                                                restored = read_spsr(cpsr_mode);
                                                `RT4_UNPACK_CPSR(restored);
                                                pc <= s0_xres & (restored[5] ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                                            end else begin
                                                // ARMv7 ALUWritePC: interworks via bit[0] when executed in ARM state
                                                logic new_t;
                                                new_t   = cpsr_t ? 1'b1 : s0_xres[0];
                                                cpsr_t  <= new_t;
                                                pc      <= s0_xres & (new_t ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                                                cpsr_it <= 8'h00;
                                            end
                                        end else begin
                                            write_banked_gpr(uop0.rd, cpsr_mode, s0_xres);
                                        end
                                    end
                                end

                                UOP_MULL: begin
                                    if (uop0.set_flags) cpsr_nzcv <= s0_xnzcv;
                                    write_banked_gpr(uop0.rd, cpsr_mode, s0_xres);
                                    write_banked_gpr(uop0.ra, cpsr_mode, s0_xres_hi);
                                end

                                UOP_BRANCH: begin
                                    if (!uop0.cbz_check ||
                                        (!uop0.cbz_nz && s0_rn == 32'd0) ||
                                        (uop0.cbz_nz && s0_rn != 32'd0)) begin
                                        if (uop0.branch_link)
                                            write_banked_gpr(4'd14, cpsr_mode, cpsr_t ? (step_pc | 32'd1) : step_pc);
                                        if (uop0.sub_op == 4'd1) begin
                                            cpsr_t <= 1'b1; // A32 BLX(imm) -> Thumb
                                            pc     <= (pc + 32'd8 + uop0.imm32) & 32'hFFFF_FFFE;
                                        end else if (uop0.sub_op == 4'd2) begin
                                            cpsr_t <= 1'b0; // T32 BLX(imm) -> ARM (Align(PC+4, 4))
                                            pc     <= (((pc + 32'd4) & 32'hFFFF_FFFC) + uop0.imm32) & 32'hFFFF_FFFC;
                                        end else begin
                                            pc <= (pc + (cpsr_t ? 32'd4 : 32'd8) + uop0.imm32) & (cpsr_t ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                                        end
                                        cpsr_it <= 8'h00;
                                    end
                                end

                                UOP_BX: begin
                                    if (uop0.branch_link)
                                        write_banked_gpr(4'd14, cpsr_mode, cpsr_t ? (step_pc | 32'd1) : step_pc);
                                    cpsr_t  <= s0_rm[0];
                                    pc      <= s0_rm[0] ? {s0_rm[31:1], 1'b0} : {s0_rm[31:2], 2'b00};
                                    cpsr_it <= 8'h00;
                                end

                                UOP_SVC_SMC: begin
                                    spsr_svc  <= pack_cpsr();
                                    svc_lr    <= step_pc;
                                    cpsr_mode <= MODE_SVC;
                                    cpsr_i    <= 1'b1;
                                    cpsr_t    <= 1'b0;
                                    cpsr_it   <= 8'h00;
                                    pc        <= 32'h0000_0008;
                                end

                                UOP_LOAD: begin
                                    if (s0_mpu_res[5]) begin
                                        `RT4_ENTER_DABT(pc, ls_eff, 1'b0, s0_mpu_res[4:0]);
                                    end else begin
                                        // Zero-Wait-State Single-Cycle DTCM Load!
                                        logic [31:0] f_rval;
                                        logic [7:0]  f_rb;
                                        logic [15:0] f_rh;
                                        if (uop0.mem_wb && uop0.rn != uop0.rd)
                                            write_banked_gpr(uop0.rn, cpsr_mode, ls_wb);
                                        if (uop0.mem_excl) begin
                                            excl_armed <= 1'b1;
                                            excl_addr  <= ls_eff[31:2];
                                            excl_access <= {ls_eff[1:0],uop0.mem_size};
                                        end
                                        f_rb = (dtcm_rdata_f >> (ls_eff[1:0] * 8)) & 8'hFF;
                                        f_rh = ls_eff[1] ? dtcm_rdata_f[31:16] : dtcm_rdata_f[15:0];
                                        case (uop0.mem_size)
                                            2'b00: f_rval = uop0.mem_signed ? {{24{f_rb[7]}}, f_rb} : {24'd0, f_rb};
                                            2'b01: f_rval = uop0.mem_signed ? {{16{f_rh[15]}}, f_rh} : {16'd0, f_rh};
                                            default: f_rval = dtcm_rdata_f;
                                        endcase
                                        if (uop0.rd == 4'd15) begin
                                            cpsr_t  <= f_rval[0];
                                            pc      <= f_rval[0] ? {f_rval[31:1], 1'b0} : {f_rval[31:2], 2'b00};
                                            cpsr_it <= 8'h00;
                                        end else begin
                                            write_banked_gpr(uop0.rd, cpsr_mode, f_rval);
                                        end
                                    end
                                end

                                UOP_STORE: begin
                                    if (s0_mpu_res[5]) begin
                                        `RT4_ENTER_DABT(pc, ls_eff, 1'b1, s0_mpu_res[4:0]);
                                    end else begin
                                        if (uop0.mem_wb)
                                            write_banked_gpr(uop0.rn, cpsr_mode, ls_wb);
                                        if (uop0.mem_excl) begin
                                            excl_armed <= 0;
                                            if (excl_armed && excl_addr == ls_eff[31:2] &&
                                                excl_access == {ls_eff[1:0],uop0.mem_size}) begin
                                                write_banked_gpr(uop0.rd, cpsr_mode, 32'd0);
                                                dtcm_req   <= 1'b1;
                                                dtcm_we    <= 1'b1;
                                                dtcm_addr <= {ls_eff[31:2],2'b00};
                                                case(uop0.mem_size)
                                                    0: begin dtcm_be <= 4'b0001 << ls_eff[1:0]; dtcm_wdata <= {4{s0_ra[7:0]}}; end
                                                    1: begin dtcm_be <= ls_eff[1] ? 4'hc : 4'h3; dtcm_wdata <= {2{s0_ra[15:0]}}; end
                                                    default: begin dtcm_be <= 4'hf; dtcm_wdata <= s0_ra; end
                                                endcase
                                            end else begin
                                                write_banked_gpr(uop0.rd, cpsr_mode, 32'd1);
                                            end
                                        end else begin
                                            dtcm_req  <= 1'b1;
                                            dtcm_we   <= 1'b1;
                                            dtcm_addr <= {ls_eff[31:2], 2'b00};
                                            case (uop0.mem_size)
                                                2'b00: begin dtcm_be <= (4'b0001 << ls_eff[1:0]); dtcm_wdata <= {4{s0_ra[7:0]}}; end
                                                2'b01: begin dtcm_be <= ls_eff[1] ? 4'b1100 : 4'b0011; dtcm_wdata <= {2{s0_ra[15:0]}}; end
                                                default: begin dtcm_be <= 4'b1111; dtcm_wdata <= s0_ra; end
                                            endcase
                                        end
                                    end
                                end

                                UOP_MULTI_MEM: begin
                                    if (uop0.sub_op[3:2] == 2'b01) begin
                                        // LDRD / STRD (2 consecutive words)
                                        logic [31:0] doff, dwb, dstart;
                                        logic [5:0]  mr0, mr1;
                                        logic        is_wr;
                                        is_wr  = ~uop0.sub_op[0];
                                        doff   = uop0.use_imm ? uop0.imm32 : s0_rm;
                                        dwb    = uop0.mem_add ? (s0_rn + doff) : (s0_rn - doff);
                                        dstart = uop0.mem_pre ? dwb : s0_rn;
                                        mr0    = mpu_access(dstart, is_wr, is_priv, 1'b0);
                                        mr1    = mpu_access(dstart + 32'd4, is_wr, is_priv, 1'b0);
                                        if (mr0[5] || mr1[5]) begin
                                            logic [31:0] df_a;
                                            logic [4:0]  df_s;
                                            df_a = mr0[5] ? dstart : (dstart + 32'd4);
                                            df_s = mr0[5] ? mr0[4:0] : mr1[4:0];
                                            `RT4_ENTER_DABT(pc, df_a, is_wr, df_s);
                                        end else begin
                                            multi_kind     <= 2'b01;
                                            multi_is_load  <= uop0.sub_op[0];
                                            multi_step_idx <= 2'd0;
                                            multi_addr     <= dstart;
                                            multi_rn       <= uop0.rn;
                                            multi_wb_mode  <= cpsr_mode;
                                            multi_do_wb    <= uop0.mem_wb && !(uop0.sub_op[0] && (uop0.rn == uop0.rd || uop0.rn == uop0.ra));
                                            multi_wb_val   <= dwb;
                                            multi_cur_reg  <= uop0.rd;
                                            multi_rt2      <= uop0.ra;
                                            multi_w0       <= s0_rdv;
                                            multi_w1       <= s0_ra;
                                            state          <= RT_MULTI_STEP;
                                        end
                                    end else if (uop0.sub_op[3:2] == 2'b10) begin
                                        // SRS / RFE (privileged only)
                                        if (!is_priv) begin
                                            spsr_und  <= pack_cpsr();
                                            und_lr    <= pc + (cpsr_t ? 32'd2 : 32'd4);
                                            cpsr_mode <= MODE_UND;
                                            cpsr_i    <= 1'b1;
                                            cpsr_t    <= 1'b0;
                                            cpsr_it   <= 8'h00;
                                            pc        <= 32'h0000_0004;
                                        end else begin
                                            arm_mode_e   tm;
                                            logic [31:0] base_v, sstart, swb;
                                            logic [5:0]  mr0, mr1;
                                            logic        is_wr;
                                            is_wr  = ~uop0.sub_op[0];
                                            tm     = uop0.sub_op[0] ? cpsr_mode : arm_mode_e'(uop0.imm32[4:0]);
                                            base_v = uop0.sub_op[0] ? s0_rn : read_gpr(4'd13, tm, cpsr_t, pc);
                                            if (uop0.mem_add) begin
                                                sstart = base_v + (uop0.mem_pre ? 32'd4 : 32'd0);
                                                swb    = base_v + 32'd8;
                                            end else begin
                                                sstart = base_v - 32'd8 + (uop0.mem_pre ? 32'd0 : 32'd4);
                                                swb    = base_v - 32'd8;
                                            end
                                            mr0 = mpu_access(sstart, is_wr, is_priv, 1'b0);
                                            mr1 = mpu_access(sstart + 32'd4, is_wr, is_priv, 1'b0);
                                            if (mr0[5] || mr1[5]) begin
                                                logic [31:0] df_a;
                                                logic [4:0]  df_s;
                                                df_a = mr0[5] ? sstart : (sstart + 32'd4);
                                                df_s = mr0[5] ? mr0[4:0] : mr1[4:0];
                                                `RT4_ENTER_DABT(pc, df_a, is_wr, df_s);
                                            end else begin
                                                multi_kind     <= 2'b10;
                                                multi_is_load  <= uop0.sub_op[0]; // 1=RFE, 0=SRS
                                                multi_step_idx <= 2'd0;
                                                multi_addr     <= sstart;
                                                multi_rn       <= uop0.rn;
                                                multi_wb_mode  <= tm;
                                                multi_do_wb    <= uop0.mem_wb;
                                                multi_wb_val   <= swb;
                                                multi_w0       <= read_gpr(4'd14, cpsr_mode, cpsr_t, pc);
                                                multi_w1       <= read_spsr(cpsr_mode);
                                                state          <= RT_MULTI_STEP;
                                            end
                                        end
                                    end else begin
                                        // LDM / STM (with optional S-bit '^')
                                        if (uop0.sub_op[1] && !is_priv) begin
                                            spsr_und  <= pack_cpsr();
                                            und_lr    <= pc + (cpsr_t ? 32'd2 : 32'd4);
                                            cpsr_mode <= MODE_UND;
                                            cpsr_i    <= 1'b1;
                                            cpsr_t    <= 1'b0;
                                            cpsr_it   <= 8'h00;
                                            pc        <= 32'h0000_0004;
                                        end else begin
                                            logic [4:0]  nregs;
                                            logic [31:0] mstart, mwb, mend;
                                            logic [5:0]  mr0, mr1, mr2;
                                            logic        is_wr;
                                            is_wr = ~uop0.sub_op[0];
                                            nregs = popcount16(uop0.reglist);
                                            if (uop0.mem_add) begin
                                                mstart = s0_rn + (uop0.mem_pre ? 32'd4 : 32'd0);
                                                mwb    = s0_rn + {25'd0, nregs, 2'b00};
                                            end else begin
                                                mstart = s0_rn - {25'd0, nregs, 2'b00} + (uop0.mem_pre ? 32'd0 : 32'd4);
                                                mwb    = s0_rn - {25'd0, nregs, 2'b00};
                                            end
                                            mend = (nregs > 5'd1) ? (mstart + ({27'd0, nregs - 5'd1} << 2)) : mstart;
                                            mr0  = (nregs != 5'd0) ? mpu_access(mstart, is_wr, is_priv, 1'b0) : 6'd0;
                                            mr1  = (nregs > 5'd8)  ? mpu_access(mstart + 32'd32, is_wr, is_priv, 1'b0) : 6'd0;
                                            mr2  = (nregs > 5'd1)  ? mpu_access(mend, is_wr, is_priv, 1'b0) : 6'd0;
                                            if (mr0[5] || mr1[5] || mr2[5]) begin
                                                logic [31:0] df_a;
                                                logic [4:0]  df_s;
                                                df_a = mr0[5] ? mstart : (mr1[5] ? (mstart + 32'd32) : mend);
                                                df_s = mr0[5] ? mr0[4:0] : (mr1[5] ? mr1[4:0] : mr2[4:0]);
                                                `RT4_ENTER_DABT(pc, df_a, is_wr, df_s);
                                            end else begin
                                                multi_kind      <= 2'b00;
                                                multi_mask      <= uop0.reglist;
                                                multi_is_load   <= uop0.sub_op[0];
                                                multi_user_bank <= uop0.sub_op[1] && !(uop0.sub_op[0] && uop0.reglist[15]);
                                                multi_exc_ret   <= uop0.sub_op[1] && uop0.sub_op[0] && uop0.reglist[15];
                                                multi_rn        <= uop0.rn;
                                                multi_wb_mode   <= cpsr_mode;
                                                multi_do_wb     <= uop0.mem_wb && !(uop0.sub_op[0] && uop0.reglist[uop0.rn]);
                                                multi_addr      <= mstart;
                                                multi_wb_val    <= mwb;
                                                state           <= RT_MULTI_STEP;
                                            end
                                        end
                                    end
                                end

                                UOP_TBB: begin
                                    logic [31:0] taddr;
                                    logic [5:0]  tmr;
                                    taddr = ((uop0.rn == 4'd15) ? (pc + 32'd4) : s0_rn) +
                                            (uop0.sub_op[0] ? {s0_rm[30:0], 1'b0} : s0_rm);
                                    tmr   = mpu_access(taddr, 1'b0, is_priv, 1'b0);
                                    if (tmr[5]) begin
                                        `RT4_ENTER_DABT(pc, taddr, 1'b0, tmr[4:0]);
                                    end else begin
                                        tbb_is_half <= uop0.sub_op[0];
                                        tbb_base_pc <= pc + 32'd4;
                                        pend_boff   <= taddr[1:0];
                                        dtcm_req    <= 1'b1;
                                        dtcm_we     <= 1'b0;
                                        dtcm_addr   <= {taddr[31:2], 2'b00};
                                        state       <= RT_TBB_WAIT;
                                    end
                                end

                                UOP_CP15: begin
                                    if (cpsr_mode == MODE_USR) begin
                                        spsr_und  <= pack_cpsr();
                                        und_lr    <= pc + (cpsr_t ? 32'd2 : 32'd4);
                                        cpsr_mode <= MODE_UND;
                                        cpsr_i    <= 1'b1;
                                        cpsr_t    <= 1'b0;
                                        cpsr_it   <= 8'h00;
                                        pc        <= 32'h0000_0004;
                                    end else if (uop0.cp_read) begin
                                        logic [31:0] cp_val;
                                        case ({uop0.cp_crn, uop0.cp_crm, uop0.cp_opc2})
                                            {4'd0, 4'd0, 3'd0}: cp_val = 32'h4C07_C140; // Clean-room Legv7 RT4 MIDR
                                            {4'd0, 4'd0, 3'd4}: cp_val = 32'h0000_0800; // MPUIR: 8 unified PMSAv7 regions
                                            {4'd1, 4'd0, 3'd0}: cp_val = cp15_sctlr;
                                            {4'd5, 4'd0, 3'd0}: cp_val = cp15_dfsr;
                                            {4'd5, 4'd0, 3'd1}: cp_val = cp15_ifsr;
                                            {4'd6, 4'd0, 3'd0}: cp_val = cp15_dfar;
                                            {4'd6, 4'd0, 3'd2}: cp_val = cp15_ifar;
                                            {4'd6, 4'd2, 3'd0}: cp_val = {29'd0, mpu_rgnr};
                                            {4'd6, 4'd1, 3'd0}: cp_val = mpu_drbar[mpu_rgnr];
                                            {4'd6, 4'd1, 3'd2}: cp_val = mpu_drsr[mpu_rgnr];
                                            {4'd6, 4'd1, 3'd4}: cp_val = mpu_dracr[mpu_rgnr];
                                            {4'd9, 4'd13, 3'd0}: cp_val = perf_cycles;  // PMCCNTR cycle counter
                                            default:            cp_val = 32'd0;
                                        endcase
                                        write_banked_gpr(uop0.rd, cpsr_mode, cp_val);
                                    end else begin
                                        case ({uop0.cp_crn, uop0.cp_crm, uop0.cp_opc2})
                                            {4'd1, 4'd0, 3'd0}: cp15_sctlr          <= s0_rn;
                                            {4'd5, 4'd0, 3'd0}: cp15_dfsr           <= s0_rn;
                                            {4'd5, 4'd0, 3'd1}: cp15_ifsr           <= s0_rn;
                                            {4'd6, 4'd0, 3'd0}: cp15_dfar           <= s0_rn;
                                            {4'd6, 4'd0, 3'd2}: cp15_ifar           <= s0_rn;
                                            {4'd6, 4'd2, 3'd0}: mpu_rgnr            <= s0_rn[2:0];
                                            {4'd6, 4'd1, 3'd0}: mpu_drbar[mpu_rgnr] <= s0_rn;
                                            {4'd6, 4'd1, 3'd2}: mpu_drsr[mpu_rgnr]  <= s0_rn;
                                            {4'd6, 4'd1, 3'd4}: mpu_dracr[mpu_rgnr] <= s0_rn;
                                            default: ;
                                        endcase
                                    end
                                end

                                UOP_SYS_PSR: begin
                                    if (uop0.sub_op == 4'd0 || uop0.sub_op == 4'd2) begin
                                        // MRS Rd, CPSR/SPSR
                                        write_banked_gpr(uop0.rd, cpsr_mode, uop0.sub_op[1] ? read_spsr(cpsr_mode) : pack_cpsr());
                                    end else if (uop0.sub_op == 4'd1 || uop0.sub_op == 4'd3) begin
                                        // MSR CPSR/SPSR, Rn/imm
                                        logic [31:0] mval, bmask, cur_spsr;
                                        mval  = uop0.use_imm ? uop0.imm32 : s0_rn;
                                        bmask = {{8{uop0.sysm[3]}}, {8{uop0.sysm[2]}}, {8{uop0.sysm[1]}}, {8{uop0.sysm[0]}}};
                                        if (uop0.sub_op[1]) begin
                                            cur_spsr = (read_spsr(cpsr_mode) & ~bmask) | (mval & bmask);
                                            case (cpsr_mode)
                                                MODE_FIQ: spsr_fiq <= cur_spsr;
                                                MODE_IRQ: spsr_irq <= cur_spsr;
                                                MODE_SVC: spsr_svc <= cur_spsr;
                                                MODE_ABT: spsr_abt <= cur_spsr;
                                                MODE_UND: spsr_und <= cur_spsr;
                                                default: ;
                                            endcase
                                        end else begin
                                            if (uop0.sysm[3]) {cpsr_nzcv, cpsr_q} <= mval[31:27];
                                            if (uop0.sysm[0] && cpsr_mode != MODE_USR) begin
                                                cpsr_i    <= mval[7];
                                                cpsr_f    <= mval[6];
                                                cpsr_mode <= arm_mode_e'(mval[4:0]);
                                            end
                                        end
                                    end else if (uop0.sub_op == 4'd4 && cpsr_mode != MODE_USR) begin
                                        // A32 / T32.W CPS / CPSID / CPSIE
                                        if (uop0.imm32[19]) begin
                                            if (uop0.imm32[7]) cpsr_i <= uop0.imm32[18];
                                            if (uop0.imm32[6]) cpsr_f <= uop0.imm32[18];
                                        end
                                        if (uop0.imm32[17])
                                            cpsr_mode <= arm_mode_e'(uop0.imm32[4:0]);
                                    end else if (uop0.sub_op == 4'd5 && cpsr_mode != MODE_USR) begin
                                        // T16 CPSID / CPSIE
                                        if (uop0.imm32[1]) cpsr_i <= uop0.imm32[4];
                                        if (uop0.imm32[0]) cpsr_f <= uop0.imm32[4];
                                    end
                                end

                                UOP_BARRIER: begin
                                    if (uop0.sub_op == 4'd1 || uop0.sub_op == 4'd2)
                                        excl_armed <= 1'b0;
                                end

                                default: ;
                            endcase
                        end
                    end
                end

                RT_LOAD_WAIT: begin
                    logic [31:0] rval;
                    logic [7:0]  rb;
                    logic [15:0] rh;
                    rb = (dtcm_rdata_f >> (pend_boff * 8)) & 8'hFF;
                    rh = pend_boff[1] ? dtcm_rdata_f[31:16] : dtcm_rdata_f[15:0];
                    case (pend_size)
                        2'b00: rval = pend_signed ? {{24{rb[7]}}, rb} : {24'd0, rb};
                        2'b01: rval = pend_signed ? {{16{rh[15]}}, rh} : {16'd0, rh};
                        default: rval = dtcm_rdata_f;
                    endcase
                    if (pend_rd == 4'd15) begin
                        cpsr_t  <= rval[0];
                        pc      <= rval[0] ? {rval[31:1], 1'b0} : {rval[31:2], 2'b00};
                        cpsr_it <= 8'h00;
                    end else begin
                        write_banked_gpr(pend_rd, cpsr_mode, rval);
                    end
                    state <= RT_RUN;
                end

                RT_MULTI_STEP: begin
                    if (multi_kind != 2'b00) begin
                        // 2-word operations: LDRD/STRD (01) and SRS/RFE (10)
                        if (!multi_is_load) begin
                            dtcm_req  <= 1'b1;
                            dtcm_we   <= 1'b1;
                            dtcm_be   <= 4'b1111;
                            dtcm_addr <= {multi_addr[31:2], 2'b00};
                            if (multi_step_idx == 2'd0) begin
                                dtcm_wdata     <= multi_w0;
                                multi_addr     <= multi_addr + 32'd4;
                                multi_step_idx <= 2'd1;
                            end else begin
                                dtcm_wdata <= multi_w1;
                                if (multi_do_wb)
                                    write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                                state <= RT_RUN;
                            end
                        end else begin
                            dtcm_req   <= 1'b1;
                            dtcm_we    <= 1'b0;
                            dtcm_addr  <= {multi_addr[31:2], 2'b00};
                            multi_addr <= multi_addr + 32'd4;
                            state      <= RT_MULTI_WAIT;
                        end
                    end else if (multi_mask == 16'd0) begin
                        if (multi_do_wb)
                            write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                        state <= RT_RUN;
                    end else begin
                        logic [3:0] r;
                        r = lowest_bit16(multi_mask);
                        multi_mask <= multi_mask & ~(16'd1 << r);
                        multi_addr <= multi_addr + 32'd4;
                        if (multi_is_load) begin
                            if (multi_do_wb && multi_mask == (16'd1 << r) && multi_rn != r) begin
                                write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                                multi_do_wb <= 1'b0;
                            end
                            multi_cur_reg <= r;
                            dtcm_req      <= 1'b1;
                            dtcm_we       <= 1'b0;
                            dtcm_addr     <= {multi_addr[31:2], 2'b00};
                            state         <= RT_MULTI_WAIT;
                        end else begin
                            dtcm_req   <= 1'b1;
                            dtcm_we    <= 1'b1;
                            dtcm_be    <= 4'b1111;
                            dtcm_addr  <= {multi_addr[31:2], 2'b00};
                            dtcm_wdata <= read_gpr(r, multi_user_bank ? MODE_USR : cpsr_mode, cpsr_t, pc);
                        end
                    end
                end

                RT_MULTI_WAIT: begin
                    if (multi_kind == 2'b01) begin
                        // LDRD
                        if (multi_step_idx == 2'd0) begin
                            write_banked_gpr(multi_cur_reg, cpsr_mode, dtcm_rdata_f);
                            multi_step_idx <= 2'd1;
                            state          <= RT_MULTI_STEP;
                        end else begin
                            write_banked_gpr(multi_rt2, cpsr_mode, dtcm_rdata_f);
                            if (multi_do_wb)
                                write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                            state <= RT_RUN;
                        end
                    end else if (multi_kind == 2'b10) begin
                        // RFE
                        if (multi_step_idx == 2'd0) begin
                            multi_w0       <= dtcm_rdata_f;
                            multi_step_idx <= 2'd1;
                            state          <= RT_MULTI_STEP;
                        end else begin
                            if (multi_do_wb)
                                write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                            `RT4_UNPACK_CPSR(dtcm_rdata_f);
                            pc    <= multi_w0 & (dtcm_rdata_f[5] ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                            state <= RT_RUN;
                        end
                    end else if (multi_cur_reg == 4'd15) begin
                        if (multi_do_wb) begin
                            write_banked_gpr(multi_rn, multi_wb_mode, multi_wb_val);
                            multi_do_wb <= 1'b0;
                        end
                        if (multi_exc_ret) begin
                            logic [31:0] restored;
                            restored = read_spsr(cpsr_mode);
                            `RT4_UNPACK_CPSR(restored);
                            pc <= dtcm_rdata_f & (restored[5] ? 32'hFFFF_FFFE : 32'hFFFF_FFFC);
                        end else begin
                            cpsr_t  <= dtcm_rdata_f[0];
                            pc      <= dtcm_rdata_f[0] ? {dtcm_rdata_f[31:1], 1'b0} : {dtcm_rdata_f[31:2], 2'b00};
                            cpsr_it <= 8'h00;
                        end
                        state <= RT_RUN;
                    end else begin
                        write_banked_gpr(multi_cur_reg, multi_user_bank ? MODE_USR : cpsr_mode, dtcm_rdata_f);
                        state <= RT_MULTI_STEP;
                    end
                end

                RT_TBB_WAIT: begin
                    logic [15:0] off_val;
                    if (tbb_is_half)
                        off_val = pend_boff[1] ? dtcm_rdata_f[31:16] : dtcm_rdata_f[15:0];
                    else
                        off_val = {8'd0, (dtcm_rdata_f >> (pend_boff * 8)) & 8'hFF};
                    pc      <= (tbb_base_pc + {15'd0, off_val, 1'b0}) & 32'hFFFF_FFFE;
                    cpsr_it <= 8'h00;
                    state   <= RT_RUN;
                end

                default: state <= RT_RUN;
            endcase
        end
    end

    assign dbg_pc   = pc;
    assign dbg_cpsr = {cpsr_nzcv, cpsr_q, cpsr_it[1:0], 9'd0, cpsr_it[7:2], 2'b00, cpsr_i, cpsr_f, cpsr_t, cpsr_mode};
    assign dbg_r0   = usr_r[0];
    assign dbg_r1   = usr_r[1];
    assign dbg_r2   = usr_r[2];
    assign dbg_r3   = usr_r[3];
    assign dbg_dfsr = cp15_dfsr;
    assign dbg_dfar = cp15_dfar;

    `undef RT4_UNPACK_CPSR
    `undef RT4_ENTER_DABT

endmodule
