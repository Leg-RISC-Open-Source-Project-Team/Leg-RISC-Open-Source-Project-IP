`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0 (ARM11 MPCore-Class) (Leg v6 / Legv6SMP)
// Module:  leg11_a32_decoder
// Clean-Room Leg v6 + Leg v7 Backward-Compatible A32 Instruction Decoder
// Supports -mcpu=arm11mpcore and -mcpu=cortex-a9 A32 integer, media, sync,
// CP15 barriers/MMU, VFP11/VFPv3 FP32, and LDM ^ exception return.
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_a32_decoder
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

    leg_uop_t base_uop;
    legv7_a32_decoder #(
        .PATENT_EPOCH (PATENT_EPOCH),
        .ALLOW_HW_DIV (ALLOW_HW_DIV),
        .ALLOW_VFP    (ALLOW_VFP)
    ) u_base_a32 (
        .instr (instr),
        .pc    (pc),
        .cin   (cin),
        .uop   (base_uop)
    );

    always_comb begin
        uop = base_uop;

        if (instr[31:28] != 4'hF) begin
            // Preserve LDM S-bit (instr[22], '^' user-bank/exception-return) in sub_op[1]
            if (instr[27:25] == 3'b100) begin
                uop.sub_op[1] = instr[22];
            end
            // Distinguish A32 NOP / YIELD / WFE (2) / WFI (3) / SEV (4)
            else if (instr[27:20] == 8'h32 && instr[19:16] == 4'h0) begin
                if (instr[7:0] == 8'h00) begin
                    uop.uclass = UOP_NOP;
                end else begin
                    uop.uclass = UOP_BARRIER;
                    case (instr[7:0])
                        8'h02:   uop.sub_op = 4'd8; // WFE
                        8'h03:   uop.sub_op = 4'd9; // WFI
                        8'h04:   uop.sub_op = 4'd10;// SEV
                        default: uop.sub_op = 4'd0;
                    endcase
                end
            end
            // Full ARMv6 / Leg v6 Byte/Halfword Extend & Reverse (UXTB/SXTB/UXTH/SXTH/REV16/REVSH)
            else if (instr[27:25] == 3'b011 && instr[4] == 1'b1) begin
                if ((instr & 32'h0FFF0FF0) == 32'h06BF0FB0) begin
                    uop.illegal  = 1'b0;
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_REV16;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FFF0FF0) == 32'h06FF0FB0) begin
                    uop.illegal  = 1'b0;
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = MISC_REVSH;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FBF03F0) == 32'h06AF0070 && instr[19:16] == 4'hF) begin
                    // UXTB / SXTB with optional ROR #8/#16/#24
                    uop.illegal  = 1'b0;
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = instr[22] ? MISC_UXTB : MISC_SXTB;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.sh_amt   = {instr[11:10], 3'b000};
                    uop.rd_write = 1'b1;
                end else if ((instr & 32'h0FBF03F0) == 32'h06BF0070 && instr[19:16] == 4'hF) begin
                    // UXTH / SXTH with optional ROR #8/#16/#24
                    uop.illegal  = 1'b0;
                    uop.uclass   = UOP_MISC;
                    uop.sub_op   = instr[22] ? MISC_UXTH : MISC_SXTH;
                    uop.rd       = instr[15:12];
                    uop.rm       = instr[3:0];
                    uop.sh_amt   = {instr[11:10], 3'b000};
                    uop.rd_write = 1'b1;
                end
            end
            // A32 LDRD / STRD (cond 000 P U I W 0 Rn Rt imm4H 11 S 1 imm4L, S=0->LDRD, S=1->STRD)
            else if (instr[27:25] == 3'b000 && !instr[20] && instr[7] && instr[4] && instr[6]) begin
                uop.illegal  = 1'b0;
                uop.uclass   = UOP_DUAL_MEM;
                uop.mem_pre  = instr[24];
                uop.mem_add  = instr[23];
                uop.mem_wb   = instr[21] | ~instr[24];
                uop.sub_op   = {3'd0, ~instr[5]}; // 1 = LDRD, 0 = STRD
                uop.rn       = instr[19:16];
                uop.rd       = instr[15:12];
                uop.ra       = instr[15:12] | 4'd1;
                uop.use_imm  = instr[22];
                uop.imm32    = {24'd0, instr[11:8], instr[3:0]};
                uop.rm       = instr[3:0];
            end
            // VFP VCVT.F32.S32 / VCVT.F32.U32 (cond 1110 1 D 11 1000 Vd 1010 op 1 M 0 Vm)
            else if (instr[27:23] == 5'b11101 && instr[21:16] == 6'b111000 &&
                     instr[11:8] == 4'hA && instr[6] && !instr[4] && ALLOW_VFP) begin
                uop.illegal   = 1'b0;
                uop.uclass    = UOP_VFP;
                uop.vfp_op    = VFP_NOP;
                uop.sub_op    = 4'd1; // VCVT.F32.{S32,U32}
                uop.is_signed = instr[7];
                uop.vfp_vd    = {instr[15:12], instr[22]};
                uop.vfp_vm    = {instr[3:0],   instr[5]};
            end
            // VFP FPEXC / FPSCR system transfers (FMXR / FMRX) treated cleanly
            else if (instr[27:24] == 4'b1110 && instr[11:8] == 4'hA && instr[4] && ALLOW_VFP) begin
                if (instr[23:21] == 3'b111 && instr[19:16] != 4'b0001) begin
                    uop.illegal = 1'b0;
                    uop.uclass  = UOP_NOP;
                end
            end
        end
    end

endmodule

// Backward-compatible module alias
module leg11_a32_decoder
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
    radix_max0_a32_decoder #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .ALLOW_HW_DIV(ALLOW_HW_DIV),
        .ALLOW_VFP   (ALLOW_VFP)
    ) u_impl (.*);
endmodule
