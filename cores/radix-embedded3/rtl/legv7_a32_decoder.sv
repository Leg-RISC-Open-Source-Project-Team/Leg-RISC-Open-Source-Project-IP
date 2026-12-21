`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_a32_decoder.sv
// Clean-Room Legv7 32-bit A32 Decoder (with Patent-Epoch Enforcement)
// Supports A32 Integer, Bitfield, Mul/Div, Saturating DSP, Load/Store/LDM/STM,
// Sync/Barriers, CP15, SMC (Gen-1), and VFPv3-D16 (CP10).
////////////////////////////////////////////////////////////////////////////////

module legv7_a32_decoder
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter bit ALLOW_HW_DIV = 1'b1, // Enabled across E3/RT4/Max cores (0 in v6-M E0/E0Plus)
    parameter bit ALLOW_VFP    = 1'b1  // 1 in Max9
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
            if (instr == 32'hF57FF01F || instr[31:4] == 28'hF57FF04 ||
                instr[31:4] == 28'hF57FF05 || instr[31:4] == 28'hF57FF06) begin
                uop.uclass = UOP_BARRIER;
                uop.sub_op = instr[7:4]; // 1=CLREX, 4=DSB, 5=DMB, 6=ISB
            end else if ((instr & 32'hFF100000) == 32'hF1000000) begin
                // CPS / CPSID / CPSIE
                uop.uclass  = UOP_SYS_PSR;
                uop.sub_op  = 4'd4; // CPS
                uop.imm32   = {12'd0, instr[19:0]};
            end else if (instr[27:25] == 3'b101) begin
                // BLX (imm) to Thumb
                uop.uclass      = UOP_BRANCH;
                uop.branch_link = 1'b1;
                uop.sub_op      = 4'd1; // switch to Thumb
                uop.imm32       = {{6{instr[23]}}, instr[23:0], instr[24], 1'b0};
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
            // HVC #imm16 (ARMv7VE Hypervisor Call - quarantined until 2032)
            uop.quarantined = 1'b1;
            uop.illegal     = 1'b1;
        end
        else if ((instr & 32'h0FB00E50) == 32'h0EA00A00 && PATENT_EPOCH < 2036) begin
            // VFMA/VFMS (.F32/.F64) (VFPv4 Single-Pass FMA US9696964B2 - quarantined until 2036)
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
        // 5. Coprocessor / VFPv3-D16 (110x / 1110, CP10=F32 & CP11=F64)
        else if (instr[27:25] == 3'b110 && (instr[11:8] == 4'hA || instr[11:8] == 4'hB) && ALLOW_VFP) begin
            logic is_dp;
            is_dp       = (instr[11:8] == 4'hB);
            uop.rn      = instr[19:16];
            uop.vfp_vd  = is_dp ? {instr[15:12], 1'b0} : {instr[15:12], instr[22]};
            uop.use_imm = 1'b1;
            uop.mem_add = instr[23];
            uop.imm32   = {22'd0, instr[7:0], 2'b00};
            if (instr[24] && !instr[21]) begin
                if (is_dp) begin
                    // VLDR.64 / VSTR.64 (2 consecutive words via MEM_MULTI)
                    uop.uclass  = UOP_MULTI_MEM;
                    uop.sub_op  = {3'b110, instr[20]};
                    uop.mem_pre = 1'b1;
                    uop.mem_wb  = 1'b0;
                    uop.illegal = instr[22];
                end else begin
                    uop.uclass = UOP_VFP;
                    uop.vfp_op = instr[20] ? VFP_LDR_32 : VFP_STR_32;
                end
            end else if (instr[24]!=instr[23] && (!instr[24] || instr[21])) begin
                // VLDM/VSTM/VPUSH/VPOP IA or DB. Count is in 32-bit words (even for CP11 D-regs).
                uop.uclass = UOP_MULTI_MEM;
                uop.sub_op = {3'b010,instr[20]};
                uop.mem_pre = instr[24];
                uop.mem_wb = instr[21];
                uop.illegal = uop.rn==15 || instr[7:0]==0 ||
                              (is_dp && (instr[22] || instr[0])) ||
                              ({4'd0,uop.vfp_vd}+{1'b0,instr[7:0]})>32;
            end else uop.illegal = 1;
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
            end else if (instr[11:8] == 4'hA && ALLOW_VFP) begin
                uop.uclass = UOP_VFP;
                if (instr[4]) begin
                    // Register transfer between ARM GPR and VFP
                    if (instr[23:21]==3'b111 && instr[7:0]==8'h10 &&
                        (instr[19:16]==1 || instr[19:16]==8)) begin
                        uop.sub_op = instr[19:16];
                        uop.rn = instr[15:12];
                        // VMRS Rt / APSR_nzcv, FPSCR
                        uop.vfp_op    = instr[20] ? VFP_MRS : VFP_MSR;
                        uop.illegal   = instr[15:12]==15 && (!instr[20] || instr[19:16]!=1);
                        uop.rd        = instr[15:12];
                        uop.rd_write  = instr[20] && (instr[15:12] != 4'hF);
                        uop.set_flags = (instr[15:12] == 4'hF);
                    end else if (instr[23:21] == 3'b000) begin
                        uop.vfp_vn   = {instr[19:16], instr[7]};
                        uop.vfp_vd   = {instr[19:16], instr[7]};
                        uop.rd       = instr[15:12];
                        uop.rn       = instr[15:12];
                        uop.vfp_op   = instr[20] ? VFP_MOV_S2G : VFP_MOV_G2S;
                        uop.rd_write = instr[20];
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end else begin
                    // VFP Data Processing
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
                        uop.vfp_op = instr[7] ? VFP_ABS : VFP_MOV_S2S;
                    else
                        uop.illegal = 1'b1;
                end
            end else begin
                uop.illegal = 1'b1;
            end
        end
        // 6. Block Data Transfer LDM / STM (100 P U S W L Rn reglist)
        else if (instr[27:25] == 3'b100) begin
            uop.uclass   = UOP_MULTI_MEM;
            uop.mem_pre  = instr[24];
            uop.mem_add  = instr[23];
            uop.mem_wb   = instr[21];
            uop.sub_op   = {3'd0, instr[20]}; // 1 = LDM, 0 = STM
            uop.rn       = instr[19:16];
            uop.reglist  = instr[15:0];
        end
        // 7. Single Data Transfer LDR / STR / LDRB / STRB (01 I P U B W L)
        else if (instr[27:26] == 2'b01) begin
            if (instr[25] == 1'b1 && instr[4] == 1'b1) begin
                // Media / Divide / Bitfield / REV / UXTB space!
                if ((instr & 32'h0FD0F0F0) == 32'h0710F010) begin
                    // SDIV / UDIV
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
                    // BFI / BFC
                    uop.uclass   = UOP_BITFIELD;
                    uop.sub_op   = (instr[3:0] == 4'hF) ? BF_BFC : BF_BFI;
                    uop.rd       = instr[15:12];
                    uop.ra       = instr[15:12]; // Read existing Rd to merge bitfield
                    uop.rn       = instr[3:0];
                    uop.rd_write = 1'b1;
                    // width_m1 = msb - lsb
                    uop.imm32    = {19'd0, (instr[20:16] - instr[11:7]), 3'd0, instr[11:7]};
                end else if (instr[24:23] == 2'b11 && instr[21] == 1'b1 && instr[6:4] == 3'b101) begin
                    // SBFX / UBFX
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
                end else if ((instr & 32'h0fff0ff0)==32'h06bf0fb0 ||
                             (instr & 32'h0fff0ff0)==32'h06ff0f30 ||
                             (instr & 32'h0fff0ff0)==32'h06ff0fb0) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = !instr[22] ? MISC_REV16 : (instr[7] ? MISC_REVSH : MISC_RBIT);
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1;
                    uop.illegal  = uop.rd==15 || uop.rm==15;
                end else if ((instr & 32'h0FAF03F0) == 32'h06AF0070) begin
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = instr[20] ? (instr[22] ? MISC_UXTH : MISC_SXTH) :
                                               (instr[22] ? MISC_UXTB : MISC_SXTB);
                    uop.sh_amt   = {instr[11:10], 3'b000};
                    uop.illegal  = instr[15:12]==15 || instr[3:0]==15;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else begin
                    uop.illegal = 1'b1;
                end
            end else begin
                uop.uclass   = instr[20] ? UOP_LOAD : UOP_STORE;
                uop.mem_pre  = instr[24];
                uop.mem_add  = instr[23];
                uop.mem_size = instr[22] ? 2'b00 : 2'b10;
                uop.mem_wb   = instr[21] | ~instr[24];
                uop.rn       = instr[19:16];
                uop.rd       = instr[15:12]; // Rt (loaded dest or stored data)
                uop.ra       = instr[15:12]; // Store value read through Ra port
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
            // A32 SMULxy and SMLAxy. Match before generic data processing.
            if ((instr & 32'h0ff0_f090)==32'h0160_0080 ||
                (instr & 32'h0ff0_0090)==32'h0100_0080) begin
                uop.uclass   = UOP_MUL;
                uop.sub_op   = instr[22] ? 4'd3 : 4'd4;
                uop.imm32    = {30'd0,instr[6:5]};
                uop.rd       = instr[19:16];
                uop.ra       = instr[15:12];
                uop.rm       = instr[11:8];
                uop.rn       = instr[3:0];
                uop.rd_write = 1'b1;
                uop.illegal  = uop.rd==15 || uop.rn==15 || uop.rm==15 || uop.ra==15;
            end else if (!instr[25] && instr[7] && instr[4]) begin
                // Multiply / Synchronization / Extra Load-Store
                if ((instr & 32'h0ff000f0)==32'h00600090) begin
                    uop.uclass = UOP_MUL;
                    uop.sub_op = 2;
                    uop.rd = instr[19:16];
                    uop.ra = instr[15:12];
                    uop.rm = instr[11:8];
                    uop.rn = instr[3:0];
                    uop.rd_write = 1;
                    uop.illegal = uop.rd==15 || uop.ra==15 || uop.rm==15 || uop.rn==15;
                end else if (instr[24:22] == 3'b000 && instr[6:5] == 2'b00) begin
                    // MUL / MLA
                    uop.uclass    = UOP_MUL;
                    uop.sub_op    = {3'd0, instr[21]};
                    uop.set_flags = instr[20];
                    uop.rd        = instr[19:16];
                    uop.ra        = instr[15:12];
                    uop.rm        = instr[11:8];
                    uop.rn        = instr[3:0];
                    uop.rd_write  = 1'b1;
                end else if (instr[24:23] == 2'b01 && instr[6:5] == 2'b00) begin
                    // UMULL / SMULL
                    uop.uclass    = UOP_MULL;
                    uop.sub_op[0] = instr[21];
                    uop.illegal   = instr[19:16]==instr[15:12] || instr[19:16]==15 ||
                                    instr[15:12]==15 || instr[11:8]==15 || instr[3:0]==15;
                    uop.is_signed = instr[22];
                    uop.set_flags = instr[20];
                    uop.ra        = instr[19:16]; // RdHi
                    uop.rd        = instr[15:12]; // RdLo
                    uop.rm        = instr[11:8];
                    uop.rn        = instr[3:0];
                    uop.rd_write  = 1'b1;
                end else if (instr[24:23] == 2'b11 && instr[6:5] == 2'b00) begin
                    // LDREX / STREX
                    uop.uclass   = instr[20] ? UOP_LOAD : UOP_STORE;
                    uop.mem_excl = 1'b1;
                    uop.illegal = instr[22:21]==2'b01 || instr[11:8]!=15 ||
                                  (instr[20] && instr[3:0]!=15);
                    case (instr[22:21])
                        2: uop.mem_size=0;
                        3: uop.mem_size=1;
                        default: uop.mem_size=2;
                    endcase
                    uop.rn       = instr[19:16];
                    uop.use_imm  = 1'b1;
                    uop.imm32    = 32'd0;
                    if (instr[20]) begin
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                    end else begin
                        uop.rd       = instr[15:12]; // status dest Rd
                        uop.ra       = instr[3:0];   // store value Rt
                        uop.rd_write = 1'b1;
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
                    if (!instr[20] && instr[6]) begin
                        uop.uclass = UOP_DUAL_MEM;
                        uop.sub_op[0] = !instr[5];
                        uop.reglist = 16'h3 << uop.rd;
                        uop.ra = uop.rd + 1;
                        uop.illegal = uop.rd[0] || uop.rd>=14 ||
                            (uop.mem_wb && (uop.rn==15 || uop.rn==uop.rd || uop.rn==uop.ra)) ||
                            (!instr[22] && (instr[11:8]!=0 || instr[3:0]==15));
                    end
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
                // Misc / MOVW / MOVT / BX / BLX / CLZ / MRS / MSR / SMC / QADD / Hints
                if (instr[25]) begin
                    if (instr[22:21] == 2'b00) begin
                        // MOVW
                        uop.uclass   = UOP_ALU;
                        uop.alu_op   = ALU_MOV;
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, instr[19:16], instr[11:0]};
                    end else if (instr[22:21] == 2'b10) begin
                        // MOVT
                        uop.uclass   = UOP_MOVT;
                        uop.rd       = instr[15:12];
                        uop.rn       = instr[15:12];
                        uop.rd_write = 1'b1;
                        uop.use_imm  = 1'b1;
                        uop.imm32    = {16'd0, instr[19:16], instr[11:0]};
                    end else if (instr[21] == 1'b1) begin
                        // MSR immediate / NOP / WFI / WFE / SEV
                        if (instr[19:16] == 4'h0) begin
                            uop.uclass = (instr[7:0] == 8'h00) ? UOP_NOP : UOP_BARRIER;
                        end else begin
                            uop.uclass  = UOP_SYS_PSR;
                            uop.sub_op  = {2'b00, instr[22], 1'b1}; // MSR
                            uop.use_imm = 1'b1;
                            uop.imm32   = exp_imm[31:0];
                            uop.sysm    = {4'd0, instr[19:16]};
                        end
                    end
                end else begin
                    if (instr[7:4] == 4'b0001 && instr[22:21] == 2'b01) begin
                        // BX Rm
                        uop.uclass = UOP_BX;
                        uop.rm     = instr[3:0];
                    end else if (instr[7:4] == 4'b0011 && instr[22:21] == 2'b01) begin
                        // BLX Rm
                        uop.uclass      = UOP_BX;
                        uop.branch_link = 1'b1;
                        uop.rm          = instr[3:0];
                    end else if (instr[7:4] == 4'b0001 && instr[22:21] == 2'b11) begin
                        // CLZ
                        uop.uclass   = UOP_MISC;
                        uop.sub_op   = MISC_CLZ;
                        uop.rd       = instr[15:12];
                        uop.rm       = instr[3:0];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0101) begin
                        // QADD / QSUB / QDADD / QDSUB
                        uop.uclass   = UOP_MISC;
                        uop.sub_op   = MISC_QADD + {2'b00, instr[22:21]};
                        uop.rn       = instr[19:16];
                        uop.rd       = instr[15:12];
                        uop.rm       = instr[3:0];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0111 && instr[22:21] == 2'b11) begin
                        // SMC #imm4 (TrustZone Gen-1 Monitor Call - US7949866B2 expired 2024)
                        uop.uclass = UOP_SVC_SMC;
                        uop.sub_op = 4'd1; // SMC
                        uop.imm32  = {28'd0, instr[3:0]};
                    end else if (instr[7:4] == 4'b0000 && instr[21] == 1'b0) begin
                        // MRS Rd, CPSR/SPSR
                        uop.uclass   = UOP_SYS_PSR;
                        uop.sub_op   = {2'b00, instr[22], 1'b0}; // MRS
                        uop.rd       = instr[15:12];
                        uop.rd_write = 1'b1;
                    end else if (instr[7:4] == 4'b0000 && instr[21] == 1'b1) begin
                        // MSR CPSR/SPSR, Rn
                        uop.uclass = UOP_SYS_PSR;
                        uop.sub_op = {2'b00, instr[22], 1'b1}; // MSR
                        uop.rn     = instr[3:0];
                        uop.sysm   = {4'd0, instr[19:16]};
                    end else begin
                        uop.illegal = 1'b1;
                    end
                end
            end
            else begin
                // Standard A32 Data Processing
                uop.uclass    = UOP_ALU;
                uop.alu_op    = instr[24:21];
                uop.set_flags = instr[20];
                uop.rn        = instr[19:16];
                uop.rd        = instr[15:12];
                uop.rd_write  = (instr[24:23] != 2'b10); // False for TST/TEQ/CMP/CMN
                if (instr[25]) begin
                    uop.use_imm     = 1'b1;
                    uop.imm32       = exp_imm[31:0];
                    // Unrotated logical immediates preserve the execution-time C flag.
                    uop.imm_c_valid = instr[11:8] != 4'd0;
                    uop.imm_c       = exp_imm[32];
                end else begin
                    uop.use_imm = 1'b0;
                    uop.rm      = instr[3:0];
                    uop.sh_type = instr[6:5];
                    if (instr[4]) begin
                        uop.sh_by_reg = 1'b1;
                        uop.ra        = instr[11:8]; // Rs shift register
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
