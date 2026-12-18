`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0Performance (Legv7Max)
// Module:  radix_max0_perf_dual_decoder
// Clean-Room 96-Bit (3-Word) Variable-Length Fetch Window Aligner +
// Cortex-A7-Class Asymmetric Restricted Dual-Decoder:
//   - Zero-bubble alignment for ANY A32+A32, T16+T16, T16+T32, T32+T16,
//     or T32+T32 instruction pair across 32-bit word boundaries.
//   - Slot 0: Primary Unrestricted Legv7Max Decoder (A32 + T16/T32 + VFPv3-D16)
//   - Slot 1: Restricted Fast Secondary Decoder -> slot1_eligible
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_perf_dual_decoder
    import legv7_pkg::*;
#(
    parameter int PATENT_EPOCH = 2026,
    parameter bit ALLOW_HW_DIV = 1'b1,
    parameter bit ALLOW_VFP    = 1'b1,
    parameter bit SECOND_SLOT  = 1'b1
)(
    input  logic [31:0] ibus_rdata0,   // Word at {pc[31:2], 2'b00}
    input  logic [31:0] ibus_rdata1,   // Word at {pc[31:2], 2'b00} + 4
    input  logic [31:0] ibus_rdata2,   // Word at {pc[31:2], 2'b00} + 8
    input  logic [31:0] pc,
    input  logic        cpsr_t,
    input  logic [7:0]  cpsr_it,
    input  logic        cin,

    output leg_uop_t    uop0,
    output leg_uop_t    uop1,
    output logic [31:0] pc_slot1,
    output logic [31:0] pc_after_s1,
    output logic        slot1_eligible
);

    localparam logic [3:0] XMISC_EXT = 4'd13; // UXT*/SXT*/UXTA*/SXTA* with rotation
    localparam logic [3:0] XMISC_SAT = 4'd14; // SSAT / USAT (Pipe 0 only)

    // -------------------------------------------------------------------------
    // 1. 96-Bit (6-Halfword) Zero-Bubble Fetch Window Alignment
    // -------------------------------------------------------------------------
    logic [15:0] h0, h1, h2, h3, h4;
    logic [15:0] t_hw0_s0, t_hw1_s0, t_hw0_s1, t_hw1_s1;
    logic        s0_t_wide, s1_t_wide;

    assign h0 = ibus_rdata0[15:0];
    assign h1 = ibus_rdata0[31:16];
    assign h2 = ibus_rdata1[15:0];
    assign h3 = ibus_rdata1[31:16];
    assign h4 = ibus_rdata2[15:0];

    always_comb begin
        if (!pc[1]) begin
            t_hw0_s0  = h0;
            t_hw1_s0  = h1;
            s0_t_wide = (h0[15:11] == 5'b11101) || (h0[15:11] == 5'b11110) || (h0[15:11] == 5'b11111);
            if (s0_t_wide) begin
                t_hw0_s1 = h2;
                t_hw1_s1 = h3;
            end else begin
                t_hw0_s1 = h1;
                t_hw1_s1 = h2;
            end
        end else begin
            t_hw0_s0  = h1;
            t_hw1_s0  = h2;
            s0_t_wide = (h1[15:11] == 5'b11101) || (h1[15:11] == 5'b11110) || (h1[15:11] == 5'b11111);
            if (s0_t_wide) begin
                // T32 at pc[1]==1 spans h1..h2; Slot 1 starts at h3 and may span h3..h4 (ibus_rdata2[15:0])!
                t_hw0_s1 = h3;
                t_hw1_s1 = h4;
            end else begin
                t_hw0_s1 = h2;
                t_hw1_s1 = h3;
            end
        end
        s1_t_wide = (t_hw0_s1[15:11] == 5'b11101) || (t_hw0_s1[15:11] == 5'b11110) || (t_hw0_s1[15:11] == 5'b11111);
    end

    assign pc_slot1    = pc + (cpsr_t ? (s0_t_wide ? 32'd4 : 32'd2) : 32'd4);
    assign pc_after_s1 = pc_slot1 + (cpsr_t ? (s1_t_wide ? 32'd4 : 32'd2) : 32'd4);

    // -------------------------------------------------------------------------
    // 2. Base Shared Legv7 Decoders
    // -------------------------------------------------------------------------
    leg_uop_t a32_raw0, a32_raw1, t32_raw0, t32_raw1;
    leg_uop_t a32_uop0, a32_uop1, t32_uop0, t32_uop1;

    legv7_a32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ALLOW_VFP)
    ) u_base_a32_0 (
        .instr (ibus_rdata0),
        .pc    (pc),
        .cin   (cin),
        .uop   (a32_raw0)
    );

    if (SECOND_SLOT) begin : gen_a32_second
        legv7_a32_decoder #(
            .PATENT_EPOCH (PATENT_EPOCH),
            .ALLOW_HW_DIV (ALLOW_HW_DIV),
            .ALLOW_VFP    (ALLOW_VFP)
        ) u_base_a32_1 (
            .instr (ibus_rdata1),
            .pc    (pc + 32'd4),
            .cin   (cin),
            .uop   (a32_raw1)
        );
    end else assign a32_raw1 = '0;

    legv7_t32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ALLOW_VFP)
    ) u_base_t32_0 (
        .hw0      (t_hw0_s0),
        .hw1      (t_hw1_s0),
        .pc       (pc),
        .it_state (cpsr_it),
        .cin      (cin),
        .uop      (t32_raw0)
    );

    // Note: Dual-issue is disabled whenever cpsr_it != 0 or Slot 0 is UOP_IT,
    // so Slot 1's effective IT state during dual-issue eligibility is always 8'h00.
    if (SECOND_SLOT) begin : gen_t32_second
        legv7_t32_decoder #(
            .PATENT_EPOCH (PATENT_EPOCH),
            .ALLOW_HW_DIV (ALLOW_HW_DIV),
            .ALLOW_VFP    (ALLOW_VFP)
        ) u_base_t32_1 (
            .hw0      (t_hw0_s1),
            .hw1      (t_hw1_s1),
            .pc       (pc_slot1),
            .it_state (8'h00),
            .cin      (cin),
            .uop      (t32_raw1)
        );
    end else assign t32_raw1 = '0;

    // -------------------------------------------------------------------------
    // 3. Shared VFPv3-D16 + Coprocessor Extension Helper (A32 & T32 CP10/CP11)
    // -------------------------------------------------------------------------
    function automatic leg_uop_t decode_vfp_ext(
        input logic [31:0] ins,
        input leg_uop_t    u_in,
        input logic [3:0]  eff_cond
    );
        leg_uop_t u;
        u          = u_in;
        u.cond     = eff_cond;

        // Quarantine VFPv4 fused VFMA / VFMS at PATENT_EPOCH == 2026
        if (((ins & 32'h0FB0_0E50) == 32'h0EA0_0A00 || (ins & 32'h0FB0_0E50) == 32'h0E90_0A00) && PATENT_EPOCH < 2036) begin
            u             = '0;
            u.valid       = 1'b1;
            u.is_32bit    = 1'b1;
            u.pc          = u_in.pc;
            u.cond        = eff_cond;
            u.quarantined = 1'b1;
            u.illegal     = 1'b1;
            return u;
        end

        if (!ALLOW_VFP) return u;

        // A. 64-bit 2-GPR <-> VFP transfer: VMOV Sm,Sm1,Rt,Rt2 (cp10) / VMOV Dm,Rt,Rt2 (cp11)
        if (ins[27:21] == 7'b1100_010 && ins[11:9] == 3'b101) begin
            u          = '0;
            u.valid    = 1'b1;
            u.is_32bit = 1'b1;
            u.pc       = u_in.pc;
            u.cond     = eff_cond;
            u.uclass   = UOP_VFP;
            u.vfp_op   = VFP_NOP;
            u.sub_op   = 4'd11;
            if ((ins[8] && (ins[7:6] != 2'b00 || !ins[4] || ins[5])) ||
                (!ins[8] && (ins[7:6] != 2'b00 || !ins[4] || {ins[3:0], ins[5]} == 5'd31))) begin
                u.illegal = 1'b1;
            end else begin
                u.mem_add  = ins[20]; // 1 = VFP->GPR (Rt, Rt2 <= Vm, Vm+1), 0 = GPR->VFP
                u.rd       = ins[15:12]; // Rt
                u.ra       = ins[19:16]; // Rt2
                u.rn       = ins[15:12];
                u.vfp_vm   = ins[8] ? {ins[3:0], 1'b0} : {ins[3:0], ins[5]};
                u.rd_write = ins[20];
            end
            return u;
        end

        // B. VFP Load/Store & Block Transfer (VLDR/VSTR/VPUSH/VPOP/VLDM/VSTM, cp10 & cp11)
        if (ins[27:25] == 3'b110 && ins[11:9] == 3'b101) begin
            logic P, U, D, W, L;
            P = ins[24]; U = ins[23]; D = ins[22]; W = ins[21]; L = ins[20];
            if (P && !W) begin
                if (!ins[8]) begin
                    // Single 32-bit VLDR.32 / VSTR.32 (already handled by base, ensure clean)
                    u          = '0;
                    u.valid    = 1'b1;
                    u.is_32bit = 1'b1;
                    u.pc       = u_in.pc;
                    u.cond     = eff_cond;
                    u.uclass   = UOP_VFP;
                    u.vfp_op   = L ? VFP_LDR_32 : VFP_STR_32;
                    u.rn       = ins[19:16];
                    u.vfp_vd   = {ins[15:12], D};
                    u.mem_pre  = 1'b1;
                    u.mem_add  = U;
                    u.mem_size = 2'b10;
                    u.imm32    = {22'd0, ins[7:0], 2'b00};
                end else begin
                    // 64-bit VLDR.64 / VSTR.64 Dd, [Rn, #+-imm8*4]
                    u          = '0;
                    u.valid    = 1'b1;
                    u.is_32bit = 1'b1;
                    u.pc       = u_in.pc;
                    u.cond     = eff_cond;
                    u.uclass   = UOP_VFP;
                    u.vfp_op   = VFP_NOP;
                    u.sub_op   = 4'd10;
                    if (D) begin
                        u.illegal = 1'b1; // D16..D31 absent on VFPv3-D16
                    end else begin
                        u.rn        = ins[19:16];
                        u.vfp_vd    = {ins[15:12], 1'b0};
                        u.mem_pre   = 1'b1;
                        u.mem_add   = U;
                        u.mem_wb    = 1'b0;
                        u.is_signed = L;
                        u.imm32     = {22'd0, ins[7:0], 2'b00};
                        u.sysm      = 8'h82; // [7]=direct-offset 64b, [6:0]=2 S-regs
                    end
                end
                return u;
            end else if ((!P && U) || (P && !U && W)) begin
                // VLDMIA[!] (P=0,U=1) / VSTMIA[!] (P=0,U=1) / VLDMDB! (P=1,U=0,W=1) / VSTMDB! (P=1,U=0,W=1)
                logic [7:0] cnt_s;
                logic [4:0] base_s;
                u          = '0;
                u.valid    = 1'b1;
                u.is_32bit = 1'b1;
                u.pc       = u_in.pc;
                u.cond     = eff_cond;
                u.uclass   = UOP_VFP;
                u.vfp_op   = VFP_NOP;
                u.sub_op   = 4'd10;
                base_s     = ins[8] ? {ins[15:12], 1'b0} : {ins[15:12], D};
                cnt_s      = ins[8] ? {ins[7:1], 1'b0}   : ins[7:0];
                if ((ins[8] && D) || cnt_s == 8'd0 || ({1'b0, base_s} + cnt_s[5:0] > 6'd32)) begin
                    u.illegal = 1'b1;
                end else begin
                    u.rn        = ins[19:16];
                    u.vfp_vd    = base_s;
                    u.mem_pre   = P;
                    u.mem_add   = U;
                    u.mem_wb    = W;
                    u.is_signed = L;
                    u.sysm      = {1'b0, cnt_s[6:0]};
                end
                return u;
            end
        end

        // C. CP10 Data Processing & System Register Transfers (ins[27:24] == 4'b1110, cp10)
        if (ins[27:24] == 4'b1110 && ins[11:8] == 4'hA) begin
            if (ins[4]) begin
                if (ins[23:21] == 3'b111) begin
                    u          = '0;
                    u.valid    = 1'b1;
                    u.is_32bit = 1'b1;
                    u.pc       = u_in.pc;
                    u.cond     = eff_cond;
                    u.uclass   = UOP_VFP;
                    u.sysm     = {4'd0, ins[19:16]};
                    if (ins[20]) begin
                        // VMRS
                        u.vfp_op    = VFP_MRS;
                        u.rd        = ins[15:12];
                        u.rd_write  = !(ins[19:16] == 4'd1 && ins[15:12] == 4'hF);
                        u.set_flags =  (ins[19:16] == 4'd1 && ins[15:12] == 4'hF);
                    end else begin
                        // VMSR
                        u.vfp_op = VFP_NOP;
                        u.sub_op = 4'd9;
                        u.rn     = ins[15:12];
                    end
                    return u;
                end
            end else begin
                // VFP FP32 Data Processing
                u          = '0;
                u.valid    = 1'b1;
                u.is_32bit = 1'b1;
                u.pc       = u_in.pc;
                u.cond     = eff_cond;
                u.uclass   = UOP_VFP;
                u.vfp_vd   = {ins[15:12], ins[22]};
                u.vfp_vn   = {ins[19:16], ins[7]};
                u.vfp_vm   = {ins[3:0],   ins[5]};

                if (!ins[23]) begin
                    case (ins[21:20])
                        2'b00: u.vfp_op = ins[6] ? VFP_MLS_F32 : VFP_MLA_F32;
                        2'b01: begin u.vfp_op = VFP_NOP; u.sub_op = ins[6] ? 4'd7 : 4'd8; end // VNMLA (bit6=1) / VNMLS (bit6=0)
                        2'b10: if (!ins[6]) u.vfp_op = VFP_MUL_F32;
                               else begin u.vfp_op = VFP_NOP; u.sub_op = 4'd6; end            // VNMUL
                        2'b11: u.vfp_op = ins[6] ? VFP_SUB_F32 : VFP_ADD_F32;
                    endcase
                end else if (ins[21:20] == 2'b11) begin
                    if (ins[7:4] == 4'b0000) begin
                        // VMOV.F32 Sd, #imm8 (VFPv3 expanded immediate)
                        logic [7:0] imm8;
                        imm8     = {ins[19:16], ins[3:0]};
                        u.vfp_op = VFP_NOP;
                        u.sub_op = 4'd5;
                        u.imm32  = {imm8[7], ~imm8[6], {5{imm8[6]}}, imm8[5:0], 19'd0};
                    end else if (ins[19:16] == 4'b0000 && ins[7:6] == 2'b01) begin
                        u.vfp_op = VFP_MOV_S2S;
                    end else if (ins[19:16] == 4'b0000 && ins[7:6] == 2'b11) begin
                        u.vfp_op = VFP_NOP; u.sub_op = 4'd3; // VABS.F32
                    end else if (ins[19:16] == 4'b0001 && ins[7:6] == 2'b01) begin
                        u.vfp_op = VFP_NOP; u.sub_op = 4'd4; // VNEG.F32
                    end else if (ins[19:16] == 4'b0100 && ins[6]) begin
                        u.vfp_op = VFP_CMP_F32;              // VCMP / VCMPE Sd, Sm
                    end else if (ins[19:16] == 4'b0101 && ins[6]) begin
                        u.vfp_op = VFP_CMPZ_F32;             // VCMP / VCMPE Sd, #0.0
                    end else if (ins[19:16] == 4'b1000 && ins[6]) begin
                        u.vfp_op    = VFP_NOP;
                        u.sub_op    = 4'd1;                  // VCVT.F32.{S32,U32}
                        u.is_signed = ins[7];
                    end else if (ins[19:17] == 3'b110 && ins[6]) begin
                        u.vfp_op    = VFP_NOP;
                        u.sub_op    = 4'd2;                  // VCVT[R].{S32,U32}.F32
                        u.is_signed = ~ins[16];              // 1101 -> S32 (ins[16]=1 -> wait: eebd=1101 S32, eefc=1100 U32!)
                        u.imm_c     = ins[7];                // 1 = round-towards-zero (VCVT), 0 = RNE (VCVTR)
                    end else begin
                        u.illegal = 1'b1;
                    end
                    // Fix is_signed for VCVT.{S32,U32}.F32: 1101 -> ins[16]==1 is S32, 1100 -> ins[16]==0 is U32!
                    if (u.sub_op == 4'd2) u.is_signed = ins[16];
                end else begin
                    u.illegal = 1'b1;
                end
                return u;
            end
        end

        return u;
    endfunction

    // -------------------------------------------------------------------------
    // 4. Full Legv7Max A32 Post-Decode Layer
    // -------------------------------------------------------------------------
    function automatic leg_uop_t fixup_a32(input logic [31:0] ins, input leg_uop_t u_in);
        leg_uop_t u, n;
        u = u_in;

        n          = '0;
        n.valid    = 1'b1;
        n.is_32bit = 1'b1;
        n.pc       = u_in.pc;
        n.cond     = ins[31:28];
        n.uclass   = UOP_NOP;
        n.mem_size = 2'b10;
        n.mem_pre  = 1'b1;
        n.mem_add  = 1'b1;

        if (ins[31:28] == 4'hF) begin
            if ((ins & 32'hFD30_F000) == 32'hF410_F000 || (ins & 32'hFC30_F000) == 32'hF410_F000) begin
                // PLD / PLDW / PLI memory hints -> architectural NOP
                return n;
            end else if ((ins & 32'hFFFF_FF00) == 32'hF57F_F000) begin
                // CLREX (1), DSB (4), DMB (5), ISB (6) with any shareability option (ish/osh/sy)
                n.uclass = UOP_BARRIER;
                n.sub_op = ins[7:4];
                return n;
            end else if ((ins & 32'hFE5F_FFE0) == 32'hF84D_0500) begin
                // SRS (Store Return State)
                n.uclass  = UOP_MULTI_MEM;
                n.sub_op  = 4'b1000;
                n.mem_pre = ins[24];
                n.mem_add = ins[23];
                n.mem_wb  = ins[21];
                n.rn      = 4'd13;
                n.imm32   = {27'd0, ins[4:0]};
                return n;
            end else if ((ins & 32'hFE50_FFFF) == 32'hF810_0A00) begin
                // RFE (Return From Exception)
                n.uclass  = UOP_MULTI_MEM;
                n.sub_op  = 4'b1001;
                n.mem_pre = ins[24];
                n.mem_add = ins[23];
                n.mem_wb  = ins[21];
                n.rn      = ins[19:16];
                return n;
            end else if ((ins & 32'hFF10_0000) == 32'hF100_0000 || ins[27:25] == 3'b101) begin
                return u; // CPS or BLX #imm already decoded
            end else begin
                n.illegal     = 1'b1;
                n.quarantined = u.quarantined;
                return n;
            end
        end

        // Coprocessor & VFPv3-D16 space
        if (ins[27:25] == 3'b110 || ins[27:24] == 4'b1110 || ins[27:21] == 7'b1100_010) begin
            return decode_vfp_ext(ins, u, ins[31:28]);
        end

        // LDM / STM: preserve S-bit ('^' user-bank / exception return) in sub_op[1]
        if (ins[27:25] == 3'b100) begin
            u.sub_op[1] = ins[22];
            return u;
        end

        // A32 Hints: NOP (0), YIELD (1), WFE (2), WFI (3), SEV (4)
        if (ins[27:20] == 8'h32 && ins[19:16] == 4'h0) begin
            if (ins[7:0] == 8'h00) begin
                n.uclass = UOP_NOP;
            end else begin
                n.uclass = UOP_BARRIER;
                case (ins[7:0])
                    8'h02:   n.sub_op = 4'd8;  // WFE
                    8'h03:   n.sub_op = 4'd9;  // WFI
                    8'h04:   n.sub_op = 4'd10; // SEV
                    default: n.sub_op = 4'd0;
                endcase
            end
            return n;
        end

        // A32 LDREX / STREX / LDREXB / STREXB / LDREXH / STREXH
        if (ins[27:23] == 5'b00011 && ins[7:4] == 4'b1001 && ins[22:21] != 2'b01) begin
            n.uclass   = ins[20] ? UOP_LOAD : UOP_STORE;
            n.mem_excl = 1'b1;
            case (ins[22:21])
                2'b10:   n.mem_size = 2'b00; // Byte
                2'b11:   n.mem_size = 2'b01; // Halfword
                default: n.mem_size = 2'b10; // Word
            endcase
            n.rn       = ins[19:16];
            n.use_imm  = 1'b1;
            n.imm32    = 32'd0;
            n.rd       = ins[15:12];
            n.ra       = ins[3:0];
            n.rd_write = 1'b1;
            return n;
        end

        // A32 LDRD / STRD (cond 000 P U I W 0 Rn Rt imm4H 11 S 1 imm4L)
        if (ins[27:25] == 3'b000 && !ins[20] && ins[7:6] == 2'b11 && ins[4] == 1'b1 &&
            !(ins[24] == 1'b0 && ins[21] == 1'b1)) begin
            n.uclass   = UOP_DUAL_MEM;
            n.sub_op   = {3'd0, ~ins[5]}; // 1 = LDRD, 0 = STRD
            n.mem_pre  = ins[24];
            n.mem_add  = ins[23];
            n.mem_wb   = ins[21] | ~ins[24];
            n.rn       = ins[19:16];
            n.rd       = ins[15:12];
            n.ra       = ins[15:12] + 4'd1;
            n.rd_write = ~ins[5];
            if (ins[22]) begin
                n.use_imm = 1'b1;
                n.imm32   = {24'd0, ins[11:8], ins[3:0]};
            end else begin
                n.use_imm = 1'b0;
                n.rm      = ins[3:0];
            end
            return n;
        end

        // A32 MLS (cond 0000 0110 Rd Ra Rm 1001 Rn)
        if ((ins & 32'h0FF0_00F0) == 32'h0060_0090) begin
            n.uclass   = UOP_MUL;
            n.sub_op   = 4'd2;
            n.rd       = ins[19:16];
            n.ra       = ins[15:12];
            n.rm       = ins[11:8];
            n.rn       = ins[3:0];
            n.rd_write = 1'b1;
            return n;
        end

        // A32 UMULL / UMLAL / SMULL / SMLAL (cond 0000 1_U_A_S RdHi RdLo Rm 1001 Rn)
        if ((ins & 32'h0F80_00F0) == 32'h0080_0090) begin
            n.uclass    = UOP_MULL;
            n.is_signed = ins[22];
            n.sub_op    = {3'd0, ins[21]}; // 1 = UMLAL / SMLAL accumulate
            n.set_flags = ins[20];
            n.ra        = ins[19:16];      // RdHi
            n.rd        = ins[15:12];      // RdLo
            n.rm        = ins[11:8];
            n.rn        = ins[3:0];
            n.rd_write  = 1'b1;
            return n;
        end

        // A32 UXTB / SXTB / UXTH / SXTH / UXTAB / SXTAB / UXTAH / SXTAH (with ROR #0/8/16/24)
        if ((ins & 32'h0F80_03F0) == 32'h0680_0070 && ins[21] == 1'b1) begin
            n.uclass   = UOP_MISC;
            n.sub_op   = XMISC_EXT;
            n.rd       = ins[15:12];
            n.rm       = ins[3:0];
            n.rn       = (ins[19:16] == 4'hF) ? 4'd0 : ins[19:16];
            n.rd_write = 1'b1;
            n.sh_amt   = {ins[11:10], 3'b000};
            n.imm32    = {29'd0, (ins[19:16] != 4'hF), ~ins[22], ins[20]}; // {has_add_rn, is_signed, is_halfword}
            return n;
        end

        // A32 REV16 / REVSH / RBIT
        if ((ins & 32'h0FFF_0FF0) == 32'h06BF_0FB0 ||
            (ins & 32'h0FFF_0FF0) == 32'h06FF_0FB0 ||
            (ins & 32'h0FFF_0FF0) == 32'h06FF_0F30) begin
            n.uclass   = UOP_MISC;
            n.sub_op   = (!ins[22]) ? MISC_REV16 : (ins[7] ? MISC_REVSH : MISC_RBIT);
            n.rd       = ins[15:12];
            n.rm       = ins[3:0];
            n.rd_write = 1'b1;
            return n;
        end

        // A32 SSAT / USAT (cond 0110 1_U_1 sat_imm[4:0] Rd imm5 sh 01 Rn)
        if ((ins & 32'h0FA0_0030) == 32'h06A0_0010) begin
            n.uclass    = UOP_MISC;
            n.sub_op    = XMISC_SAT;
            n.is_signed = ~ins[22]; // 1 = SSAT, 0 = USAT
            n.rd        = ins[15:12];
            n.rm        = ins[3:0]; // source operand Rn placed on rm_val
            n.rd_write  = 1'b1;
            n.sh_type   = {ins[6], 1'b0}; // 00 = LSL, 10 = ASR
            n.sh_amt    = ins[11:7];
            n.imm32     = {27'd0, ins[20:16]}; // sat_imm (width-1 for SSAT, width for USAT)
            return n;
        end

        return u;
    endfunction

    // -------------------------------------------------------------------------
    // 5. Full Legv7Max T16/T32 Post-Decode Layer
    // -------------------------------------------------------------------------
    function automatic leg_uop_t fixup_t32(
        input logic [15:0] hw0,
        input logic [15:0] hw1,
        input leg_uop_t    u_in
    );
        leg_uop_t u, n;
        logic wide;
        u    = u_in;
        wide = (hw0[15:11] == 5'b11101) || (hw0[15:11] == 5'b11110) || (hw0[15:11] == 5'b11111);

        n          = '0;
        n.valid    = 1'b1;
        n.is_32bit = wide;
        n.pc       = u_in.pc;
        n.cond     = u_in.cond;
        n.uclass   = UOP_NOP;
        n.mem_size = 2'b10;
        n.mem_pre  = 1'b1;
        n.mem_add  = 1'b1;

        if (!wide) begin
            // T16 Hints: 1011 1111 hint[3:0] 0000 -> NOP(0), YIELD(1), WFE(2), WFI(3), SEV(4)
            if (hw0[15:8] == 8'hBF && hw0[3:0] == 4'h0) begin
                if (hw0[7:4] == 4'h0) begin
                    n.uclass = UOP_NOP;
                end else begin
                    n.uclass = UOP_BARRIER;
                    n.sub_op = hw0[7:4]; // 2=WFE, 3=WFI, 4=SEV
                end
                return n;
            end
            return u;
        end

        // T32 Coprocessor / VFPv3-D16 delegation ({4'hE, hw0[11:0], hw1})
        if ((hw0[15:11] == 5'b11101 && hw0[10] == 1'b1) ||
            (hw0[15:11] == 5'b11111 && hw0[10:9] == 2'b11)) begin
            return decode_vfp_ext({4'hE, hw0[11:0], hw1}, u, u_in.cond);
        end

        // T32 BLX #imm (Thumb -> A32 interworking branch-and-link)
        if (hw0[15:11] == 5'b11110 && hw1[15:14] == 2'b11 && hw1[12] == 1'b0) begin
            logic S, I1, I2;
            S  = hw0[10];
            I1 = ~(hw1[13] ^ S);
            I2 = ~(hw1[11] ^ S);
            if (hw1[0]) begin
                n.illegal = 1'b1;
            end else begin
                n.uclass      = UOP_BRANCH;
                n.branch_link = 1'b1;
                n.sub_op      = 4'd2; // T32 BLX #imm -> switch to A32!
                n.imm32       = {{7{S}}, S, I1, I2, hw0[9:0], hw1[10:1], 2'b00};
            end
            return n;
        end

        // T32.W Hints & CPS.W (0xF3AF 8xxx)
        if (hw0 == 16'hF3AF && hw1[15:14] == 2'b10 && hw1[12] == 1'b0) begin
            if (hw1[10:8] != 3'b000) begin
                n.uclass = UOP_SYS_PSR;
                n.sub_op = 4'd4; // CPS
                n.imm32  = {12'd0, hw1[10:8], 9'd0, hw1[6:5], 1'b0, hw1[4:0]};
            end else if (hw1[7:0] == 8'h00) begin
                n.uclass = UOP_NOP;
            end else begin
                n.uclass = UOP_BARRIER;
                case (hw1[7:0])
                    8'h02:   n.sub_op = 4'd8;  // WFE
                    8'h03:   n.sub_op = 4'd9;  // WFI
                    8'h04:   n.sub_op = 4'd10; // SEV
                    default: n.sub_op = 4'd0;
                endcase
            end
            return n;
        end

        // T32 MSR / MRS CPSR & SPSR (A/R profile encodings)
        if (hw0[15:5] == 11'b1111_0011_100 && hw1[15:14] == 2'b10 && hw1[12] == 1'b0 && hw1[7:0] == 8'h00) begin
            n.uclass = UOP_SYS_PSR;
            n.sub_op = {2'b00, hw0[4], 1'b1}; // MSR CPSR (01) / SPSR (11)
            n.rn     = hw0[3:0];
            n.sysm   = {4'd0, hw1[11:8]};
            return n;
        end
        if (hw0[15:5] == 11'b1111_0011_111 && hw0[3:0] == 4'hF && hw1[15:14] == 2'b10 && hw1[12] == 1'b0 && hw1[7:0] == 8'h00) begin
            n.uclass   = UOP_SYS_PSR;
            n.sub_op   = {2'b00, hw0[4], 1'b0}; // MRS CPSR (00) / SPSR (10)
            n.rd       = hw1[11:8];
            n.rd_write = 1'b1;
            return n;
        end

        // T32 Shifted-register RRX flag fix
        if (hw0[15:9] == 7'b1110_101 && u.uclass == UOP_ALU && hw1[5:4] == 2'b11 && {hw1[14:12], hw1[7:6]} == 5'd0) begin
            u.is_rrx = 1'b1;
            return u;
        end

        // T32 SRS / RFE (1110 100_00/11_0_WL Rn | 1100 0000 000 mode)
        if (hw0[15:9] == 7'b1110_100 && hw0[6] == 1'b0 && (hw0[8:7] == 2'b00 || hw0[8:7] == 2'b11) &&
            (hw0[4] ? (hw1 == 16'hC000) : (hw0[3:0] == 4'd13 && hw1[15:5] == 11'b1100_0000_000))) begin
            n.uclass  = UOP_MULTI_MEM;
            n.sub_op  = {3'b100, hw0[4]}; // 1000=SRS, 1001=RFE
            n.mem_pre = ~hw0[8];          // In Thumb SRS/RFE: 00=DB (pre=1,add=0), 11=IA (pre=0,add=1)!
            n.mem_add = hw0[7];
            n.mem_wb  = hw0[5];
            n.rn      = hw0[3:0];
            n.imm32   = {27'd0, hw1[4:0]};
            return n;
        end

        // T32 LDREXB / STREXB / LDREXH / STREXH (1110 1000 110 L Rn | Rt 1111 01 sz Rd)
        if (hw0[15:5] == 11'b1110_1000_110 && hw1[11:8] == 4'hF && hw1[7:6] == 2'b01 && hw1[5:4] != 2'b11 && hw1[5:4] != 2'b10) begin
            n.uclass   = hw0[4] ? UOP_LOAD : UOP_STORE;
            n.mem_excl = 1'b1;
            n.mem_size = hw1[5:4]; // 00=Byte, 01=Halfword
            n.rn       = hw0[3:0];
            n.use_imm  = 1'b1;
            n.imm32    = 32'd0;
            n.rd       = hw0[4] ? hw1[15:12] : hw1[3:0];
            n.ra       = hw1[15:12];
            n.rd_write = 1'b1;
            return n;
        end

        // T32 PLD / PLI (Rt == 4'hF in byte/halfword load encoding)
        if (hw0[15:9] == 7'b1111_100 && hw0[4] == 1'b1 && hw0[6:5] != 2'b10 && hw1[15:12] == 4'hF) begin
            n.uclass = UOP_NOP;
            return n;
        end

        // T32 UXTB / SXTB / UXTH / SXTH / UXTAB / SXTAB / UXTAH / SXTAH
        if (hw0[15:7] == 9'b1111_1010_0 && (hw0[6:4] inside {3'b000, 3'b001, 3'b100, 3'b101}) &&
            hw1[15:12] == 4'hF && hw1[7:6] == 2'b10) begin
            n.uclass   = UOP_MISC;
            n.sub_op   = XMISC_EXT;
            n.rd       = hw1[11:8];
            n.rm       = hw1[3:0];
            n.rn       = (hw0[3:0] == 4'hF) ? 4'd0 : hw0[3:0];
            n.rd_write = 1'b1;
            n.sh_amt   = {hw1[5:4], 3'b000};
            n.imm32    = {29'd0, (hw0[3:0] != 4'hF), ~hw0[4], ~hw0[6]};
            return n;
        end

        // T32 SSAT / USAT (1111 0011 0_U_sh_0 Rn | 0 imm3 Rd imm2 0 sat_imm[4:0])
        if (hw0[15:8] == 8'hF3 && (hw0[7:4] inside {4'h0, 4'h2, 4'h8, 4'hA}) && hw1[15] == 1'b0 && hw1[5] == 1'b0) begin
            n.uclass    = UOP_MISC;
            n.sub_op    = XMISC_SAT;
            n.is_signed = ~hw0[7]; // 1 = SSAT, 0 = USAT
            n.rd        = hw1[11:8];
            n.rm        = hw0[3:0];
            n.rd_write  = 1'b1;
            n.sh_type   = {hw0[5], 1'b0}; // 00 = LSL, 10 = ASR
            n.sh_amt    = {hw1[14:12], hw1[7:6]};
            n.imm32     = {27'd0, hw1[4:0]};
            return n;
        end

        return u;
    endfunction

    always_comb begin
        a32_uop0 = fixup_a32(ibus_rdata0, a32_raw0);
        a32_uop1 = fixup_a32(ibus_rdata1, a32_raw1);
        t32_uop0 = fixup_t32(t_hw0_s0, t_hw1_s0, t32_raw0);
        t32_uop1 = fixup_t32(t_hw0_s1, t_hw1_s1, t32_raw1);

        uop0 = cpsr_t ? t32_uop0 : a32_uop0;
        uop1 = SECOND_SLOT ? (cpsr_t ? t32_uop1 : a32_uop1) : '0;
    end

    // -------------------------------------------------------------------------
    // 6. Cortex-A7-Style Restricted Secondary Pipe Eligibility (slot1_eligible)
    // -------------------------------------------------------------------------
    always_comb begin
        slot1_eligible = 1'b0;
        if (uop1.valid && !uop1.illegal && !uop1.quarantined) begin
            case (uop1.uclass)
                UOP_NOP:
                    slot1_eligible = 1'b1;
                UOP_ALU:
                    slot1_eligible = !(uop1.rd_write && uop1.rd == 4'd15);
                UOP_MOVT:
                    slot1_eligible = (uop1.rd != 4'd15);
                UOP_BITFIELD:
                    slot1_eligible = (uop1.rd != 4'd15);
                UOP_MISC:
                    slot1_eligible = (uop1.rd != 4'd15) &&
                                     !(uop1.sub_op inside {MISC_QADD, MISC_QSUB, MISC_QDADD, MISC_QDSUB, XMISC_SAT});
                UOP_BRANCH:
                    slot1_eligible = 1'b1; // B, B<cond>, BL, BLX #imm, CBZ, CBNZ -> Dedicated Branch Pipe!
                UOP_LOAD,
                UOP_STORE:
                    slot1_eligible = !uop1.mem_excl &&
                                     !(uop1.rd_write && uop1.rd == 4'd15) &&
                                     !(uop1.mem_wb && uop1.rn == 4'd15);
                UOP_VFP:
                    slot1_eligible = ALLOW_VFP &&
                                     (uop1.sub_op <= 4'd8) &&
                                     !(uop1.vfp_op inside {VFP_LDR_32, VFP_STR_32, VFP_MRS}) &&
                                     !(uop1.rd_write && uop1.rd == 4'd15);
                default:
                    slot1_eligible = 1'b0;
            endcase
        end
    end

endmodule
