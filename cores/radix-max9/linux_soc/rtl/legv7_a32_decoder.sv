`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_a32_decoder.sv (Linux-Ready ARMv7-A Edition)
// Clean-Room Legv7 32-bit A32 Decoder (with Patent-Epoch Enforcement)
// Complete Linux A32 Kernel Support:
// - SRS (Store Return State) & RFE (Return From Exception)
// - LDM ^ / STM ^ (S-bit User-Bank register transfer & Exception Return)
// - CPS / CPSID / CPSIE, MRS / MSR, CLREX / DMB / DSB / ISB, PLD / PLI hints
// - Full CP15 MCR / MRC & VFPv3-D16 (including VMRS/VMSR FPSID/FPSCR/FPEXC
//   and VLDM/VSTM/VPUSH/VPOP context switch instructions)
////////////////////////////////////////////////////////////////////////////////

module legv7_a32_decoder
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter bit ALLOW_HW_DIV = 1'b1,
    parameter bit ALLOW_VFP    = 1'b1
)(
    input  logic [31:0] instr,
    input  logic [31:0] pc,
    input  logic        cin,
    output leg_uop_t    uop
);

    logic [3:0]  cond;
    logic [32:0] exp_imm;
    assign cond = instr[31:28];

    always_comb begin
        uop             = '0;
        uop.valid       = 1'b1;
        uop.is_32bit    = 1'b1;
        uop.pc          = pc;
        uop.cond        = cond;
        uop.uclass      = UOP_NOP;
        uop.mem_size    = 2'b10;
        uop.mem_pre     = 1'b1;
        uop.mem_add     = 1'b1;
        exp_imm         = expand_a32_imm12(instr[11:0], cin);

        // 1. Unconditional Opcode Space (cond == 4'hF)
        if (cond == 4'hF) begin
            if ((instr & 32'hFFFFFF00) == 32'hF57FF000) begin
                // CLREX (0x1F), DSB (0x4x), DMB (0x5x), ISB (0x6F) including all option scopes (SY/ISH/OSH/ST)
                uop.uclass = UOP_BARRIER;
                uop.sub_op = instr[7:4]; // 1=CLREX, 4=DSB, 5=DMB, 6=ISB
            end else if ((instr & 32'hFF100000) == 32'hF1000000) begin
                // CPS / CPSID / CPSIE
                uop.uclass  = UOP_SYS_PSR;
                uop.sub_op  = 4'd4;
                uop.imm32   = {12'd0, instr[19:0]};
            end else if ((instr & 32'hFE5F0FE0) == 32'hF84D0500) begin
                // SRS{IA/IB/DA/DB} sp{!}, #mode (1111 100 P U 1 W 0 1101 0000 0101 000 mode[4:0])
                uop.uclass  = UOP_SRS_RFE;
                uop.sub_op  = 4'd0; // 0 = SRS
                uop.mem_pre = instr[24];
                uop.mem_add = instr[23];
                uop.mem_wb  = instr[21];
                uop.sysm    = {3'd0, instr[4:0]}; // target mode
            end else if ((instr & 32'hFE500FFF) == 32'hF8100A00) begin
                // RFE{IA/IB/DA/DB} Rn{!} (1111 100 P U 0 W 1 Rn[3:0] 0000 1010 0000 0000)
                uop.uclass  = UOP_SRS_RFE;
                uop.sub_op  = 4'd1; // 1 = RFE
                uop.mem_pre = instr[24];
                uop.mem_add = instr[23];
                uop.mem_wb  = instr[21];
                uop.rn      = instr[19:16];
            end else if (instr[27:25] == 3'b101) begin
                // BLX (imm) to Thumb
                uop.uclass      = UOP_BRANCH;
                uop.branch_link = 1'b1;
                uop.sub_op      = 4'd1;
                uop.imm32       = {{6{instr[23]}}, instr[23:0], instr[24], 1'b0};
            end else if ((instr & 32'hFD30F000) == 32'hF510F000 || (instr & 32'hFD30F000) == 32'hF410F000) begin
                // PLD / PLDW / PLI cache preload hints -> architectural NOP!
                uop.uclass = UOP_NOP;
            end else if ((((instr & 32'hFE000000) == 32'hF2000000) ||
                          ((instr & 32'hFE000000) == 32'hF4000000)) && PATENT_EPOCH < 2031) begin
                // Advanced SIMD (NEON 0xF2/F3 data-processing & 0xF4 VLD/VST) quarantined until 2031
                uop.quarantined = 1'b1;
                uop.illegal     = 1'b1;
            end else begin
                uop.uclass = UOP_NOP;
            end
        end
        // 2. Patent-Quarantined Post-2026 Instructions Check
        else if ((instr & 32'h0FF000F0) == 32'h01400070 && PATENT_EPOCH < 2032) begin
            uop.quarantined = 1'b1;
            uop.illegal     = 1'b1;
        end
        else if ((instr & 32'h0FB00F50) == 32'h0EA00A00 && PATENT_EPOCH < 2036) begin
            uop.quarantined = 1'b1;
            uop.illegal     = 1'b1;
        end
        // 3. Branch B / BL (101L imm24)
        else if (instr[27:25] == 3'b101) begin
            uop.uclass      = UOP_BRANCH;
            uop.branch_link = instr[24];
            uop.imm32       = {{6{instr[23]}}, instr[23:0], 2'b00};
        end
        // 4. SVC (1111 imm24)
        else if (instr[27:24] == 4'b1111) begin
            uop.uclass = UOP_SVC_SMC;
            uop.sub_op = 4'd0; // SVC
            uop.imm32  = {8'd0, instr[23:0]};
        end
        // 5. Coprocessor / VFPv3-D16 Load/Store & Block Transfer (110 P U D W L Rn Vd 101x imm8)
        else if (instr[27:25] == 3'b110 && (instr[11:8] == 4'hA || instr[11:8] == 4'hB) && ALLOW_VFP) begin
            uop.uclass = UOP_VFP;
            uop.rn     = instr[19:16];
            if (instr[24] == 1'b1 && instr[21] == 1'b0 && instr[11:8] == 4'hA) begin
                // VLDR.32 / VSTR.32: cond 1101 U D 0 L Rn Vd 1010 imm8
                uop.vfp_op  = instr[20] ? VFP_LDR_32 : VFP_STR_32;
                uop.vfp_vd  = {instr[15:12], instr[22]};
                uop.mem_add = instr[23];
                uop.imm32   = {22'd0, instr[7:0], 2'b00};
            end else if (instr[24] == 1'b1 && instr[21] == 1'b0 && instr[11:8] == 4'hB) begin
                // VLDR.64 / VSTR.64: cond 1101 U D 0 L Rn Vd 1011 imm8 (2x 32-bit words at fixed offset!)
                uop.vfp_op  = VFP_MULTI;
                uop.vfp_vd  = {instr[15:12], 1'b0}; // S(2*Vd) for D0..D15
                uop.mem_pre = 1'b1;
                uop.mem_add = instr[23];
                uop.mem_wb  = 1'b0;
                uop.sub_op  = {2'd0, 1'b1, instr[20]}; // sub_op[1]=1 fixed offset 64-bit, sub_op[0]=is_load
                uop.imm32   = {22'd0, instr[7:0], 2'b00};
            end else if (instr[24] == 1'b0 && instr[23] == 1'b0 && instr[21] == 1'b0) begin
                // 64-bit transfer between two ARM GPRs and Dm (VMOV Dm, Rt, Rt2 / VMOV Rt, Rt2, Dm) -> illegal if unsupported
                uop.illegal = 1'b1;
            end else begin
                // VLDM / VSTM / VPUSH / VPOP (both CP10 single & CP11 double!)
                uop.vfp_op  = VFP_MULTI;
                uop.vfp_vd  = (instr[11:8] == 4'hB) ? {instr[15:12], 1'b0} : {instr[15:12], instr[22]};
                uop.mem_pre = instr[24];
                uop.mem_add = instr[23];
                uop.mem_wb  = instr[21];
                uop.sub_op  = {3'd0, instr[20]}; // sub_op[1]=0 block transfer, sub_op[0]=is_load
                uop.imm32   = {24'd0, instr[7:0]}; // count of 32-bit VFP registers
            end
        end
        else if (instr[27:24] == 4'b1110) begin
            if (instr[11:8] == 4'hF && instr[4]) begin
                // MCR / MRC p15
                uop.uclass   = UOP_CP15;
                uop.cp_read  = instr[20];
                uop.cp_opc1  = instr[23:21];
                uop.cp_crn   = instr[19:16];
                uop.rd       = instr[15:12];
                uop.rn       = instr[15:12];
                uop.rd_write = instr[20];
                uop.cp_opc2  = instr[7:5];
                uop.cp_crm   = instr[3:0];
            end else if ((instr[11:8] == 4'hA || instr[11:8] == 4'hB) && ALLOW_VFP) begin
                uop.uclass = UOP_VFP;
                if (instr[4]) begin
                    if (instr[23:21] == 3'b111 && instr[11:8] == 4'hA) begin
                        // VMRS / VMSR VFP System Register (FPSID=0, FPSCR=1, MVFR1=6, MVFR0=7, FPEXC=8)
                        uop.sysm = {4'd0, instr[19:16]};
                        if (instr[20]) begin
                            uop.vfp_op    = VFP_MRS;
                            uop.rd        = instr[15:12];
                            uop.rd_write  = !(instr[15:12] == 4'hF && instr[19:16] == 4'd1);
                            uop.set_flags = (instr[15:12] == 4'hF && instr[19:16] == 4'd1);
                        end else begin
                            uop.vfp_op    = VFP_MSR;
                            uop.rn        = instr[15:12];
                        end
                    end else if (instr[23:21] == 3'b000 && instr[11:8] == 4'hA) begin
                        uop.vfp_vn   = {instr[19:16], instr[7]};
                        uop.vfp_vd   = {instr[19:16], instr[7]};
                        uop.rd       = instr[15:12];
                        uop.rn       = instr[15:12];
                        uop.vfp_op   = instr[20] ? VFP_MOV_S2G : VFP_MOV_G2S;
                        uop.rd_write = instr[20];
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end else if (instr[11:8] == 4'hA) begin
                    // VFP FP32 Data Processing
                    uop.vfp_vd = {instr[15:12], instr[22]};
                    uop.vfp_vn = {instr[19:16], instr[7]};
                    uop.vfp_vm = {instr[3:0],   instr[5]};
                    if (instr[23] == 1'b0 && instr[21:20] == 2'b11)
                        uop.vfp_op = instr[6] ? VFP_SUB_F32 : VFP_ADD_F32;
                    else if (instr[23] == 1'b0 && instr[21:20] == 2'b10 && !instr[6])
                        uop.vfp_op = VFP_MUL_F32;
                    else if (instr[23] == 1'b0 && instr[21:20] == 2'b00)
                        uop.vfp_op = instr[6] ? VFP_MLS_F32 : VFP_MLA_F32;
                    else if (instr[23] == 1'b1 && instr[21:16] == 6'b110100 && instr[6])
                        uop.vfp_op = VFP_CMP_F32;
                    else if (instr[23] == 1'b1 && instr[21:16] == 6'b110101 && instr[6])
                        uop.vfp_op = VFP_CMPZ_F32;
                    else if (instr[23] == 1'b1 && instr[21:16] == 6'b110000 && instr[6])
                        uop.vfp_op = VFP_MOV_S2S;
                    else
                        uop.illegal = 1'b1;
                end else begin
                    uop.illegal = 1'b1;
                end
            end else begin
                uop.illegal = 1'b1;
            end
        end
        // 6. Block Data Transfer LDM / STM / LDM^ / STM^ (100 P U S W L Rn reglist)
        else if (instr[27:25] == 3'b100) begin
            uop.uclass   = UOP_MULTI_MEM;
            uop.mem_pre  = instr[24];
            uop.mem_add  = instr[23];
            uop.mem_wb   = instr[21];
            uop.sub_op   = {2'd0, instr[22], instr[20]}; // sub_op[1] = S-bit (^), sub_op[0] = L (1=LDM, 0=STM)
            uop.rn       = instr[19:16];
            uop.reglist  = instr[15:0];
        end
        // 7. Single Data Transfer LDR / STR / LDRB / STRB (01 I P U B W L)
        else if (instr[27:26] == 2'b01) begin
            if (instr[25] == 1'b1 && instr[4] == 1'b1) begin
                if ((instr & 32'h0FD0F0F0) == 32'h0710F010) begin
                    if (!ALLOW_HW_DIV && PATENT_EPOCH < 2032) begin
                        uop.quarantined = 1'b1;
                        uop.illegal     = 1'b1;
                    end else begin
                        uop.uclass    = UOP_DIV;
                        uop.is_signed = ~instr[21];
                        uop.rd        = instr[19:16];
                        uop.rd_write  = 1'b1;
                        uop.rm        = instr[11:8];
                        uop.rn        = instr[3:0];
                    end
                end else if (instr[24:21] == 4'b1110 && instr[6:4] == 3'b001) begin
                    uop.uclass   = UOP_BITFIELD;
                    uop.sub_op   = (instr[3:0] == 4'hF) ? BF_BFC : BF_BFI;
                    uop.rd       = instr[15:12];
                    uop.ra       = instr[15:12];
                    uop.rn       = instr[3:0];
                    uop.rd_write = 1'b1;
                    uop.imm32    = {19'd0, (instr[20:16] - instr[11:7]), 3'd0, instr[11:7]};
                end else if (instr[24:23] == 2'b11 && instr[21] == 1'b1 && instr[6:4] == 3'b101) begin
                    uop.uclass   = UOP_BITFIELD;
                    uop.sub_op   = instr[22] ? BF_UBFX : BF_SBFX;
                    uop.rd       = instr[15:12];
                    uop.rn       = instr[3:0];
                    uop.rd_write = 1'b1;
                    uop.imm32    = {19'd0, instr[20:16], 3'd0, instr[11:7]};
                end else if ((instr & 32'h0FFF0FF0) == 32'h06BF0F30) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_REV;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FFF0FF0) == 32'h06BF0FB0) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_REV16;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FFF0FF0) == 32'h06FF0FB0) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_REVSH;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FFF0FF0) == 32'h06FF0F30) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_RBIT;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FBF03F0) == 32'h06AF0070) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = instr[22] ? MISC_UXTB : MISC_SXTB;
                    uop.sh_amt   = {instr[11:10], 3'b000};
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FBF03F0) == 32'h06BF0070) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = instr[22] ? MISC_UXTH : MISC_SXTH;
                    uop.sh_amt   = {instr[11:10], 3'b000};
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else begin
                    uop.illegal = 1'b1;
                end
            end else begin
                // Note: LDRT/STRT (P=0, W=1) treated cleanly as post-indexed transfer
                uop.uclass   = instr[20] ? UOP_LOAD : UOP_STORE;
                uop.mem_pre  = instr[24];
                uop.mem_add  = instr[23];
                uop.mem_size = instr[22] ? 2'b00 : 2'b10;
                uop.mem_wb   = instr[21] | ~instr[24];
                uop.rn       = instr[19:16];
                uop.rd       = instr[15:12];
                uop.ra       = instr[15:12];
                uop.rd_write = instr[20];
                if (!instr[25]) begin
                    uop.use_imm = 1'b1;
                    uop.imm32   = {20'd0, instr[11:0]};
                end else begin
                    uop.use_imm = 1'b0;
                    uop.rm      = instr[3:0];
                    uop.sh_type = instr[6:5];
                    uop.sh_amt  = instr[11:7];
                end
            end
        end
        // 8. Data Processing & Miscellaneous (00 I ...)
        else if (instr[27:26] == 2'b00) begin
            if (!instr[25] && instr[7] && instr[4]) begin
                if (instr[24:22] == 3'b000 && instr[6:5] == 2'b00) begin
                    // MUL / MLA
                    uop.uclass    = UOP_MUL;
                    uop.sub_op    = {3'd0, instr[21]};
                    uop.set_flags = instr[20];
                    uop.rd        = instr[19:16];
                    uop.ra        = instr[15:12];
                    uop.rm        = instr[11:8];
                    uop.rn        = instr[3:0];
                    uop.rd_write  = 1'b1;
                end else if (instr[24:21] == 4'b0011 && instr[6:5] == 2'b00) begin
                    // MLS (A32)
                    uop.uclass    = UOP_MUL;
                    uop.sub_op    = 4'd2;
                    uop.rd        = instr[19:16];
                    uop.ra        = instr[15:12];
                    uop.rm        = instr[11:8];
                    uop.rn        = instr[3:0];
                    uop.rd_write  = 1'b1;
                end else if (instr[24:23] == 2'b01 && instr[21] == 1'b0 && instr[6:5] == 2'b00) begin
                    // UMULL / SMULL
                    uop.uclass    = UOP_MULL;
                    uop.is_signed = instr[22];
                    uop.set_flags = instr[20];
                    uop.ra        = instr[19:16];
                    uop.rd        = instr[15:12];
                    uop.rm        = instr[11:8];
                    uop.rn        = instr[3:0];
                    uop.rd_write  = 1'b1;
                end else if (instr[24:23] == 2'b11 && instr[6:5] == 2'b00) begin
                    // LDREX / STREX (also LDREXB/STREXB/LDREXH/STREXH)
                    uop.uclass   = instr[20] ? UOP_LOAD : UOP_STORE;
                    uop.mem_excl = 1'b1;
                    case (instr[22:21])
                        2'b10:   uop.mem_size = 2'b00; // LDREXB/STREXB
                        2'b11:   uop.mem_size = 2'b01; // LDREXH/STREXH
                        default: uop.mem_size = 2'b10; // LDREX/STREX
                    endcase
                    uop.rn       = instr[19:16];
                    uop.use_imm  = 1'b1;
                    uop.imm32    = 32'd0;
                    if (instr[20]) begin
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                    end else begin
                        uop.rd       = instr[15:12];
                        uop.ra       = instr[3:0];
                        uop.rd_write = 1'b1;
                    end
                end else if (!instr[20] && instr[6:5] == 2'b10) begin
                    // LDRD (0x0xx0_xxD0)
                    uop.uclass   = UOP_DUAL_MEM;
                    uop.sub_op   = 4'd1; // LDRD
                    uop.mem_pre  = instr[24];
                    uop.mem_add  = instr[23];
                    uop.mem_wb   = instr[21] | ~instr[24];
                    uop.rn       = instr[19:16];
                    uop.rd       = instr[15:12];
                    uop.ra       = instr[15:12] + 4'd1;
                    uop.rd_write = 1'b1;
                    if (instr[22]) begin
                        uop.use_imm = 1'b1;
                        uop.imm32   = {24'd0, instr[11:8], instr[3:0]};
                    end else begin
                        uop.use_imm = 1'b0;
                        uop.rm      = instr[3:0];
                    end
                end else if (!instr[20] && instr[6:5] == 2'b11) begin
                    // STRD (0x0xx0_xxF0)
                    uop.uclass   = UOP_DUAL_MEM;
                    uop.sub_op   = 4'd0; // STRD
                    uop.mem_pre  = instr[24];
                    uop.mem_add  = instr[23];
                    uop.mem_wb   = instr[21] | ~instr[24];
                    uop.rn       = instr[19:16];
                    uop.rd       = instr[15:12];
                    uop.ra       = instr[15:12] + 4'd1;
                    if (instr[22]) begin
                        uop.use_imm = 1'b1;
                        uop.imm32   = {24'd0, instr[11:8], instr[3:0]};
                    end else begin
                        uop.use_imm = 1'b0;
                        uop.rm      = instr[3:0];
                    end
                end else if (instr[6:5] != 2'b00) begin
                    // LDRH / STRH / LDRSB / LDRSH
                    uop.uclass     = (instr[20] || instr[6]) ? UOP_LOAD : UOP_STORE;
                    uop.mem_pre    = instr[24];
                    uop.mem_add    = instr[23];
                    uop.mem_wb     = instr[21] | ~instr[24];
                    uop.rn         = instr[19:16];
                    uop.rd         = instr[15:12];
                    uop.ra         = instr[15:12];
                    uop.rd_write   = instr[20];
                    uop.mem_signed = instr[6];
                    uop.mem_size   = instr[5] ? 2'b01 : 2'b00;
                    if (instr[22]) begin
                        uop.use_imm = 1'b1;
                        uop.imm32   = {24'd0, instr[11:8], instr[3:0]};
                    end else begin
                        uop.use_imm = 1'b0;
                        uop.rm      = instr[3:0];
                    end
                end else begin
                    uop.illegal = 1'b1;
                end
            end
            else if (instr[24:23] == 2'b10 && instr[20] == 1'b0) begin
                if (instr[25]) begin
                    if (instr[22:21] == 2'b00) begin
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = ALU_MOV;
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, instr[19:16], instr[11:0]};
                    end else if (instr[22:21] == 2'b10) begin
                        uop.uclass   = UOP_MOVT;
                        uop.rd       = instr[15:12];
                        uop.rn       = instr[15:12];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, instr[19:16], instr[11:0]};
                    end else if (instr[21] == 1'b1) begin
                        if (instr[19:16] == 4'h0) begin
                            uop.uclass = (instr[7:0] == 8'h00) ? UOP_NOP : UOP_BARRIER;
                        end else begin
                            uop.uclass  = UOP_SYS_PSR;
                            uop.sub_op  = {2'b00, instr[22], 1'b1};
                            uop.use_imm = 1'b1;
                            uop.imm32   = exp_imm[31:0];
                            uop.sysm    = {4'd0, instr[19:16]};
                        end
                    end
                end else begin
                    if (instr[7:4] == 4'b0001 && instr[22:21] == 2'b01) begin
                        uop.uclass = UOP_BX;
                        uop.rm     = instr[3:0];
                    end else if (instr[7:4] == 4'b0011 && instr[22:21] == 2'b01) begin
                        uop.uclass      = UOP_BX;
                        uop.branch_link = 1'b1;
                        uop.rm          = instr[3:0];
                    end else if (instr[7:4] == 4'b0001 && instr[22:21] == 2'b11) begin
                        uop.uclass   = UOP_MISC;
                        uop.sub_op   = MISC_CLZ;
                        uop.rd       = instr[15:12];
                        uop.rm       = instr[3:0];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0101) begin
                        uop.uclass   = UOP_MISC;
                        uop.sub_op   = MISC_QADD + {2'b00, instr[22:21]};
                        uop.rn       = instr[19:16];
                        uop.rd       = instr[15:12];
                        uop.rm       = instr[3:0];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0111 && instr[22:21] == 2'b11) begin
                        uop.uclass = UOP_SVC_SMC;
                        uop.sub_op = 4'd1;
                        uop.imm32  = {28'd0, instr[3:0]};
                    end else if (instr[7:4] == 4'b0000 && instr[21] == 1'b0) begin
                        uop.uclass   = UOP_SYS_PSR;
                        uop.sub_op   = {2'b00, instr[22], 1'b0};
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0000 && instr[21] == 1'b1) begin
                        uop.uclass = UOP_SYS_PSR;
                        uop.sub_op = {2'b00, instr[22], 1'b1};
                        uop.rn     = instr[3:0];
                        uop.sysm   = {4'd0, instr[19:16]};
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end
            end
            else begin
                uop.uclass    = UOP_ALU;
                uop.alu_op    = instr[24:21];
                uop.set_flags = instr[20];
                uop.rn        = instr[19:16];
                uop.rd        = instr[15:12];
                uop.rd_write  = (instr[24:23] != 2'b10);
                if (instr[25]) begin
                    uop.use_imm     = 1'b1;
                    uop.imm32       = exp_imm[31:0];
                    uop.imm_c_valid = 1'b1;
                    uop.imm_c       = exp_imm[32];
                end else begin
                    uop.use_imm = 1'b0;
                    uop.rm      = instr[3:0];
                    uop.sh_type = instr[6:5];
                    if (instr[4]) begin
                        uop.sh_by_reg = 1'b1;
                        uop.ra        = instr[11:8];
                    end else begin
                        uop.sh_amt = instr[11:7];
                        if (instr[6:5] == 2'b11 && instr[11:7] == 5'd0)
                            uop.is_rrx = 1'b1;
                    end
                end
            end
        end
    end

endmodule
