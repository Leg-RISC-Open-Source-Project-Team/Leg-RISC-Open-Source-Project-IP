`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Radix-Max0Performance (Legv7Max)
// Module:  radix_max0_perf_vfp
// Clean-Room Synthesizable IEEE-754 Single-Precision (FP32) VFPv3-D16 Unit
// with Round-to-Nearest-Even (RNE), Subnormal Support, NaN/Inf Handling,
// Exact Sticky Exception Flags (IOC/DZC/OFC/UFC/IXC), and
// VADD/VSUB/VMUL/VMLA/VMLS/VNMUL/VNMLA/VNMLS/VABS/VNEG/VMOV/VCMP/VCVT.
// Strictly quarantines post-2026 single-pass fused VFMA (PATENT_EPOCH = 2026).
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_max0_perf_vfp
    import legv7_pkg::*;
(
    input  vfp_op_e     op,
    input  logic [3:0]  ext_op,        // 0=std, 1=VCVT.F32.{S32,U32}, 2=VCVT.{S32,U32}.F32, 3=VABS, 4=VNEG, 5=VMOV_IMM, 6=VNMUL, 7=VNMLA, 8=VNMLS
    input  logic        is_signed,
    input  logic        cvt_rz,        // 1 = VCVT (round towards zero), 0 = VCVTR (RNE)
    input  logic        cmp_quiet_exc, // 1 = VCMPE (all NaNs raise IOC), 0 = VCMP (only SNaN raises IOC)
    input  logic [31:0] imm32,         // expanded FP32 immediate for VMOV.F32 #imm8
    input  logic [31:0] vd_in,
    input  logic [31:0] vn_in,
    input  logic [31:0] vm_in,
    input  logic [3:0]  fpscr_nzcv_in,
    output logic [31:0] res_f32,
    output logic [3:0]  fpscr_nzcv_out,
    output logic [4:0]  fpscr_exc_out  // {IXC, UFC, OFC, DZC, IOC}
);

    function automatic logic fp32_is_nan(input logic [31:0] x);
        return (x[30:23] == 8'hFF) && (x[22:0] != 23'd0);
    endfunction

    function automatic logic fp32_is_snan(input logic [31:0] x);
        return (x[30:23] == 8'hFF) && !x[22] && (x[21:0] != 22'd0);
    endfunction

    function automatic logic fp32_is_inf(input logic [31:0] x);
        return (x[30:23] == 8'hFF) && (x[22:0] == 23'd0);
    endfunction

    function automatic logic fp32_is_zero(input logic [31:0] x);
        return (x[30:0] == 31'd0);
    endfunction

    function automatic logic [31:0] fp32_qnan(input logic [31:0] a, input logic [31:0] b);
        if (fp32_is_snan(a)) return {a[31:23], 1'b1, a[21:0]};
        if (fp32_is_snan(b)) return {b[31:23], 1'b1, b[21:0]};
        if (fp32_is_nan(a))  return a;
        if (fp32_is_nan(b))  return b;
        return 32'h7FC0_0000;
    endfunction

    // Leading-zero counters (priority encoders). Replace the former 26/23-iteration
    // serial normalisation loops: one priority encode + one barrel shift per use.
    function automatic logic [4:0] clz27(input logic [26:0] x);
        logic [4:0] n;
        logic       found;
        n = 5'd27;
        found = 1'b0;
        for (int i = 26; i >= 0; i--) begin
            if (!found && x[i]) begin
                n     = 5'(26 - i);
                found = 1'b1;
            end
        end
        return n;
    endfunction

    function automatic logic [4:0] clz24(input logic [23:0] x);
        logic [4:0] n;
        logic       found;
        n = 5'd24;
        found = 1'b0;
        for (int i = 23; i >= 0; i--) begin
            if (!found && x[i]) begin
                n     = 5'(23 - i);
                found = 1'b1;
            end
        end
        return n;
    endfunction

    // Returns {exc[4:0], fp32[31:0]} where exc = {IXC, UFC, OFC, DZC, IOC}
    function automatic logic [36:0] fp32_pack_rne(
        input logic              sgn,
        input logic signed [9:0] exp_in,
        input logic [26:0]       m27_in
    );
        logic signed [9:0] er;
        logic [26:0]       m;
        logic              g, r, s, inexact, rnd_up, tiny, ofc, ufc, ixc;
        logic [24:0]       m_rnd;
        int                sh, lzc, nsh;

        if (m27_in == 27'd0)
            return {5'd0, sgn, 31'd0};

        er = exp_in;
        m  = m27_in;

        // Normalise: shift left by min(leading zeros, er-1) when er > 1 (identical to the old loop)
        if (er > 10'sd1) begin
            lzc = int'(clz27(m));
            nsh = (lzc < (int'(er) - 1)) ? lzc : (int'(er) - 1);
            m   = m << nsh;
            er  = er - 10'(nsh);
        end

        tiny = (er <= 10'sd0) || (er == 10'sd1 && !m[26]);

        if (er <= 10'sd0) begin
            sh = int'(10'sd1 - er);
            if (sh >= 27) begin
                m = {26'd0, |m};
            end else begin
                logic sticky;
                sticky = 1'b0;
                for (int b = 0; b < 27; b++) begin
                    if (b < sh && m[b]) sticky = 1'b1;
                end
                m = (m >> sh);
                m[0] = m[0] | sticky;
            end
            er = 10'sd0;
        end else if (!m[26]) begin
            er = 10'sd0;
        end

        g       = m[2];
        r       = m[1];
        s       = m[0];
        inexact = g | r | s;
        rnd_up  = g & (r | s | m[3]);
        m_rnd   = {1'b0, m[26:3]} + {24'd0, rnd_up};

        if (m_rnd[24]) begin
            er    = (er == 10'sd0) ? 10'sd2 : (er + 10'sd1);
            m_rnd = m_rnd >> 1;
        end else if (er == 10'sd0 && m_rnd[23]) begin
            // Tininess before rounding in IEEE-754 / ARM VFP: if subnormal rounds up to min normal,
            // tininess before rounding was still true so UFC is set when inexact!
            er = 10'sd1;
        end

        if (er >= 10'sd255) begin
            ofc = 1'b1;
            ufc = 1'b0;
            ixc = 1'b1;
            return {{ixc, ufc, ofc, 2'b00}, sgn, 8'hFF, 23'd0};
        end

        ofc = 1'b0;
        ufc = tiny & inexact;
        ixc = inexact;
        return {{ixc, ufc, ofc, 2'b00}, sgn, er[7:0], m_rnd[22:0]};
    endfunction

    function automatic logic [36:0] fp32_mul_rne(input logic [31:0] a, input logic [31:0] b);
        logic              sa, sb, sr, ioc;
        logic [7:0]        ea, eb;
        logic [23:0]       ma, mb;
        logic signed [9:0] exp_a, exp_b, er;
        logic [47:0]       prod;
        logic [26:0]       m27;
        int                lz_ma, lz_mb;

        sa = a[31]; sb = b[31]; sr = sa ^ sb;
        ea = a[30:23]; eb = b[30:23];

        if (fp32_is_nan(a) || fp32_is_nan(b)) begin
            ioc = fp32_is_snan(a) | fp32_is_snan(b);
            return {{4'b0000, ioc}, fp32_qnan(a, b)};
        end
        if ((fp32_is_inf(a) && fp32_is_zero(b)) || (fp32_is_zero(a) && fp32_is_inf(b)))
            return {5'b00001, 32'h7FC0_0000};
        if (fp32_is_inf(a) || fp32_is_inf(b))
            return {5'd0, sr, 8'hFF, 23'd0};
        if (fp32_is_zero(a) || fp32_is_zero(b))
            return {5'd0, sr, 31'd0};

        if (ea == 8'd0) begin
            ma    = {1'b0, a[22:0]};
            exp_a = 10'sd1;
            lz_ma = int'(clz24(ma));
            ma  = ma << lz_ma;
            exp_a = exp_a - 10'(lz_ma);
        end else begin
            ma    = {1'b1, a[22:0]};
            exp_a = $signed({2'b00, ea});
        end

        if (eb == 8'd0) begin
            mb    = {1'b0, b[22:0]};
            exp_b = 10'sd1;
            lz_mb = int'(clz24(mb));
            mb  = mb << lz_mb;
            exp_b = exp_b - 10'(lz_mb);
        end else begin
            mb    = {1'b1, b[22:0]};
            exp_b = $signed({2'b00, eb});
        end

        prod = ma * mb;
        if (prod[47]) begin
            er  = exp_a + exp_b - 10'sd126;
            m27 = {prod[47:22], |prod[21:0]};
        end else begin
            er  = exp_a + exp_b - 10'sd127;
            m27 = {prod[46:21], |prod[20:0]};
        end
        return fp32_pack_rne(sr, er, m27);
    endfunction

    function automatic logic [36:0] fp32_add_rne(input logic [31:0] a, input logic [31:0] b, input logic sub);
        logic              sa, sb, s_big, s_sml, sr, ioc;
        logic [7:0]        ea, eb;
        logic [31:0]       b_eff;
        logic signed [9:0] exp_a, exp_b, e_big, e_sml, er;
        logic [26:0]       ma27, mb27, m_big, m_sml;
        logic [27:0]       m_sum;
        int                ediff;

        b_eff = {b[31] ^ sub, b[30:0]};
        sa = a[31]; sb = b_eff[31];
        ea = a[30:23]; eb = b_eff[30:23];

        if (fp32_is_nan(a) || fp32_is_nan(b_eff)) begin
            ioc = fp32_is_snan(a) | fp32_is_snan(b_eff);
            return {{4'b0000, ioc}, fp32_qnan(a, b_eff)};
        end
        if (fp32_is_inf(a) && fp32_is_inf(b_eff))
            return (sa == sb) ? {5'd0, a} : {5'b00001, 32'h7FC0_0000};
        if (fp32_is_inf(a))
            return {5'd0, a};
        if (fp32_is_inf(b_eff))
            return {5'd0, b_eff};
        if (fp32_is_zero(a) && fp32_is_zero(b_eff))
            return {5'd0, sa & sb, 31'd0};
        if (fp32_is_zero(a))
            return {5'd0, b_eff};
        if (fp32_is_zero(b_eff))
            return {5'd0, a};

        exp_a = (ea == 8'd0) ? 10'sd1 : $signed({2'b00, ea});
        exp_b = (eb == 8'd0) ? 10'sd1 : $signed({2'b00, eb});
        ma27  = {(ea != 8'd0), a[22:0], 3'b000};
        mb27  = {(eb != 8'd0), b_eff[22:0], 3'b000};

        if ({exp_a, ma27} >= {exp_b, mb27}) begin
            s_big = sa; e_big = exp_a; m_big = ma27;
            s_sml = sb; e_sml = exp_b; m_sml = mb27;
        end else begin
            s_big = sb; e_big = exp_b; m_big = mb27;
            s_sml = sa; e_sml = exp_a; m_sml = ma27;
        end

        ediff = int'(e_big - e_sml);
        if (ediff >= 27) begin
            m_sml = {26'd0, |m_sml};
        end else if (ediff > 0) begin
            logic sticky;
            sticky = 1'b0;
            for (int k = 0; k < 27; k++) begin
                if (k < ediff && m_sml[k]) sticky = 1'b1;
            end
            m_sml = (m_sml >> ediff);
            m_sml[0] = m_sml[0] | sticky;
        end

        sr = s_big;
        er = e_big;

        if (s_big == s_sml) begin
            m_sum = {1'b0, m_big} + {1'b0, m_sml};
            if (m_sum[27]) begin
                m_sum = {1'b0, m_sum[27:2], m_sum[1] | m_sum[0]};
                er    = er + 10'sd1;
            end
        end else begin
            m_sum = {1'b0, m_big} - {1'b0, m_sml};
            if (m_sum == 28'd0)
                return {5'd0, 32'h0000_0000};
        end

        return fp32_pack_rne(sr, er, m_sum[26:0]);
    endfunction

    function automatic logic [36:0] int32_to_fp32_rne(input logic [31:0] val, input logic is_sgn);
        logic        sgn;
        logic [31:0] mag;
        int          msb;
        logic [26:0] m27;
        if (val == 32'd0) return {5'd0, 32'd0};
        sgn = is_sgn & val[31];
        mag = sgn ? (32'd0 - val) : val;
        msb = 0;
        for (int b = 0; b < 32; b++) if (mag[b]) msb = b;
        if (msb <= 26) begin
            m27 = 27'(mag << (26 - msb));
        end else begin
            int sh;
            logic sticky;
            sh = msb - 26;
            sticky = 1'b0;
            for (int b = 0; b < 8; b++) if (b < sh && mag[b]) sticky = 1'b1;
            m27 = 27'(mag >> sh);
            m27[0] = m27[0] | sticky;
        end
        return fp32_pack_rne(sgn, 10'sd127 + 10'(msb), m27);
    endfunction

    function automatic logic [36:0] fp32_to_int32(input logic [31:0] f, input logic to_sgn, input logic rz);
        logic        sgn;
        logic [7:0]  e;
        logic [23:0] m;
        int          sh;
        logic [63:0] shifted;
        logic [32:0] ival;
        logic        g, st, rup, inexact;

        if (fp32_is_nan(f)) return {5'b00001, 32'd0};
        sgn = f[31];
        e   = f[30:23];
        m   = {1'b1, f[22:0]};

        if (fp32_is_zero(f)) return {5'd0, 32'd0};

        if (!to_sgn && sgn) begin
            if (e < 8'd126) return {5'b10000, 32'd0};
            if (!rz && e == 8'd126 && f[22:0] == 23'd0) return {5'b10000, 32'd0};
            return {5'b00001, 32'd0};
        end

        if (e == 8'hFF) begin
            return {5'b00001, to_sgn ? (sgn ? 32'h8000_0000 : 32'h7FFF_FFFF) : 32'hFFFF_FFFF};
        end

        if (e < 8'd126) return {5'b10000, 32'd0};

        if (e >= 8'd159) begin
            return {5'b00001, to_sgn ? (sgn ? 32'h8000_0000 : 32'h7FFF_FFFF) : 32'hFFFF_FFFF};
        end

        if (e >= 8'd150) begin
            sh      = int'(e) - 150;
            shifted = {40'd0, m} << sh;
            ival    = shifted[32:0];
            g       = 1'b0;
            st      = 1'b0;
        end else begin
            int rsh;
            rsh  = 150 - int'(e);
            ival = 33'(m >> rsh);
            g    = m[rsh - 1];
            st   = 1'b0;
            for (int b = 0; b < 24; b++) if (b < (rsh - 1) && m[b]) st = 1'b1;
        end

        inexact = g | st;
        rup     = (!rz) && g && (st || ival[0]);
        ival    = ival + {32'd0, rup};

        if (to_sgn) begin
            if (!sgn) begin
                if (ival >= 33'h0_8000_0000) return {5'b00001, 32'h7FFF_FFFF};
                return {{inexact, 4'd0}, ival[31:0]};
            end else begin
                if (ival > 33'h0_8000_0000) return {5'b00001, 32'h8000_0000};
                if (ival == 33'h0_8000_0000) return {{inexact, 4'd0}, 32'h8000_0000};
                return {{inexact, 4'd0}, 32'd0 - ival[31:0]};
            end
        end else begin
            if (ival >= 33'h1_0000_0000) return {5'b00001, 32'hFFFF_FFFF};
            return {{inexact, 4'd0}, ival[31:0]};
        end
    endfunction

    function automatic logic [3:0] fp32_cmp(input logic [31:0] a, input logic [31:0] b);
        if (fp32_is_nan(a) || fp32_is_nan(b)) return 4'b0011;
        if ((fp32_is_zero(a) && fp32_is_zero(b)) || (a == b)) return 4'b0110;
        if (a[31] != b[31]) return a[31] ? 4'b1000 : 4'b0010;
        if (!a[31]) return (a[30:0] < b[30:0]) ? 4'b1000 : 4'b0010;
        else        return (a[30:0] > b[30:0]) ? 4'b1000 : 4'b0010;
    endfunction

    logic [36:0] prod_r, tmp_r;
    logic [31:0] prod_tmp, neg_prod_tmp, neg_vd;

    always_comb begin
        res_f32        = vd_in;
        fpscr_nzcv_out = fpscr_nzcv_in;
        fpscr_exc_out  = 5'd0;

        prod_r       = fp32_mul_rne(vn_in, vm_in);
        prod_tmp     = prod_r[31:0];
        neg_prod_tmp = {~prod_tmp[31], prod_tmp[30:0]};
        neg_vd       = {~vd_in[31], vd_in[30:0]};
        tmp_r        = 37'd0;

        if (ext_op != 4'd0) begin
            case (ext_op)
                4'd1: begin tmp_r = int32_to_fp32_rne(vm_in, is_signed);          res_f32 = tmp_r[31:0]; fpscr_exc_out = tmp_r[36:32]; end
                4'd2: begin tmp_r = fp32_to_int32(vm_in, is_signed, cvt_rz);      res_f32 = tmp_r[31:0]; fpscr_exc_out = tmp_r[36:32]; end
                4'd3: res_f32 = {1'b0, vm_in[30:0]};
                4'd4: res_f32 = {~vm_in[31], vm_in[30:0]};
                4'd5: res_f32 = imm32;
                4'd6: begin res_f32 = neg_prod_tmp; fpscr_exc_out = prod_r[36:32]; end
                4'd7: begin tmp_r = fp32_add_rne(neg_vd, neg_prod_tmp, 1'b0); res_f32 = tmp_r[31:0]; fpscr_exc_out = prod_r[36:32] | tmp_r[36:32]; end
                4'd8: begin tmp_r = fp32_add_rne(neg_vd, prod_tmp, 1'b0);     res_f32 = tmp_r[31:0]; fpscr_exc_out = prod_r[36:32] | tmp_r[36:32]; end
                default: res_f32 = vd_in;
            endcase
        end else begin
            case (op)
                VFP_ADD_F32: begin tmp_r = fp32_add_rne(vn_in, vm_in, 1'b0); res_f32 = tmp_r[31:0]; fpscr_exc_out = tmp_r[36:32]; end
                VFP_SUB_F32: begin tmp_r = fp32_add_rne(vn_in, vm_in, 1'b1); res_f32 = tmp_r[31:0]; fpscr_exc_out = tmp_r[36:32]; end
                VFP_MUL_F32: begin res_f32 = prod_tmp; fpscr_exc_out = prod_r[36:32]; end
                VFP_MLA_F32: begin tmp_r = fp32_add_rne(vd_in, prod_tmp, 1'b0); res_f32 = tmp_r[31:0]; fpscr_exc_out = prod_r[36:32] | tmp_r[36:32]; end
                VFP_MLS_F32: begin tmp_r = fp32_add_rne(vd_in, prod_tmp, 1'b1); res_f32 = tmp_r[31:0]; fpscr_exc_out = prod_r[36:32] | tmp_r[36:32]; end
                VFP_MOV_S2S: res_f32 = vm_in;
                VFP_CMP_F32: begin
                    fpscr_nzcv_out   = fp32_cmp(vd_in, vm_in);
                    fpscr_exc_out[0] = cmp_quiet_exc ? (fp32_is_nan(vd_in) | fp32_is_nan(vm_in))
                                                     : (fp32_is_snan(vd_in) | fp32_is_snan(vm_in));
                end
                VFP_CMPZ_F32: begin
                    fpscr_nzcv_out   = fp32_cmp(vd_in, 32'h0000_0000);
                    fpscr_exc_out[0] = cmp_quiet_exc ? fp32_is_nan(vd_in) : fp32_is_snan(vd_in);
                end
                default: ;
            endcase
        end
    end

endmodule
