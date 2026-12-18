`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_alu_shifter.sv
// Clean-Room Barrel Shifter + Flag-Generating Integer/DSP/Bitfield/Mul/Div Unit
////////////////////////////////////////////////////////////////////////////////

module legv7_alu_shifter
    import legv7_pkg::*;
#(
    parameter bit ENABLE_MUL  = 1'b1,
    parameter bit ENABLE_DIV  = 1'b1,
    parameter bit ENABLE_QALU = 1'b1
)(
    input  leg_uop_t    uop,
    input  logic [31:0] rn_val,
    input  logic [31:0] rm_val,
    input  logic [31:0] ra_val,
    input  logic [3:0]  nzcv_in,
    input  logic        q_in,
    output logic [31:0] res_out,
    output logic [31:0] res_hi_out,
    output logic [3:0]  nzcv_out,
    output logic        q_out
);

    logic cin;
    assign cin = nzcv_in[1];

    // 1. Barrel Shifter (supports immediate shift, register shift, and RRX)
    logic [7:0]  eff_sh;
    logic [31:0] sh_val;
    logic        sh_cout;

    always_comb begin
        sh_val  = rm_val;
        sh_cout = cin;
        eff_sh  = uop.sh_by_reg ? ra_val[7:0] : {3'd0, uop.sh_amt};

        if (uop.use_imm) begin
            sh_val  = uop.imm32;
            sh_cout = uop.imm_c_valid ? uop.imm_c : cin;
        end else if (uop.is_rrx) begin
            sh_val  = {cin, rm_val[31:1]};
            sh_cout = rm_val[0];
        end else if (uop.sh_by_reg) begin
            if (eff_sh == 8'd0) begin
                sh_val  = rm_val;
                sh_cout = cin;
            end else begin
                case (uop.sh_type)
                    2'b00: begin // LSL by reg
                        if (eff_sh < 8'd32) begin
                            sh_val  = rm_val << eff_sh[4:0];
                            sh_cout = rm_val[6'd32 - eff_sh[5:0]];
                        end else if (eff_sh == 8'd32) begin
                            sh_val  = 32'd0;
                            sh_cout = rm_val[0];
                        end else begin
                            sh_val  = 32'd0;
                            sh_cout = 1'b0;
                        end
                    end
                    2'b01: begin // LSR by reg
                        if (eff_sh < 8'd32) begin
                            sh_val  = rm_val >> eff_sh[4:0];
                            sh_cout = rm_val[eff_sh[4:0] - 5'd1];
                        end else if (eff_sh == 8'd32) begin
                            sh_val  = 32'd0;
                            sh_cout = rm_val[31];
                        end else begin
                            sh_val  = 32'd0;
                            sh_cout = 1'b0;
                        end
                    end
                    2'b10: begin // ASR by reg
                        if (eff_sh < 8'd32) begin
                            sh_val  = $unsigned($signed(rm_val) >>> eff_sh[4:0]);
                            sh_cout = rm_val[eff_sh[4:0] - 5'd1];
                        end else begin
                            sh_val  = {32{rm_val[31]}};
                            sh_cout = rm_val[31];
                        end
                    end
                    2'b11: begin // ROR by reg
                        if (eff_sh[4:0] == 5'd0) begin
                            sh_val  = rm_val;
                            sh_cout = rm_val[31];
                        end else begin
                            sh_val  = (rm_val >> eff_sh[4:0]) | (rm_val << (6'd32 - {1'b0, eff_sh[4:0]}));
                            sh_cout = sh_val[31];
                        end
                    end
                endcase
            end
        end else begin
            // Immediate shift
            case (uop.sh_type)
                2'b00: begin // LSL #imm5
                    if (uop.sh_amt == 5'd0) begin
                        sh_val  = rm_val;
                        sh_cout = cin;
                    end else begin
                        sh_val  = rm_val << uop.sh_amt;
                        sh_cout = rm_val[6'd32 - {1'b0, uop.sh_amt}];
                    end
                end
                2'b01: begin // LSR #imm5 (0 encodes 32 in A32/T32 when sh_type=LSR)
                    if (uop.sh_amt == 5'd0) begin
                        sh_val  = 32'd0;
                        sh_cout = rm_val[31];
                    end else begin
                        sh_val  = rm_val >> uop.sh_amt;
                        sh_cout = rm_val[uop.sh_amt - 5'd1];
                    end
                end
                2'b10: begin // ASR #imm5 (0 encodes 32)
                    if (uop.sh_amt == 5'd0) begin
                        sh_val  = {32{rm_val[31]}};
                        sh_cout = rm_val[31];
                    end else begin
                        sh_val  = $unsigned($signed(rm_val) >>> uop.sh_amt);
                        sh_cout = rm_val[uop.sh_amt - 5'd1];
                    end
                end
                2'b11: begin // ROR #imm5 (0 encodes RRX)
                    if (uop.sh_amt == 5'd0) begin
                        sh_val  = {cin, rm_val[31:1]};
                        sh_cout = rm_val[0];
                    end else begin
                        sh_val  = (rm_val >> uop.sh_amt) | (rm_val << (6'd32 - {1'b0, uop.sh_amt}));
                        sh_cout = sh_val[31];
                    end
                end
            endcase
        end
    end

    // Helper: 32-bit saturating signed add/sub
    function automatic logic [32:0] sat_add32(input logic [31:0] a, input logic [31:0] b);
        logic signed [32:0] s;
        s = $signed({a[31], a}) + $signed({b[31], b});
        if (s > 33'sd2147483647)  return {1'b1, 32'h7FFFFFFF};
        if (s < -33'sd2147483648) return {1'b1, 32'h80000000};
        return {1'b0, s[31:0]};
    endfunction

    function automatic logic [32:0] sat_sub32(input logic [31:0] a, input logic [31:0] b);
        logic signed [32:0] s;
        s = $signed({a[31], a}) - $signed({b[31], b});
        if (s > 33'sd2147483647)  return {1'b1, 32'h7FFFFFFF};
        if (s < -33'sd2147483648) return {1'b1, 32'h80000000};
        return {1'b0, s[31:0]};
    endfunction

    // Shared 33x33 -> 66-bit signed multiplier (covers MUL/MLA/MLS, UMULL/UMLAL, and SMULL/SMLAL in 4 DSP48s)
    // Reuse the integer multiplier for signed top/bottom halfwords.
    wire half_mul = uop.uclass==UOP_MUL && (uop.sub_op==3 || uop.sub_op==4);
    wire [15:0] half_a = uop.imm32[0] ? rn_val[31:16] : rn_val[15:0];
    wire [15:0] half_b = uop.imm32[1] ? rm_val[31:16] : rm_val[15:0];
    wire [31:0] mul_a = half_mul ? {{16{half_a[15]}},half_a} : rn_val;
    wire [31:0] mul_b = half_mul ? {{16{half_b[15]}},half_b} : rm_val;
    logic               mul_signed_ext;
    logic signed [32:0] mul_a_s33, mul_b_s33;
    logic signed [65:0] mul_p_s66;

    assign mul_signed_ext = ENABLE_MUL && (uop.uclass == UOP_MULL) && uop.is_signed;
    assign mul_a_s33      = $signed({mul_signed_ext & mul_a[31], mul_a});
    assign mul_b_s33      = $signed({mul_signed_ext & mul_b[31], mul_b});
    assign mul_p_s66      = ENABLE_MUL ? (mul_a_s33 * mul_b_s33) : 66'sd0;

    // 2. Main Combinational Execution
    logic [32:0] add_tmp;
    logic [31:0] op_a, op_b;
    logic        op_cin, arith_op;
    logic        N, Z, C, V;
    logic [63:0] mul64;
    logic [31:0] bf_mask;
    logic [4:0]  lsb, width;
    logic [32:0] sat1, sat2;

    always_comb begin
        res_out    = 32'd0;
        res_hi_out = 32'd0;
        {N, Z, C, V} = nzcv_in;
        q_out      = q_in;

        op_a     = rn_val;
        op_b     = sh_val;
        op_cin   = 1'b0;
        arith_op = 1'b0;
        add_tmp  = 33'd0;
        mul64    = 64'd0;
        bf_mask  = 32'd0;
        lsb      = uop.imm32[4:0];
        width    = uop.imm32[12:8];
        sat1     = 33'd0;
        sat2     = 33'd0;

        case (uop.uclass)
            UOP_ALU: begin
                case (uop.alu_op)
                    ALU_AND, ALU_TST: res_out = rn_val & sh_val;
                    ALU_EOR, ALU_TEQ: res_out = rn_val ^ sh_val;
                    ALU_ORR:          res_out = rn_val | (uop.sub_op[3] ? ~sh_val : sh_val); // sub_op[3] = T32 ORN
                    ALU_MOV:          res_out = sh_val;
                    ALU_BIC:          res_out = rn_val & ~sh_val;
                    ALU_MVN:          res_out = ~sh_val;
                    ALU_ADD, ALU_CMN: begin
                        arith_op = 1'b1; op_a = rn_val; op_b = sh_val; op_cin = 1'b0;
                    end
                    ALU_ADC: begin
                        arith_op = 1'b1; op_a = rn_val; op_b = sh_val; op_cin = cin;
                    end
                    ALU_SUB, ALU_CMP: begin
                        arith_op = 1'b1; op_a = rn_val; op_b = ~sh_val; op_cin = 1'b1;
                    end
                    ALU_SBC: begin
                        arith_op = 1'b1; op_a = rn_val; op_b = ~sh_val; op_cin = cin;
                    end
                    ALU_RSB: begin
                        arith_op = 1'b1; op_a = sh_val; op_b = ~rn_val; op_cin = 1'b1;
                    end
                    ALU_RSC: begin
                        arith_op = 1'b1; op_a = sh_val; op_b = ~rn_val; op_cin = cin;
                    end
                    default: res_out = sh_val;
                endcase

                if (arith_op) begin
                    add_tmp = {1'b0, op_a} + {1'b0, op_b} + {32'd0, op_cin};
                    res_out = add_tmp[31:0];
                end

                if (uop.set_flags) begin
                    N = res_out[31];
                    Z = (res_out == 32'd0);
                    if (arith_op) begin
                        C = add_tmp[32];
                        V = (op_a[31] == op_b[31]) && (res_out[31] != op_a[31]);
                    end else begin
                        C = sh_cout;
                        V = nzcv_in[0];
                    end
                end
            end

            UOP_MOVT: begin
                res_out = {uop.imm32[15:0], rn_val[15:0]};
            end

            UOP_MUL: begin
                if (ENABLE_MUL) begin
                    logic [31:0] product;
                    product = mul_p_s66[31:0];
                    case (uop.sub_op)
                        1: res_out = product + ra_val;
                        2: res_out = ra_val - product;
                        4: begin // SMLAxy wraps and sets sticky Q on signed overflow.
                            res_out = product + ra_val;
                            if (product[31]==ra_val[31] && product[31]!=res_out[31])
                                q_out = 1'b1;
                        end
                        default: res_out = product;
                    endcase
                    if (uop.set_flags) begin
                        N = res_out[31];
                        Z = (res_out == 32'd0);
                    end
                end
            end

            UOP_MULL: begin
                if (ENABLE_MUL) begin
                    mul64      = mul_p_s66[63:0];
                    res_out    = mul64[31:0];
                    res_hi_out = mul64[63:32];
                    if (uop.set_flags) begin
                        N = mul64[63];
                        Z = (mul64 == 64'd0);
                    end
                end
            end

            UOP_DIV: begin
                if (ENABLE_DIV) begin
                    // Unified single 32-bit unsigned magnitude divider for both SDIV and UDIV!
                    logic        neg_a, neg_b, neg_q;
                    logic [31:0] abs_a, abs_b, abs_q;
                    neg_a = uop.is_signed & rn_val[31];
                    neg_b = uop.is_signed & rm_val[31];
                    neg_q = neg_a ^ neg_b;
                    abs_a = neg_a ? (~rn_val + 32'd1) : rn_val;
                    abs_b = neg_b ? (~rm_val + 32'd1) : rm_val;
                    if (rm_val == 32'd0) begin
                        res_out = 32'd0;
                    end else if (uop.is_signed && rn_val == 32'h80000000 && rm_val == 32'hFFFFFFFF) begin
                        res_out = 32'h80000000;
                    end else begin
                        abs_q   = abs_a / abs_b;
                        res_out = neg_q ? (~abs_q + 32'd1) : abs_q;
                    end
                end
            end

            UOP_BITFIELD: begin
                // lsb = imm32[4:0], width_m1 = imm32[12:8]
                bf_mask = (32'hFFFFFFFF >> (5'd31 - width));
                case (uop.sub_op)
                    BF_BFI: begin
                        res_out = (ra_val & ~(bf_mask << lsb)) | ((rn_val & bf_mask) << lsb);
                    end
                    BF_BFC: begin
                        res_out = ra_val & ~(bf_mask << lsb);
                    end
                    BF_UBFX: begin
                        res_out = (rn_val >> lsb) & bf_mask;
                    end
                    BF_SBFX: begin
                        res_out = (rn_val >> lsb) & bf_mask;
                        if (res_out[width])
                            res_out = res_out | ~bf_mask;
                    end
                    default: res_out = rn_val;
                endcase
            end

            UOP_MISC: begin
                case (uop.sub_op)
                    MISC_CLZ: begin
                        res_out = 32'd32;
                        for (int i = 0; i < 32; i++) begin
                            if (rm_val[i])
                                res_out = 32'd31 - i;
                        end
                    end
                    MISC_REV:  res_out = {rm_val[7:0], rm_val[15:8], rm_val[23:16], rm_val[31:24]};
                    MISC_REV16:res_out = {rm_val[23:16], rm_val[31:24], rm_val[7:0], rm_val[15:8]};
                    MISC_REVSH:res_out = {{16{rm_val[7]}}, rm_val[7:0], rm_val[15:8]};
                    MISC_RBIT: for (int i = 0; i < 32; i++) res_out[i] = rm_val[31-i];
                    // Extends: sh_amt carries the ROR #0/8/16/24 rotation of Rm
                    MISC_UXTB: begin logic [63:0] rr; rr = {rm_val, rm_val} >> uop.sh_amt; res_out = {24'd0, rr[7:0]}; end
                    MISC_SXTB: begin logic [63:0] rr; rr = {rm_val, rm_val} >> uop.sh_amt; res_out = {{24{rr[7]}}, rr[7:0]}; end
                    MISC_UXTH: begin logic [63:0] rr; rr = {rm_val, rm_val} >> uop.sh_amt; res_out = {16'd0, rr[15:0]}; end
                    MISC_SXTH: begin logic [63:0] rr; rr = {rm_val, rm_val} >> uop.sh_amt; res_out = {{16{rr[15]}}, rr[15:0]}; end
                    MISC_QADD: if (ENABLE_QALU) begin
                        sat1    = sat_add32(rm_val, rn_val);
                        res_out = sat1[31:0];
                        q_out   = q_in | sat1[32];
                    end
                    MISC_QSUB: if (ENABLE_QALU) begin
                        sat1    = sat_sub32(rm_val, rn_val);
                        res_out = sat1[31:0];
                        q_out   = q_in | sat1[32];
                    end
                    MISC_QDADD: if (ENABLE_QALU) begin
                        sat1    = sat_add32(rn_val, rn_val);
                        sat2    = sat_add32(rm_val, sat1[31:0]);
                        res_out = sat2[31:0];
                        q_out   = q_in | sat1[32] | sat2[32];
                    end
                    MISC_QDSUB: if (ENABLE_QALU) begin
                        sat1    = sat_add32(rn_val, rn_val);
                        sat2    = sat_sub32(rm_val, sat1[31:0]);
                        res_out = sat2[31:0];
                        q_out   = q_in | sat1[32] | sat2[32];
                    end
                    default: res_out = rm_val;
                endcase
            end

            default: begin
                res_out = 32'd0;
            end
        endcase

        nzcv_out = {N, Z, C, V};
    end

endmodule
