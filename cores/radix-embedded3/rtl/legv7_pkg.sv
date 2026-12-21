`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_pkg.sv
// Clean-Room Legv7 Architectural & Internal Micro-Op (LegUop) Definitions
// ZERO RV32 ISA logic: pure Legv7 frontend -> RISC-like internal micro-ops.
// Default PATENT_EPOCH = 2026 (strictly expired patents as of 2026-12-16).
////////////////////////////////////////////////////////////////////////////////

package legv7_pkg;

    // Architectural modes (A/R profiles)
    typedef enum logic [4:0] {
        MODE_USR = 5'b10000,
        MODE_FIQ = 5'b10001,
        MODE_IRQ = 5'b10010,
        MODE_SVC = 5'b10011,
        MODE_MON = 5'b10110, // TrustZone Gen-1 Monitor (US7949866B2 expired 2024-02-28)
        MODE_ABT = 5'b10111,
        MODE_UND = 5'b11011,
        MODE_SYS = 5'b11111
    } arm_mode_e;

    // Internal Clean-Room Micro-Op Classes
    typedef enum logic [4:0] {
        UOP_NOP       = 5'd0,
        UOP_ALU       = 5'd1,
        UOP_MOVT      = 5'd2,
        UOP_MUL       = 5'd3,
        UOP_MULL      = 5'd4,
        UOP_DIV       = 5'd5,
        UOP_BITFIELD  = 5'd6,
        UOP_MISC      = 5'd7,  // CLZ, REV, UXTB, SXTB, QADD/QSUB
        UOP_LOAD      = 5'd8,
        UOP_STORE     = 5'd9,
        UOP_MULTI_MEM = 5'd10, // PUSH, POP, LDM, STM cracked by micro-sequencer
        UOP_TBB       = 5'd11, // Table branch TBB/TBH
        UOP_BRANCH    = 5'd12, // B, BL, CBZ, CBNZ
        UOP_BX        = 5'd13, // BX, BLX (register interworking / EXC_RETURN)
        UOP_IT        = 5'd14, // Thumb-2 IT predication block (US7178011B2 expired 2024-12-12)
        UOP_SYS_PSR   = 5'd15, // MRS, MSR, CPSID, CPSIE, CPS
        UOP_SVC_SMC   = 5'd16, // SVC, SMC
        UOP_BARRIER   = 5'd17, // DMB, DSB, ISB, CLREX, WFI, WFE, SEV
        UOP_CP15      = 5'd18, // MCR / MRC p15
        UOP_VFP       = 5'd19, // VFPv3-D16 CP10 (US6282634B1 expired 2018)
        FP_EXT        = 5'd21, // Serialized D16 and scalar extension
        UOP_DUAL_MEM  = 5'd20  // LDRD / STRD (rd = Rt, ra = Rt2), cracked into 2 word micro-steps
    } uop_class_e;

    // ALU DP Opcodes (matches architectural 4-bit DP table)
    localparam logic [3:0]
        ALU_AND = 4'h0,
        ALU_EOR = 4'h1,
        ALU_SUB = 4'h2,
        ALU_RSB = 4'h3,
        ALU_ADD = 4'h4,
        ALU_ADC = 4'h5,
        ALU_SBC = 4'h6,
        ALU_RSC = 4'h7,
        ALU_TST = 4'h8,
        ALU_TEQ = 4'h9,
        ALU_CMP = 4'hA,
        ALU_CMN = 4'hB,
        ALU_ORR = 4'hC,
        ALU_MOV = 4'hD,
        ALU_BIC = 4'hE,
        ALU_MVN = 4'hF;

    // Misc / DSP sub-ops
    localparam logic [3:0]
        MISC_CLZ   = 4'd0,
        MISC_REV   = 4'd1,
        MISC_UXTB  = 4'd2,
        MISC_SXTB  = 4'd3,
        MISC_QADD  = 4'd4,
        MISC_QSUB  = 4'd5,
        MISC_QDADD = 4'd6,
        MISC_QDSUB = 4'd7,
        BF_BFI     = 4'd8,
        BF_BFC     = 4'd9,
        BF_UBFX    = 4'd10,
        BF_SBFX    = 4'd11;

    // Additional UOP_MISC sub-ops (share 4-bit space with BF_* which are UOP_BITFIELD-only)
    localparam logic [3:0]
        MISC_UXTH  = 4'd8,
        MISC_SXTH  = 4'd9,
        MISC_REV16 = 4'd10,
        MISC_REVSH = 4'd11,
        MISC_RBIT  = 4'd12;

    // VFPv3-D16 sub-ops
    typedef enum logic [3:0] {
        VFP_NOP     = 4'd0,
        VFP_ADD_F32 = 4'd1,
        VFP_SUB_F32 = 4'd2,
        VFP_MUL_F32 = 4'd3,
        VFP_MLA_F32 = 4'd4,
        VFP_MLS_F32 = 4'd5,
        VFP_CMP_F32 = 4'd6,
        VFP_CMPZ_F32= 4'd7,
        VFP_MOV_G2S = 4'd8,  // VMOV Sn, Rt
        VFP_MOV_S2G = 4'd9,  // VMOV Rt, Sn
        VFP_MOV_S2S = 4'd10, // VMOV Sd, Sm
        VFP_MRS     = 4'd11, // VMRS Rt/APSR_nzcv, FPSCR
        VFP_LDR_32  = 4'd12,
        VFP_STR_32  = 4'd13,
        VFP_ABS     = 4'd14,
        VFP_MSR     = 4'd15
    } vfp_op_e;

    // Decoded Clean-Room Internal Micro-Op
    typedef struct packed {
        logic         valid;
        logic         illegal;
        logic         quarantined; // Blocked by active post-2026 patent!
        logic         is_32bit;    // 1 = 32-bit instr (+4), 0 = 16-bit instr (+2)
        logic [31:0]  pc;
        logic [3:0]   cond;
        uop_class_e   uclass;
        logic [3:0]   alu_op;
        logic [3:0]   sub_op;
        logic         set_flags;
        logic         rd_write;
        logic [3:0]   rd;          // Primary destination (or RdLo / Rt)
        logic [3:0]   rn;          // Source 1 (Base register)
        logic [3:0]   rm;          // Source 2 (Shifted / Index register)
        logic [3:0]   ra;          // Source 3 (Accumulate / Shift-reg / RdHi / STREX Rd)
        logic         use_imm;
        logic [31:0]  imm32;
        logic         imm_c_valid;
        logic         imm_c;
        logic [1:0]   sh_type;     // 00=LSL, 01=LSR, 10=ASR, 11=ROR
        logic [4:0]   sh_amt;
        logic         sh_by_reg;
        logic         is_rrx;
        logic         is_signed;
        // Memory attributes
        logic [1:0]   mem_size;    // 00=B, 01=H, 10=W
        logic         mem_signed;
        logic         mem_pre;
        logic         mem_add;
        logic         mem_wb;
        logic         mem_excl;
        logic [15:0]  reglist;
        // Branch / System / Coprocessor
        logic         branch_link;
        logic         cbz_check;
        logic         cbz_nz;
        logic [7:0]   sysm;
        logic [3:0]   cp_crn;
        logic [3:0]   cp_crm;
        logic [2:0]   cp_opc1;
        logic [2:0]   cp_opc2;
        logic         cp_read;     // 1 = MRC, 0 = MCR
        vfp_op_e      vfp_op;
        logic [4:0]   vfp_vd;
        logic [4:0]   vfp_vn;
        logic [4:0]   vfp_vm;
    } leg_uop_t;

    // Architectural Condition Code Evaluator (NZCV = {N, Z, C, V})
    function automatic logic eval_cond(input logic [3:0] cond, input logic [3:0] nzcv);
        logic N, Z, C, V;
        {N, Z, C, V} = nzcv;
        case (cond)
            4'h0: return Z;                  // EQ
            4'h1: return ~Z;                 // NE
            4'h2: return C;                  // CS / HS
            4'h3: return ~C;                 // CC / LO
            4'h4: return N;                  // MI
            4'h5: return ~N;                 // PL
            4'h6: return V;                  // VS
            4'h7: return ~V;                 // VC
            4'h8: return C & ~Z;             // HI
            4'h9: return ~C | Z;             // LS
            4'hA: return (N == V);           // GE
            4'hB: return (N != V);           // LT
            4'hC: return ~Z & (N == V);      // GT
            4'hD: return Z | (N != V);       // LE
            4'hE: return 1'b1;               // AL
            default: return 1'b1;            // Unconditional space
        endcase
    endfunction

    // Thumb-2 IT Block Helpers (US7178011B2 - Expired 2024-12-12)
    function automatic logic it_is_active(input logic [7:0] it_state);
        return (it_state[3:0] != 4'b0000);
    endfunction

    function automatic logic [3:0] it_current_cond(input logic [7:0] it_state);
        return (it_state[3:0] != 4'b0000) ? it_state[7:4] : 4'hE;
    endfunction

    function automatic logic [7:0] it_advance(input logic [7:0] it_state);
        if (it_state[2:0] == 3'b000)
            return 8'h00;
        else
            return {it_state[7:5], it_state[3], it_state[2:0], 1'b0};
    endfunction

    // Thumb-2 12-bit Modified Immediate Expander
    function automatic logic [32:0] expand_t32_mod_imm(input logic [11:0] imm12, input logic cin);
        logic [31:0] val;
        logic        cout;
        logic [4:0]  rot;
        logic [31:0] base8;
        if (imm12[11:10] == 2'b00) begin
            cout = cin;
            case (imm12[9:8])
                2'b00: val = {24'd0, imm12[7:0]};
                2'b01: val = {8'd0, imm12[7:0], 8'd0, imm12[7:0]};
                2'b10: val = {imm12[7:0], 8'd0, imm12[7:0], 8'd0};
                2'b11: val = {4{imm12[7:0]}};
            endcase
        end else begin
            rot   = imm12[11:7];
            base8 = {24'd0, 1'b1, imm12[6:0]};
            val   = (base8 >> rot) | (base8 << (6'd32 - {1'b0, rot}));
            cout  = val[31];
        end
        return {cout, val};
    endfunction

    // ARM A32 12-bit Rotated Immediate Expander
    function automatic logic [32:0] expand_a32_imm12(input logic [11:0] imm12, input logic cin);
        logic [4:0]  rot2;
        logic [31:0] base8;
        logic [31:0] val;
        logic        cout;
        rot2  = {imm12[11:8], 1'b0};
        base8 = {24'd0, imm12[7:0]};
        if (rot2 == 5'd0) begin
            val  = base8;
            cout = cin;
        end else begin
            val  = (base8 >> rot2) | (base8 << (6'd32 - {1'b0, rot2}));
            cout = val[31];
        end
        return {cout, val};
    endfunction

endpackage
