`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// legv7_vfp_unit.sv
// Clean-Room Synthesizable IEEE-754 Single-Precision (FP32) VFPv3-D16 Unit
// Legal Basis: US6282634B1 & US6360189B1 (Expired 2018-05-27).
// Quarantines single-pass fused VFMA (US9696964B2 active until 2035-08-27);
// implements classic non-fused VADD.F32, VSUB.F32, VMUL.F32, VMLA.F32,
// VMLS.F32, and VCMP.F32.
////////////////////////////////////////////////////////////////////////////////

package legv7_fp_ops;
    // Synthesizable IEEE-754 FP32 Multiply (Round-to-Nearest-Even / Truncate normal path)
    function automatic logic [31:0] fp32_mul(input logic [31:0] a, input logic [31:0] b);
        logic        sa, sb, sr;
        logic [7:0]  ea, eb;
        logic [23:0] ma, mb;
        logic [47:0] prod;
        logic signed [9:0] er;
        logic [22:0] mr;
        sa = a[31]; sb = b[31]; sr = sa ^ sb;
        ea = a[30:23]; eb = b[30:23];
        if (ea == 8'd0 || eb == 8'd0)
            return {sr, 31'd0};
        if (ea == 8'hFF || eb == 8'hFF)
            return {sr, 8'hFF, 23'd0};
        ma = {1'b1, a[22:0]};
        mb = {1'b1, b[22:0]};
        prod = ma * mb;
        if (prod[47]) begin
            er = $signed({2'b00, ea}) + $signed({2'b00, eb}) - 10'sd126;
            mr = prod[46:24] + {22'd0, (prod[23] & (prod[24] | (|prod[22:0])))};
        end else begin
            er = $signed({2'b00, ea}) + $signed({2'b00, eb}) - 10'sd127;
            mr = prod[45:23] + {22'd0, (prod[22] & (prod[23] | (|prod[21:0])))};
        end
        if (er >= 10'sd255) return {sr, 8'hFF, 23'd0};
        if (er <= 10'sd0)   return {sr, 31'd0};
        return {sr, er[7:0], mr};
    endfunction

    // Synthesizable IEEE-754 FP32 Add/Sub
    function automatic logic [31:0] fp32_add(input logic [31:0] a, input logic [31:0] b, input logic sub);
        logic        sa, sb, s_big, s_sml, sr;
        logic [7:0]  ea, eb, e_big, e_sml, ediff;
        logic [26:0] m_big, m_sml;
        logic [27:0] m_sum;
        logic signed [9:0] er;
        logic [4:0]  lzc;
        logic [31:0] b_eff;

        b_eff = {b[31] ^ sub, b[30:0]};
        sa = a[31]; sb = b_eff[31];
        ea = a[30:23]; eb = b_eff[30:23];

        if (ea == 8'd0 && a[22:0] == 23'd0) return b_eff;
        if (eb == 8'd0 && b_eff[22:0] == 23'd0) return a;

        if ({ea, a[22:0]} >= {eb, b_eff[22:0]}) begin
            s_big = sa; e_big = ea; m_big = {1'b1, a[22:0], 3'b000};
            s_sml = sb; e_sml = eb; m_sml = (eb == 8'd0) ? 27'd0 : {1'b1, b_eff[22:0], 3'b000};
        end else begin
            s_big = sb; e_big = eb; m_big = {1'b1, b_eff[22:0], 3'b000};
            s_sml = sa; e_sml = ea; m_sml = (ea == 8'd0) ? 27'd0 : {1'b1, a[22:0], 3'b000};
        end

        ediff = e_big - e_sml;
        if (ediff >= 8'd27)
            m_sml = 27'd0;
        else
            m_sml = m_sml >> ediff;

        sr = s_big;
        er = $signed({2'b00, e_big});

        if (s_big == s_sml) begin
            m_sum = {1'b0, m_big} + {1'b0, m_sml};
            if (m_sum[27]) begin
                m_sum = m_sum >> 1;
                er    = er + 10'sd1;
            end
        end else begin
            m_sum = {1'b0, m_big} - {1'b0, m_sml};
            if (m_sum == 28'd0)
                return 32'h0000_0000;
            lzc = 5'd0;
            for (int i = 0; i <= 26; i++) begin
                if (m_sum[i])
                    lzc = 5'd26 - i[4:0];
            end
            m_sum = m_sum << lzc;
            er    = er - $signed({5'd0, lzc});
        end

        if (er >= 10'sd255) return {sr, 8'hFF, 23'd0};
        if (er <= 10'sd0)   return {sr, 31'd0};
        return {sr, er[7:0], m_sum[25:3]};
    endfunction

    // IEEE-754 VCMP.F32 -> ARM FPSCR NZCV ({N, Z, C, V})
    // Equal: NZCV = 0110; Less Than: NZCV = 1000; Greater Than: NZCV = 0010; Unordered: 0011
    function automatic logic [3:0] fp32_cmp(input logic [31:0] a, input logic [31:0] b);
        logic a_zero, b_zero, a_nan, b_nan;
        a_nan  = (a[30:23] == 8'hFF) && (a[22:0] != 23'd0);
        b_nan  = (b[30:23] == 8'hFF) && (b[22:0] != 23'd0);
        if (a_nan || b_nan) return 4'b0011;
        a_zero = (a[30:0] == 31'd0);
        b_zero = (b[30:0] == 31'd0);
        if ((a_zero && b_zero) || (a == b)) return 4'b0110;
        if (a[31] != b[31])
            return a[31] ? 4'b1000 : 4'b0010;
        if (!a[31])
            return (a[30:0] < b[30:0]) ? 4'b1000 : 4'b0010;
        else
            return (a[30:0] > b[30:0]) ? 4'b1000 : 4'b0010;
    endfunction

endpackage

module legv7_vfp_unit
    import legv7_pkg::*;
(
    input  vfp_op_e     op,
    input  logic [31:0] vd_in, // Existing Vd for VMLA/VMLS/VCMP
    input  logic [31:0] vn_in,
    input  logic [31:0] vm_in,
    input  logic [3:0]  fpscr_nzcv_in,
    output logic [31:0] res_f32,
    output logic [3:0]  fpscr_nzcv_out
);

    import legv7_fp_ops::*;
    logic [31:0] prod_tmp;
    always_comb begin
        res_f32        = vd_in;
        fpscr_nzcv_out = fpscr_nzcv_in;
        prod_tmp       = fp32_mul(vn_in, vm_in);

        case (op)
            VFP_ADD_F32:  res_f32 = fp32_add(vn_in, vm_in, 1'b0);
            VFP_SUB_F32:  res_f32 = fp32_add(vn_in, vm_in, 1'b1);
            VFP_MUL_F32:  res_f32 = prod_tmp;
            VFP_MLA_F32:  res_f32 = fp32_add(vd_in, prod_tmp, 1'b0); // Non-fused MAC (US6360189B1 exp 2018)
            VFP_MLS_F32:  res_f32 = fp32_add(vd_in, prod_tmp, 1'b1);
            VFP_MOV_S2S:  res_f32 = vm_in;
            VFP_CMP_F32:  fpscr_nzcv_out = fp32_cmp(vd_in, vm_in);
            VFP_CMPZ_F32: fpscr_nzcv_out = fp32_cmp(vd_in, 32'h0000_0000);
            default: ;
        endcase
    end

endmodule
