`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_t32_decoder.sv (Linux-Ready ARMv7-A Edition)
// Clean-Room Legv7 Mixed 16-bit (T16) & 32-bit (T32) Variable-Length Decoder
////////////////////////////////////////////////////////////////////////////////

module legv7_t32_decoder
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter bit ALLOW_HW_DIV = 1'b1,
    parameter bit ALLOW_VFP    = 1'b0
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
            casez (hw0)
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

                16'b01001_???_????????: begin
                    uop.uclass   = UOP_LOAD;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.rn       = 4'd15;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                16'b0101_???_???_???_???: begin
                    uop.rn = {1'b0, hw0[5:3]};
                    uop.rm = {1'b0, hw0[8:6]};
                    uop.rd = {1'b0, hw0[2:0]};
                    uop.ra = {1'b0, hw0[2:0]};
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

                16'b1001_?_???_????????: begin
                    uop.uclass   = hw0[11] ? UOP_LOAD : UOP_STORE;
                    uop.rd_write = hw0[11];
                    uop.rn       = 4'd13;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.ra       = {1'b0, hw0[10:8]};
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                16'b1010_?_???_????????: begin
                    uop.uclass   = UOP_ALU;
                    uop.alu_op   = ALU_ADD;
                    uop.rd       = {1'b0, hw0[10:8]};
                    uop.rn       = hw0[11] ? 4'd13 : 4'd15;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {22'd0, hw0[7:0], 2'b00};
                end

                16'b1011_0000_?_???????: begin
                    uop.uclass   = UOP_ALU;
                    uop.alu_op   = hw0[7] ? ALU_SUB : ALU_ADD;
                    uop.rd       = 4'd13;
                    uop.rn       = 4'd13;
                    uop.rd_write = 1'b1;
                    uop.use_imm  = 1'b1;
                    uop.imm32    = {23'd0, hw0[6:0], 2'b00};
                end

                16'b1011_?_0_?_1_?????_???: begin
                    uop.uclass    = UOP_BRANCH;
                    uop.cbz_check = 1'b1;
                    uop.cbz_nz    = hw0[11];
                    uop.rn        = {1'b0, hw0[2:0]};
                    uop.imm32     = {25'd0, hw0[9], hw0[7:3], 1'b0};
                end

                16'b1011_010_?_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b1;
                    uop.mem_add = 1'b0;
                    uop.mem_wb  = 1'b1;
                    uop.sub_op  = 4'd0;
                    uop.rn      = 4'd13;
                    uop.reglist = {1'b0, hw0[8], 6'd0, hw0[7:0]};
                end

                16'b1011_110_?_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b0;
                    uop.mem_add = 1'b1;
                    uop.mem_wb  = 1'b1;
                    uop.sub_op  = 4'd1;
                    uop.rn      = 4'd13;
                    uop.reglist = {hw0[8], 7'd0, hw0[7:0]};
                end

                16'b1011_0110_011?_0???: begin
                    uop.uclass = UOP_SYS_PSR;
                    uop.sub_op = 4'd5;
                    uop.imm32  = {27'd0, hw0[4], 1'b0, hw0[2:0]};
                end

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

                16'b1011_1111_????_????: begin
                    if (hw0[3:0] == 4'b0000) begin
                        uop.uclass = (hw0[7:4] == 4'h0) ? UOP_NOP : UOP_BARRIER;
                    end else begin
                        uop.uclass = UOP_IT;
                        uop.cond   = 4'hE;
                        uop.sysm   = hw0[7:0];
                    end
                end

                16'b1100_?_???_????????: begin
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.mem_pre = 1'b0;
                    uop.mem_add = 1'b1;
                    uop.mem_wb  = ~(hw0[11] & hw0[hw0[10:8]]);
                    uop.sub_op  = {3'd0, hw0[11]};
                    uop.rn      = {1'b0, hw0[10:8]};
                    uop.reglist = {8'd0, hw0[7:0]};
                end

                16'b1101_1111_????????: begin
                    uop.uclass = UOP_SVC_SMC;
                    uop.sub_op = 4'd0;
                    uop.imm32  = {24'd0, hw0[7:0]};
                end

                16'b1101_????_????????: begin
                    uop.uclass = UOP_BRANCH;
                    uop.cond   = hw0[11:8];
                    uop.imm32  = {{23{hw0[7]}}, hw0[7:0], 1'b0};
                end

                16'b11100_???????????: begin
                    uop.uclass = UOP_BRANCH;
                    uop.imm32  = {{20{hw0[10]}}, hw0[10:0], 1'b0};
                end

                default: uop.illegal = 1'b1;
            endcase
        end else begin
            if (hw0[15:11] == 5'b11110 && hw1[15] == 1'b1) begin
                if (hw1[14] == 1'b1 && hw1[12] == 1'b1) begin
                    logic S, I1, I2;
                    S  = hw0[10];
                    I1 = ~(hw1[13] ^ S);
                    I2 = ~(hw1[11] ^ S);
                    uop.uclass      = UOP_BRANCH;
                    uop.branch_link = 1'b1;
                    uop.imm32       = {{7{S}}, S, I1, I2, hw0[9:0], hw1[10:0], 1'b0};
                end else if (hw1[14] == 1'b0 && hw1[12] == 1'b1) begin
                    logic S, I1, I2;
                    S  = hw0[10];
                    I1 = ~(hw1[13] ^ S);
                    I2 = ~(hw1[11] ^ S);
                    uop.uclass = UOP_BRANCH;
                    uop.imm32  = {{8{S}}, S, I1, I2, hw0[9:0], hw1[10:0], 1'b0};
                end else if (hw1[14] == 1'b0 && hw1[12] == 1'b0) begin
                    if (hw0[9:7] == 3'b111) begin
                        if (hw0[6:4] == 3'b000) begin
                            uop.uclass = UOP_SYS_PSR;
                            uop.sub_op = 4'd1;
                            uop.rn     = hw0[3:0];
                            uop.sysm   = hw1[7:0];
                        end else if (hw0[6:4] == 3'b110) begin
                            uop.uclass   = UOP_SYS_PSR;
                            uop.sub_op   = 4'd0;
                            uop.rd       = hw1[11:8];
                            uop.rd_write = 1'b1;
                            uop.sysm     = hw1[7:0];
                        end else if (hw0[6:4] == 3'b011) begin
                            uop.uclass = UOP_BARRIER;
                            uop.sub_op = hw1[7:4];
                        end else if (hw0[6:4] == 3'b111 && PATENT_EPOCH < 2032) begin
                            uop.quarantined = 1'b1;
                            uop.illegal     = 1'b1;
                        end
                    end else begin
                        logic S;
                        S = hw0[10];
                        uop.uclass = UOP_BRANCH;
                        uop.cond   = hw0[9:6];
                        uop.imm32  = {{11{S}}, S, hw1[11], hw1[13], hw0[5:0], hw1[10:0], 1'b0};
                    end
                end
            end
            else if (hw0[15:11] == 5'b11110 && hw1[15] == 1'b0) begin
                if (hw0[9] == 1'b0) begin
                    uop.uclass      = UOP_ALU;
                    uop.set_flags   = hw0[4];
                    uop.rn          = hw0[3:0];
                    uop.rd          = hw1[11:8];
                    uop.rd_write    = (hw1[11:8] != 4'hF) || !hw0[4];
                    uop.use_imm     = 1'b1;
                    uop.imm32       = mod_imm[31:0];
                    uop.imm_c_valid = 1'b1;
                    uop.imm_c       = mod_imm[32];
                    case (hw0[8:5])
                        4'h0: uop.alu_op = (hw1[11:8] == 4'hF && hw0[4]) ? ALU_TST : ALU_AND;
                        4'h1: uop.alu_op = ALU_BIC;
                        4'h2: uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MOV : ALU_ORR;
                        4'h3: begin uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MVN : ALU_ORR; uop.sub_op = (hw0[3:0] == 4'hF) ? 4'd0 : 4'd8; end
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
                    if (hw0[8:4] == 5'b00000 || hw0[8:4] == 5'b01010) begin
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = hw0[7] ? ALU_SUB : ALU_ADD;
                        uop.rn       = hw0[3:0];
                        uop.rd       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {20'd0, hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:4] == 5'b00100) begin
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = ALU_MOV;
                        uop.rd       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, hw0[3:0], hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:4] == 5'b01100) begin
                        uop.uclass   = UOP_MOVT;
                        uop.rd       = hw1[11:8];
                        uop.rn       = hw1[11:8];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, hw0[3:0], hw0[10], hw1[14:12], hw1[7:0]};
                    end else if (hw0[8:5] == 4'b1011) begin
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
            else if (hw0[15:11] == 5'b11101) begin
                if (hw0[10:9] == 2'b00 && hw0[6] == 1'b1) begin
                    if (hw0[8:7] == 2'b00 && hw0[5] == 1'b0) begin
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
                        uop.uclass = UOP_TBB;
                        uop.rn     = hw0[3:0];
                        uop.rm     = hw1[3:0];
                        uop.sub_op = {3'd0, hw1[4]};
                    end else if (hw0[8] || hw0[5]) begin
                        uop.uclass  = UOP_DUAL_MEM;
                        uop.sub_op  = {3'd0, hw0[4]};
                        uop.mem_pre = hw0[8];
                        uop.mem_add = hw0[7];
                        uop.mem_wb  = hw0[5];
                        uop.mem_size= 2'b10;
                        uop.rn      = hw0[3:0];
                        uop.rd      = hw1[15:12];
                        uop.ra      = hw1[11:8];
                        uop.use_imm = 1'b1;
                        uop.imm32   = {22'd0, hw1[7:0], 2'b00};
                        uop.rd_write= hw0[4];
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end else if (hw0[10:9] == 2'b00 && hw0[6] == 1'b0) begin
                    if (hw0[7:5] == 3'b001 || hw0[7:5] == 3'b110 || hw0[7:5] == 3'b000 || hw0[7:5] == 3'b111) begin
                        // Check T32 SRS / RFE: 1110 100 P U 0 W L Rn | 1100 0000 000 mode (SRS/RFE in T32)
                        if (hw0[8:7] != 2'b01 && hw0[8:7] != 2'b10 && hw1[15:14] == 2'b11) begin
                            uop.uclass  = UOP_SRS_RFE;
                            uop.sub_op  = {3'd0, hw0[4]}; // 1=RFE, 0=SRS
                            uop.mem_pre = hw0[8];
                            uop.mem_add = hw0[7];
                            uop.mem_wb  = hw0[5];
                            uop.rn      = hw0[3:0];
                            uop.sysm    = {3'd0, hw1[4:0]};
                        end else begin
                            uop.uclass  = UOP_MULTI_MEM;
                            uop.mem_pre = hw0[8];
                            uop.mem_add = hw0[7];
                            uop.mem_wb  = hw0[5];
                            uop.sub_op  = {3'd0, hw0[4]};
                            uop.rn      = hw0[3:0];
                            uop.reglist = hw1;
                        end
                    end else begin
                        uop.uclass  = UOP_MULTI_MEM;
                        uop.mem_pre = hw0[8];
                        uop.mem_add = hw0[7];
                        uop.mem_wb  = hw0[5];
                        uop.sub_op  = {3'd0, hw0[4]};
                        uop.rn      = hw0[3:0];
                        uop.reglist = hw1;
                    end
                end else if (hw0[10:9] == 2'b01) begin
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
                        4'h3: begin uop.alu_op = (hw0[3:0] == 4'hF) ? ALU_MVN : ALU_ORR; uop.sub_op = (hw0[3:0] == 4'hF) ? 4'd0 : 4'd8; end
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
                    uop          = cp_uop;
                    uop.cond     = it_cond;
                    uop.is_32bit = 1'b1;
                end
            end
            else if (hw0[15:11] == 5'b11111) begin
                if (hw0[10:9] == 2'b00) begin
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
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_CLZ;
                    uop.rd       = hw1[11:8];
                    uop.rm       = hw1[3:0];
                    uop.rd_write = 1'b1;
                end else if (hw0[10:4] == 7'b0101001 && hw1[15:12] == 4'hF && hw1[7:6] == 2'b10) begin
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
                    uop.uclass   = UOP_MUL;
                    uop.rn       = hw0[3:0];
                    uop.rm       = hw1[3:0];
                    uop.rd       = hw1[11:8];
                    uop.ra       = hw1[15:12];
                    uop.rd_write = 1'b1;
                    if (hw1[15:12] == 4'hF)
                        uop.sub_op = 4'd0;
                    else if (hw1[4])
                        uop.sub_op = 4'd2;
                    else
                        uop.sub_op = 4'd1;
                end else if (hw0[10:6] == 5'b01100 && hw0[5:4] != 2'b00 && PATENT_EPOCH < 2030) begin
                    uop.quarantined = 1'b1;
                    uop.illegal     = 1'b1;
                end else if (hw0[10:7] == 4'b0111 && hw0[4] == 1'b0 && hw1[7:4] == 4'h0) begin
                    uop.uclass    = UOP_MULL;
                    uop.is_signed = ~hw0[5];
                    uop.sub_op    = {3'd0, hw0[6]};
                    uop.rn        = hw0[3:0];
                    uop.rm        = hw1[3:0];
                    uop.rd        = hw1[15:12];
                    uop.ra        = hw1[11:8];
                    uop.rd_write  = 1'b1;
                end else if (hw0[10:6] == 5'b01110 && hw0[4] == 1'b1 && hw1[7:4] == 4'hF) begin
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
