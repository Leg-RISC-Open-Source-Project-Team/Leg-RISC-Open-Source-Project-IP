`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_t32_decoder.sv
// Clean-Room Legv7 Mixed 16-bit (T16) & 32-bit (T32) Variable-Length Decoder
// Supports Thumb-1, Thumb-2 (IT predication US7178011B2 expired 2024-12-12),
// Hardware Divide (SDIV/UDIV), Bitfields, Table Branch (TBB/TBH), Sync, VFP/CP15.
////////////////////////////////////////////////////////////////////////////////

module legv7_t32_decoder
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter bit ALLOW_HW_DIV = 1'b1,
    parameter bit ALLOW_VFP    = 1'b0,
    parameter bit ALLOW_CP     = 1'b1
)(
    input  logic [15:0] hw0,
    input  logic [15:0] hw1,
    input  logic [31:0] pc,
    input  logic [7:0]  it_state,
    input  logic        cin,
    output leg_uop_t    uop
);

    logic        is_wide;
    logic        in_it;
    logic [3:0]  it_cond;
    logic [32:0] mod_imm;
    leg_uop_t    cp_uop;

    assign is_wide = (hw0[15:11] == 5'b11101) || (hw0[15:11] == 5'b11110) || (hw0[15:11] == 5'b11111);
    assign in_it   = it_is_active(it_state);
    assign it_cond = it_current_cond(it_state);

    // Delegate 32-bit Coprocessor/VFP encodings in T32 ({0xE, hw0[11:0], hw1})
    // Pure M-profile cores (ALLOW_CP=0, ALLOW_VFP=0) fault on CP encodings (NOCP) without instantiating A32 sub-decoder.
    generate
        if (ALLOW_CP || ALLOW_VFP) begin : gen_cp_subdec
            legv7_a32_decoder #(
                .PATENT_EPOCH(PATENT_EPOCH),
                .ALLOW_HW_DIV(ALLOW_HW_DIV),
                .ALLOW_VFP   (ALLOW_VFP)
            ) u_cp_subdec (
                .instr ({4'hE, hw0[11:0], hw1}),
                .pc    (pc),
                .cin   (cin),
                .uop   (cp_uop)
            );
        end else begin : gen_no_cp_subdec
            always_comb begin
                cp_uop         = '0;
                cp_uop.valid   = 1'b1;
                cp_uop.pc      = pc;
                cp_uop.illegal = 1'b1;
            end
        end
    endgenerate

    always_comb begin
        uop          = '0;
        uop.valid    = 1'b1;
        uop.is_32bit = is_wide;
        uop.pc       = pc;
        uop.cond     = it_cond;
        uop.uclass   = UOP_NOP;
        uop.mem_size = 2'b10;
        uop.mem_pre  = 1'b1;
        uop.mem_add  = 1'b1;
        mod_imm      = expand_t32_mod_imm({hw0[10], hw1[14:12], hw1[7:0]}, cin);

        if (!is_wide) begin
            // =================================================================
            // 16-BIT T16 INSTRUCTIONS (hw0)
            // =================================================================
            casez (hw0)
                // Shift by immediate: 000 op[1:0] imm5 Rm Rd (op != 11)
                16'b000_0?_?????_???_???,
                16'b000_10_?????_???_???: begin
                    uop.uclass    = UOP_ALU;
                    uop.alu_op    = ALU_MOV;
                    uop.set_flags = ~in_it;
                    uop.rd        = {1'b0, hw0[2:0]};
                    uop.rm        = {1'b0, hw0[5:3]};
                    uop.rd_write  = 1'b1;
                    uop.sh_type   = hw0[12:11];
                    uop.sh_amt    = hw0[10:6];
                end

                // ADD / SUB 3-reg or 3-bit imm: 00011 I op Rm/imm3 Rn Rd
                16'b00011_?_?_???_???_???: begin
                    uop.uclass    = UOP_ALU;
                    uop.alu_op    = hw0[9] ? ALU_SUB : ALU_ADD;
                    uop.set_flags = ~in_it;
                    uop.rd        = {1'b0, hw0[2:0]};
                    uop.rn        = {1'b0, hw0[5:3]};
                    uop.rd_write  = 1'b1;
                    if (hw0[10]) begin
                        uop.use_imm = 1'b1;
                        uop.imm32   = {29'd0, hw0[8:6]};
                    end else begin
                        uop.rm = {1'b0, hw0[8:6]};
                    end
                end

                // MOV / CMP / ADD / SUB imm8: 001 op[1:0] Rdn imm8
                16'b001_??_???_????????: begin
                    uop.uclass    = UOP_ALU;
                    uop.use_imm   = 1'b1;
                    uop.imm32     = {24'd0, hw0[7:0]};
                    uop.rd        = {1'b0, hw0[10:8]};
                    uop.rn        = {1'b0, hw0[10:8]};
                    case (hw0[12:11])
                        2'b00: begin uop.alu_op = ALU_MOV; uop.rd_write = 1'b1; uop.set_flags = ~in_it; end
                        2'b01: begin uop.alu_op = ALU_CMP; uop.rd_write = 1'b0; uop.set_flags = 1'b1;   end
                        2'b10: begin uop.alu_op = ALU_ADD; uop.rd_write = 1'b1; uop.set_flags = ~in_it; end
                        2'b11: begin uop.alu_op = ALU_SUB; uop.rd_write = 1'b1; uop.set_flags = ~in_it; end
                    endcase
                end

                // Data-processing low registers: 010000 op[3:0] Rm Rdn
                16'b010000_????_???_???: begin
                    uop.uclass    = UOP_ALU;
                    uop.set_flags = ~in_it;
                    uop.rd        = {1'b0, hw0[2:0]};
                    uop.rn        = {1'b0, hw0[2:0]};
                    uop.rm        = {1'b0, hw0[5:3]};
                    uop.rd_write  = 1'b1;
                    case (hw0[9:6])
                        4'h0: uop.alu_op = ALU_AND;
                        4'h1: uop.alu_op = ALU_EOR;
                        4'h2: begin uop.alu_op = ALU_MOV; uop.rm = {1'b0, hw0[2:0]}; uop.ra = {1'b0, hw0[5:3]}; uop.sh_type = 2'b00; uop.sh_by_reg = 1'b1; end
                        4'h3: begin uop.alu_op = ALU_MOV; uop.rm = {1'b0, hw0[2:0]}; uop.ra = {1'b0, hw0[5:3]}; uop.sh_type = 2'b01; uop.sh_by_reg = 1'b1; end
                        4'h4: begin uop.alu_op = ALU_MOV; uop.rm = {1'b0, hw0[2:0]}; uop.ra = {1'b0, hw0[5:3]}; uop.sh_type = 2'b10; uop.sh_by_reg = 1'b1; end
                        4'h5: uop.alu_op = ALU_ADC;
                        4'h6: uop.alu_op = ALU_SBC;
                        4'h7: begin uop.alu_op = ALU_MOV; uop.rm = {1'b0, hw0[2:0]}; uop.ra = {1'b0, hw0[5:3]}; uop.sh_type = 2'b11; uop.sh_by_reg = 1'b1; end
                        4'h8: begin uop.alu_op = ALU_TST; uop.rd_write = 1'b0; uop.set_flags = 1'b1; end
                        4'h9: begin uop.alu_op = ALU_RSB; uop.rn = {1'b0, hw0[5:3]}; uop.use_imm = 1'b1; uop.imm32 = 32'd0; end
                        4'hA: begin uop.alu_op = ALU_CMP; uop.rd_write = 1'b0; uop.set_flags = 1'b1; end
                        4'hB: begin uop.alu_op = ALU_CMN; uop.rd_write = 1'b0; uop.set_flags = 1'b1; end
                        4'hC: uop.alu_op = ALU_ORR;
                        4'hD: uop.uclass = UOP_MUL;
                        4'hE: uop.alu_op = ALU_BIC;
                        4'hF: uop.alu_op = ALU_MVN;
                    endcase
                end

                // Special high-register ADD / CMP / MOV & BX / BLX: 010001 op[1:0] D Rm[3:0] Rdn[2:0]
                16'b010001_??_?_????_???: begin
                    case (hw0[9:8])
                        2'b00: begin
                            uop.uclass   = UOP_ALU;
                            uop.alu_op   = ALU_ADD;
                            uop.rd       = {hw0[7], hw0[2:0]};
                            uop.rn       = {hw0[7], hw0[2:0]};
                            uop.rm       = hw0[6:3];
                            uop.rd_write = 1'b1;
                        end
                        2'b01: begin
                            uop.uclass    = UOP_ALU;
                            uop.alu_op    = ALU_CMP;
                            uop.rn        = {hw0[7], hw0[2:0]};
                            uop.rm        = hw0[6:3];
                            uop.set_flags = 1'b1;
                        end
                        2'b10: begin
                            uop.uclass   = UOP_ALU;
                            uop.alu_op   = ALU_MOV;
                            uop.rd       = {hw0[7], hw0[2:0]};
                            uop.rm       = hw0[6:3];
                            uop.rd_write = 1'b1;
                        end
                        2'b11: begin
                            uop.uclass      = UOP_BX;
                            uop.branch_link = hw0[7];
                            uop.rm          = hw0[6:3];
                        end
                    endcase
                end

                // LDR Rt, [PC, #imm8*4]: 01001 Rt imm8
                16'b01001_???_????????: begin
                    uop.uclass   = UOP_LOAD;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.rn       = 4'd15;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                // LDR/STR register offset: 0101 op[2:0] Rm Rn Rt
                16'b0101_???_???_???_???: begin
                    uop.rn       = {1'b0, hw0[5:3]};
                    uop.rm       = {1'b0, hw0[8:6]};
                    uop.rd       = {1'b0, hw0[2:0]};
                    uop.ra       = {1'b0, hw0[2:0]};
                    case (hw0[11:9])
                        3'b000: begin uop.uclass = UOP_STORE; uop.mem_size = 2'b10; end
                        3'b001: begin uop.uclass = UOP_STORE; uop.mem_size = 2'b01; end
                        3'b010: begin uop.uclass = UOP_STORE; uop.mem_size = 2'b00; end
                        3'b011: begin uop.uclass = UOP_LOAD;  uop.mem_size = 2'b00; uop.mem_signed = 1'b1; uop.rd_write = 1'b1; end
                        3'b100: begin uop.uclass = UOP_LOAD;  uop.mem_size = 2'b10; uop.rd_write = 1'b1; end
                        3'b101: begin uop.uclass = UOP_LOAD;  uop.mem_size = 2'b01; uop.rd_write = 1'b1; end
                        3'b110: begin uop.uclass = UOP_LOAD;  uop.mem_size = 2'b00; uop.rd_write = 1'b1; end
                        3'b111: begin uop.uclass = UOP_LOAD;  uop.mem_size = 2'b01; uop.mem_signed = 1'b1; uop.rd_write = 1'b1; end
                    endcase
                end

                // LDR/STR imm5 word/byte: 011 B L imm5 Rn Rt
                16'b011_?_?_?????_???_???: begin
                    uop.uclass   = hw0[11] ? UOP_LOAD : UOP_STORE;
                    uop.rd_write = hw0[11];
                    uop.mem_size = hw0[12] ? 2'b00 : 2'b10;
                    uop.rn       = {1'b0, hw0[5:3]};
                    uop.rd       = {1'b0, hw0[2:0]};
                    uop.ra       = {1'b0, hw0[2:0]};
                    uop.use_imm  = 1'b1;
                    uop.imm32    = hw0[12] ? {27'd0, hw0[10:6]} : {25'd0, hw0[10:6], 2'b00};
                end

                // LDRH/STRH imm5: 1000 L imm5 Rn Rt
                16'b1000_?_?????_???_???: begin
                    uop.uclass   = hw0[11] ? UOP_LOAD : UOP_STORE;
                    uop.rd_write = hw0[11];
                    uop.mem_size = 2'b01;
                    uop.rn       = {1'b0, hw0[5:3]};
                    uop.rd       = {1'b0, hw0[2:0]};
                    uop.ra       = {1'b0, hw0[2:0]};
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {26'd0, hw0[10:6], 1'b0};
                end

                // LDR/STR [SP, #imm8*4]: 1001 L Rt imm8
                16'b1001_?_???_????????: begin
                    uop.uclass   = hw0[11] ? UOP_LOAD : UOP_STORE;
                    uop.rd_write = hw0[11];
                    uop.rn       = 4'd13;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.ra       = {1'b0, hw0[10:8]};
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                // ADD Rd, PC/SP, #imm8*4: 1010 SP Rd imm8
                16'b1010_?_???_????????: begin
                    uop.uclass   = UOP_ALU;
                    uop.alu_op   = ALU_ADD;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.rn       = hw0[11] ? 4'd13 : 4'd15;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                // ADD/SUB SP, #imm7*4: 1011 0000 S imm7
                16'b1011_0000_?_???????: begin
                    uop.uclass   = UOP_ALU;
                    uop.alu_op   = hw0[7] ? ALU_SUB : ALU_ADD;
                    uop.rd       = 4'd13;
                    uop.rn       = 4'd13;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {23'd0, hw0[6:0], 2'b00};
                end

                // CBZ / CBNZ: 1011 op 0 i 1 imm5 Rn
                16'b1011_?_0_?_1_?????_???: begin
                    uop.uclass    = UOP_BRANCH;
                    uop.cbz_check = 1'b1;
                    uop.cbz_nz    = hw0[11];
                    uop.rn        = {1'b0, hw0[2:0]};
                    uop.imm32     = {25'd0, hw0[9], hw0[7:3], 1'b0};
                end

                // PUSH {reglist, LR}: 1011 010 M reglist[7:0]
                16'b1011_010_?_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b1;
                    uop.mem_add = 1'b0;
                    uop.mem_wb  = 1'b1;
                    uop.sub_op  = 4'd0; // STMDB
                    uop.rn      = 4'd13;
                    uop.reglist = {1'b0, hw0[8], 6'd0, hw0[7:0]};
                end

                // POP {reglist, PC}: 1011 110 P reglist[7:0]
                16'b1011_110_?_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b0;
                    uop.mem_add = 1'b1;
                    uop.mem_wb  = 1'b1;
                    uop.sub_op  = 4'd1; // LDMIA
                    uop.rn      = 4'd13;
                    uop.reglist = {hw0[8], 7'd0, hw0[7:0]};
                end

                // CPSID / CPSIE: 1011 0110 011 im 0 A I F
                16'b1011_0110_011?_0???: begin
                    uop.uclass = UOP_SYS_PSR;
                    uop.sub_op = 4'd5; // T16 CPS
                    uop.imm32  = {27'd0, hw0[4], 1'b0, hw0[2:0]};
                end

                // SXTH / SXTB / UXTH / UXTB (T16): 1011 0010 op[1:0] Rm Rd
                16'b1011_0010_????????: begin
                    uop.uclass   = UOP_MISC;
                    uop.rd       = {1'b0, hw0[2:0]};
                    uop.rm       = {1'b0, hw0[5:3]};
                    uop.rd_write = 1'b1;
                    case (hw0[7:6])
                        2'b00: uop.sub_op = MISC_SXTH;
                        2'b01: uop.sub_op = MISC_SXTB;
                        2'b10: uop.sub_op = MISC_UXTH;
                        default: uop.sub_op = MISC_UXTB;
                    endcase
                end

                // REV / REV16 / REVSH (T16): 1011 1010 op[1:0] Rm Rd
                16'b1011_1010_????????: begin
                    uop.uclass   = UOP_MISC;
                    uop.rd       = {1'b0, hw0[2:0]};
                    uop.rm       = {1'b0, hw0[5:3]};
                    uop.rd_write = 1'b1;
                    case (hw0[7:6])
                        2'b00: uop.sub_op = MISC_REV;
                        2'b01: uop.sub_op = MISC_REV16;
                        2'b11: uop.sub_op = MISC_REVSH;
                        default: begin uop.illegal = 1'b1; uop.rd_write = 1'b0; end
                    endcase
                end

                // IT / Hints: 1011 1111 firstcond[3:0] mask[3:0]
                16'b1011_1111_????_????: begin
                    if (hw0[3:0] == 4'b0000) begin
                        uop.uclass = (hw0[7:4] == 4'h0) ? UOP_NOP : UOP_BARRIER;
                    end else begin
                        uop.uclass = UOP_IT;
                        uop.cond   = 4'hE; // IT itself executes unconditionally
                        uop.sysm   = hw0[7:0];
                    end
                end

                // STMIA / LDMIA: 1100 L Rn reglist[7:0]
                16'b1100_?_???_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b0;
                    uop.mem_add = 1'b1;
                    uop.mem_wb  = ~(hw0[11] & hw0[hw0[10:8]]);
                    uop.sub_op  = {3'd0, hw0[11]};
                    uop.rn      = {1'b0, hw0[10:8]};
                    uop.reglist = {8'd0, hw0[7:0]};
                end

                // SVC #imm8: 1101 1111 imm8
                16'b1101_1111_????????: begin
                    uop.uclass = UOP_SVC_SMC;
                    uop.sub_op = 4'd0;
                    uop.imm32  = {24'd0, hw0[7:0]};
                end

                // Conditional Branch B<cond>: 1101 cond[3:0] imm8 (cond != 1110/1111)
                16'b1101_????_????????: begin
                    uop.uclass = UOP_BRANCH;
                    uop.cond   = hw0[11:8];
                    uop.imm32  = {{23{hw0[7]}}, hw0[7:0], 1'b0};
                end

                // Unconditional Branch B: 11100 imm11
                16'b11100_???????????: begin
                    uop.uclass = UOP_BRANCH;
                    uop.imm32  = {{20{hw0[10]}}, hw0[10:0], 1'b0};
                end

                default: begin
                    uop.illegal = 1'b1;
                end
            endcase
        end else begin
            // =================================================================
            // 32-BIT T32 INSTRUCTIONS ({hw0, hw1})
            // =================================================================
            // 1. Branches & Miscellaneous Control (hw0[15:11] == 11110 & hw1[15] == 1)
            if (hw0[15:11] == 5'b11110 && hw1[15] == 1'b1) begin
                if (hw1[14] == 1'b1 && hw1[12] == 1'b1) begin
                    // BL (T1)
                    logic S, I1, I2;
                    S  = hw0[10];
                    I1 = ~(hw1[13] ^ S);
                    I2 = ~(hw1[11] ^ S);
                    uop.uclass      = UOP_BRANCH;
                    uop.branch_link = 1'b1;
                    uop.imm32       = {{7{S}}, S, I1, I2, hw0[9:0], hw1[10:0], 1'b0};
                end else if (hw1[14] == 1'b0 && hw1[12] == 1'b1) begin
                    // B.W unconditional (T4)
                    logic S, I1, I2;
                    S  = hw0[10];
                    I1 = ~(hw1[13] ^ S);
                    I2 = ~(hw1[11] ^ S);
                    uop.uclass = UOP_BRANCH;
                    uop.imm32  = {{8{S}}, S, I1, I2, hw0[9:0], hw1[10:0], 1'b0};
                end else if (hw1[14] == 1'b0 && hw1[12] == 1'b0) begin
                    if (hw0[9:7] == 3'b111) begin
                        // System instructions: MSR / MRS / DSB / DMB / ISB / HVC
                        if (hw0[6:4] == 3'b000) begin
                            // MSR SYSm, Rn
                            uop.uclass = UOP_SYS_PSR;
                            uop.sub_op = 4'd1; // MSR
                            uop.rn     = hw0[3:0];
                            uop.sysm   = hw1[7:0];
                        end else if (hw0[6:4] == 3'b110) begin
                            // MRS Rd, SYSm
                            uop.uclass   = UOP_SYS_PSR;
                            uop.sub_op   = 4'd0; // MRS
                            uop.rd       = hw1[11:8];
                            uop.rd_write = 1'b1;
                            uop.sysm     = hw1[7:0];
                        end else if (hw0[6:4] == 3'b011) begin
                            // CLREX / DSB / DMB / ISB
                            uop.uclass = UOP_BARRIER;
                            uop.sub_op = hw1[7:4];
                        end else if (hw0[6:4] == 3'b111 && PATENT_EPOCH < 2032) begin
                            // HVC in T32 quarantined until 2032
                            uop.quarantined = 1'b1;
                            uop.illegal     = 1'b1;
                        end
                    end else begin
                        // B<cond>.W (T3)
                        logic S;
                        S = hw0[10];
                        uop.uclass = UOP_BRANCH;
                        uop.cond   = hw0[9:6];
                        uop.imm32  = {{11{S}}, S, hw1[11], hw1[13], hw0[5:0], hw1[10:0], 1'b0};
                    end
                end
            end
            // 2. Modified Immediate / Plain Binary Immediate / Bitfield (hw0[15:11] == 11110 & hw1[15] == 0)
            else if (hw0[15:11] == 5'b11110 && hw1[15] == 1'b0) begin
                if (hw0[9] == 1'b0) begin
                    // T32 Data Processing (modified immediate)
                    uop.uclass      = UOP_ALU;
                    uop.set_flags   = hw0[4];
                    uop.rn          = hw0[3:0];
                    uop.rd          = hw1[11:8];
                    uop.rd_write    = (hw1[11:8] != 4'hF) || !hw0[4];
                    uop.use_imm     = 1'b1;
                    uop.imm32       = mod_imm[31:0];
                    // Unrotated logical immediates preserve the execution-time C flag.
                    uop.imm_c_valid = {hw0[10],hw1[14]} != 2'd0;
                    uop.imm_c       = mod_imm[32];
                    case (hw0[8:5])
                        4'h0: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_TST : ALU_AND;
                        4'h1: uop.alu_op = ALU_BIC;
                        4'h2: uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MOV : ALU_ORR;
                        4'h3: begin uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MVN : ALU_ORR; uop.sub_op = (hw0[3:0] == 4'hF) ? 4'd0 : 4'd8; end // ORN
                        4'h4: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_TEQ : ALU_EOR;
                        4'h8: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_CMN : ALU_ADD;
                        4'hA: uop.alu_op = ALU_ADC;
                        4'hB: uop.alu_op = ALU_SBC;
                        4'hD: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_CMP : ALU_SUB;
                        4'hE: uop.alu_op = ALU_RSB;
                        default: uop.illegal = 1'b1;
                    endcase
                    if (uop.alu_op inside {ALU_TST, ALU_TEQ, ALU_CMP, ALU_CMN})
                        uop.rd_write = 1'b0;
                end else begin
                    // MOVW / MOVT / Bitfields (hw0[9] == 1)
                    if (hw0[8:4] == 5'b00000 || hw0[8:4] == 5'b01010) begin
                        // ADDW / SUBW (12-bit plain binary immediate, incl. ADR.W when Rn==15)
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = hw0[7] ? ALU_SUB : ALU_ADD;
                        uop.rn       = hw0[3:0];
                        uop.rd       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {20'd0, hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:4] == 5'b00100) begin
                        // MOVW
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = ALU_MOV;
                        uop.rd       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, hw0[3:0], hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:4] == 5'b01100) begin
                        // MOVT
                        uop.uclass   = UOP_MOVT;
                        uop.rd       = hw1[11:8];
                        uop.rn       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, hw0[3:0], hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:5] == 4'b1011) begin
                        // BFI / BFC
                        logic [4:0] lsb_t;
                        lsb_t        = {hw1[14:12], hw1[7:6]};
                        uop.uclass   = UOP_BITFIELD;
                        uop.sub_op   = (hw0[3:0] == 4'hF) ? BF_BFC : BF_BFI;
                        uop.rd       = hw1[11:8];
                        uop.ra       = hw1[11:8];
                        uop.rn       = hw0[3:0];
                        uop.rd_write = 1'b1;
                        uop.imm32    = {19'd0, (hw1[4:0] - lsb_t), 3'd0, lsb_t};
                    end else if (hw0[8:5] == 4'b1110 || hw0[8:5] == 4'b1010) begin
                        // UBFX (1110) / SBFX (1010)
                        logic [4:0] lsb_t;
                        lsb_t        = {hw1[14:12], hw1[7:6]};
                        uop.uclass   = UOP_BITFIELD;
                        uop.sub_op   = hw0[7] ? BF_UBFX : BF_SBFX;
                        uop.rd       = hw1[11:8];
                        uop.rn       = hw0[3:0];
                        uop.rd_write = 1'b1;
                        uop.imm32    = {19'd0, hw1[4:0], 3'd0, lsb_t};
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end
            end
            // 3. hw0[15:11] == 11101: LDM/STM.W, LDREX/STREX, TBB/TBH, Shifted-Reg DP, Coproc/VFP
            else if (hw0[15:11] == 5'b11101) begin
                if (hw0[10:9] == 2'b00 && hw0[6] == 1'b1) begin
                    if (hw0[8:7] == 2'b00 && hw0[5] == 1'b0) begin
                        // LDREX (0xE85n) / STREX (0xE84n)
                        uop.uclass   = hw0[4] ? UOP_LOAD : UOP_STORE;
                        uop.mem_excl = 1'b1;
                        uop.mem_size = 2'b10;
                        uop.rn       = hw0[3:0];
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {22'd0, hw1[7:0], 2'b00};
                        uop.rd       = hw0[4] ? hw1[15:12] : hw1[11:8];
                        uop.ra       = hw1[15:12];
                        uop.rd_write = 1'b1;
                    end else if (hw0[8:4] == 5'b01101 && hw1[15:5] == 11'b1111_0000_000) begin
                        // TBB / TBH [Rn, Rm]
                        uop.uclass = UOP_TBB;
                        uop.rn     = hw0[3:0];
                        uop.rm     = hw1[3:0];
                        uop.sub_op = {3'd0, hw1[4]}; // 1 = TBH, 0 = TBB
                    end else if (hw0[8] || hw0[5]) begin
                        // LDRD / STRD (immediate & literal): 1110 100P U1WL Rn | Rt Rt2 imm8
                        uop.uclass  = UOP_DUAL_MEM;
                        uop.sub_op  = {3'd0, hw0[4]}; // 1 = LDRD, 0 = STRD
                        uop.mem_pre = hw0[8];
                        uop.mem_add = hw0[7];
                        uop.mem_wb  = hw0[5];
                        uop.mem_size= 2'b10;
                        uop.rn      = hw0[3:0];
                        uop.rd      = hw1[15:12]; // Rt
                        uop.ra      = hw1[11:8];  // Rt2
                        uop.use_imm = 1'b1;
                        uop.imm32   = {22'd0, hw1[7:0], 2'b00};
                        uop.rd_write= hw0[4];
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end else if (hw0[10:9] == 2'b00 && hw0[6] == 1'b0) begin
                    // LDMIA.W / STMIA.W / STMDB.W (PUSH.W / POP.W)
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = hw0[8];
                    uop.mem_add = hw0[7];
                    uop.mem_wb  = hw0[5];
                    uop.sub_op  = {3'd0, hw0[4]};
                    uop.rn      = hw0[3:0];
                    uop.reglist = hw1;
                end else if (hw0[10:9] == 2'b01) begin
                    // Shifted-Register Data Processing
                    uop.uclass    = UOP_ALU;
                    uop.set_flags = hw0[4];
                    uop.rn        = hw0[3:0];
                    uop.rd        = hw1[11:8];
                    uop.rm        = hw1[3:0];
                    uop.sh_type   = hw1[5:4];
                    uop.sh_amt    = {hw1[14:12], hw1[7:6]};
                    uop.rd_write  = 1'b1;
                    case (hw0[8:5])
                        4'h0: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_TST : ALU_AND;
                        4'h1: uop.alu_op = ALU_BIC;
                        4'h2: uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MOV : ALU_ORR;
                        4'h3: begin uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MVN : ALU_ORR; uop.sub_op = (hw0[3:0] == 4'hF) ? 4'd0 : 4'd8; end // ORN
                        4'h4: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_TEQ : ALU_EOR;
                        4'h8: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_CMN : ALU_ADD;
                        4'hA: uop.alu_op = ALU_ADC;
                        4'hB: uop.alu_op = ALU_SBC;
                        4'hD: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_CMP : ALU_SUB;
                        4'hE: uop.alu_op = ALU_RSB;
                        default: uop.illegal = 1'b1;
                    endcase
                    if (uop.alu_op inside {ALU_TST, ALU_TEQ, ALU_CMP, ALU_CMN})
                        uop.rd_write = 1'b0;
                end else if (hw0[10] == 1'b1) begin
                    // Coprocessor / VFP in T32
                    uop          = cp_uop;
                    uop.cond     = it_cond;
                    uop.is_32bit = 1'b1;
                end
            end
            // 4. hw0[15:11] == 11111: Single Data Transfer.W, Reg-Shifted, Misc, Mul, Div, Coproc
            else if (hw0[15:11] == 5'b11111) begin
                if (hw0[10:9] == 2'b00) begin
                    // LDR.W / STR.W / LDRB.W / LDRH.W / LDRSB.W / LDRSH.W
                    uop.uclass     = hw0[4] ? UOP_LOAD : UOP_STORE;
                    uop.rd_write   = hw0[4];
                    uop.mem_signed = hw0[8];
                    uop.mem_size   = hw0[6:5];
                    uop.rn         = hw0[3:0];
                    uop.rd         = hw1[15:12];
                    uop.ra         = hw1[15:12];
                    if (hw0[3:0] == 4'hF) begin
                        uop.use_imm = 1'b1;
                        uop.mem_add = hw0[7];
                        uop.imm32   = {20'd0, hw1[11:0]};
                    end else if (hw0[7]) begin
                        uop.use_imm = 1'b1;
                        uop.imm32   = {20'd0, hw1[11:0]};
                    end else if (hw1[11]) begin
                        uop.use_imm = 1'b1;
                        uop.mem_pre = hw1[10];
                        uop.mem_add = hw1[9];
                        uop.mem_wb  = hw1[8];
                        uop.imm32   = {24'd0, hw1[7:0]};
                    end else begin
                        uop.use_imm = 1'b0;
                        uop.rm      = hw1[3:0];
                        uop.sh_type = 2'b00;
                        uop.sh_amt  = {3'd0, hw1[5:4]};
                    end
                end else if (hw0[10:7] == 4'b0100 && hw1[15:12] == 4'hF && hw1[7:4] == 4'h0) begin
                    // LSL / LSR / ASR / ROR by register
                    uop.uclass    = UOP_ALU;
                    uop.alu_op    = ALU_MOV;
                    uop.set_flags = hw0[4];
                    uop.rd        = hw1[11:8];
                    uop.rm        = hw0[3:0];
                    uop.ra        = hw1[3:0];
                    uop.sh_type   = hw0[6:5];
                    uop.sh_by_reg = 1'b1;
                    uop.rd_write  = 1'b1;
                end else if (hw0[10:4] == 7'b0101011 && hw1[15:12] == 4'hF && hw1[7:4] == 4'h8) begin
                    // CLZ
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_CLZ;
                    uop.rd       = hw1[11:8];
                    uop.rm       = hw1[3:0];
                    uop.rd_write = 1'b1;
                end else if (hw0[10:4] == 7'b0101001 && hw1[15:12] == 4'hF && hw1[7:6] == 2'b10) begin
                    // REV / REV16 / RBIT / REVSH
                    uop.uclass   = UOP_MISC;
                    case (hw1[5:4])
                        2'b00: uop.sub_op = MISC_REV;
                        2'b01: uop.sub_op = MISC_REV16;
                        2'b10: uop.sub_op = MISC_RBIT;
                        default: uop.sub_op = MISC_REVSH;
                    endcase
                    uop.rd       = hw1[11:8];
                    uop.rm       = hw1[3:0];
                    uop.rd_write = 1'b1;
                end else if ((hw0[10:4] == 7'b0100101 || hw0[10:4] == 7'b0100100 ||
                              hw0[10:4] == 7'b0100001 || hw0[10:4] == 7'b0100000) && hw0[3:0] == 4'hF) begin
                    // UXTB / SXTB / UXTH / SXTH (with ROR #0/8/16/24)
                    uop.uclass   = UOP_MISC;
                    case ({hw0[6], hw0[4]})
                        2'b11: uop.sub_op = MISC_UXTB;
                        2'b10: uop.sub_op = MISC_SXTB;
                        2'b01: uop.sub_op = MISC_UXTH;
                        default: uop.sub_op = MISC_SXTH;
                    endcase
                    uop.sh_amt   = {hw1[5:4], 3'b000};
                    uop.rd       = hw1[11:8];
                    uop.rm       = hw1[3:0];
                    uop.rd_write = 1'b1;
                end else if (hw0[10:4] == 7'b0110000) begin
                    // MUL / MLA / MLS (check SMLAD/SMUAD quarantine)
                    uop.uclass   = UOP_MUL;
                    uop.rn       = hw0[3:0];
                    uop.rm       = hw1[3:0];
                    uop.rd       = hw1[11:8];
                    uop.ra       = hw1[15:12];
                    uop.rd_write = 1'b1;
                    if (hw1[15:12] == 4'hF)
                        uop.sub_op = 4'd0; // MUL
                    else if (hw1[4])
                        uop.sub_op = 4'd2; // MLS
                    else
                        uop.sub_op = 4'd1; // MLA
                end else if (hw0[10:6] == 5'b01100 && hw0[5:4] != 2'b00 && PATENT_EPOCH < 2030) begin
                    // SMLAD / SMUAD (v7E-M packed DSP extension - quarantined until 2030!)
                    uop.quarantined = 1'b1;
                    uop.illegal     = 1'b1;
                end else if (hw0[10:7] == 4'b0111 && hw0[4] == 1'b0 && hw1[7:4] == 4'h0) begin
                    // SMULL / UMULL / SMLAL / UMLAL: 1111 1011 1 op[2:0] Rn | RdLo RdHi 0000 Rm
                    uop.uclass    = UOP_MULL;
                    uop.is_signed = ~hw0[5];
                    uop.sub_op    = {3'd0, hw0[6]}; // 1 = SMLAL/UMLAL accumulate
                    uop.rn        = hw0[3:0];
                    uop.rm        = hw1[3:0];
                    uop.rd        = hw1[15:12]; // RdLo
                    uop.ra        = hw1[11:8];  // RdHi
                    uop.rd_write  = 1'b1;
                end else if (hw0[10:6] == 5'b01110 && hw0[4] == 1'b1 && hw1[7:4] == 4'hF) begin
                    // SDIV / UDIV
                    if (!ALLOW_HW_DIV && PATENT_EPOCH < 2032) begin
                        uop.quarantined = 1'b1;
                        uop.illegal     = 1'b1;
                    end else begin
                        uop.uclass    = UOP_DIV;
                        uop.is_signed = ~hw0[5];
                        uop.rn        = hw0[3:0];
                        uop.rm        = hw1[3:0];
                        uop.rd        = hw1[11:8];
                        uop.rd_write  = 1'b1;
                    end
                end else if (hw0[10:9] == 2'b11) begin
                    // Coprocessor / VFP
                    uop          = cp_uop;
                    uop.cond     = it_cond;
                    uop.is_32bit = 1'b1;
                end else begin
                    uop.illegal = 1'b1;
                end
            end
        end
    end

endmodule
