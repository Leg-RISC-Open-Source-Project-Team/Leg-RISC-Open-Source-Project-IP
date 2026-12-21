// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
package leg_fp;
    typedef enum logic [4:0] {
        ADD, SUB, MUL, NMUL, DIV, SQRT, MLA, MLS, NMLA, NMLS,
        ABS, NEG, MOV, CMP, CMPE, CVT, FROM_S, FROM_U, TO_S, TO_U, TRUNC_S, TRUNC_U
    } op_t;
    typedef struct packed {
        logic sign, zero, inf, nan, snan;
        logic signed [13:0] e;
        logic [52:0] m;
    } number_t;
    typedef struct packed {
        logic [4:0] flags; // IXC UFC OFC DZC IOC
        logic [63:0] bits;
    } result_t;

    function automatic number_t unpack_fp(input logic [63:0] raw, input logic dp,fz);
        number_t x;
        logic [10:0] field;
        logic special;
        x.sign = dp ? raw[63] : raw[31];
        field = dp ? raw[62:52] : {3'b0,raw[30:23]};
        special = dp ? &field : &field[7:0];
        x.m = {field!=0, dp ? raw[51:0] : {raw[22:0],29'd0}};
        x.inf = special && ! (|x.m[51:0]);
        x.nan = special && !x.inf;
        x.snan = x.nan && !x.m[51];
        x.zero = field==0 && (fz || x.m==0);
        x.e = 14'(field==0 ? 1 : int'(field)) - (dp ? 14'sd1023 : 14'sd127);
        if (x.zero) x.m = 0;
        for (int i=0;i<52;i++) if (!x.m[52] && !x.zero) begin
            x.m = x.m << 1;
            x.e = x.e - 14'sd1;
        end
        return x;
    endfunction

    function automatic logic [63:0] encode(input logic dp, sign, input logic [10:0] e, input logic [51:0] frac);
        return dp ? {sign,e,frac} : {32'd0,sign,e[7:0],frac[51:29]};
    endfunction

    function automatic logic [63:0] jam(input logic [63:0] v, input int n);
        logic [63:0] t;
        if (n<=0) return v;
        if (n>=64) return {63'd0,|v};
        t = v >> n;
        t[0] |= |(v << (64-n));
        return t;
    endfunction

    function automatic logic increment(input logic [1:0] mode, input logic sign, input logic [3:0] low);
        case(mode)
            0: return low[2] && (low[3] || (|low[1:0]));
            1: return !sign && (|low[2:0]);
            2: return sign && (|low[2:0]);
            default: return 0;
        endcase
    endfunction

    // bit 55 is the hidden bit. Three low bits carry guard, round and sticky.
    function automatic result_t rounded(input logic dp,sign,input int exponent,
        input logic [63:0] sig,input logic [1:0] mode,input logic fz);
        result_t r;
        logic [63:0] v;
        logic tiny, saturate;
        int e,bias;
        r='0;
        v=sig;
        e=exponent;
        bias=dp ? 1023 : 127;
        r.bits=encode(dp,sign,0,0);
        if (v==0) return r;
        if (v[56]) begin v=jam(v,1); e=e+1; end
        for (int i=0;i<55;i++) if (!v[55]) begin v=v<<1; e=e-1; end
        tiny=e<1-bias;
        if (tiny && fz) begin r.flags[3]=1; return r; end
        if (tiny) begin v=jam(v,1-bias-e); e=1-bias; end
        if (!dp) v=jam(v,29);
        r.flags[4]=|v[2:0];
        r.flags[3]=tiny && r.flags[4];
        v=(v>>3)+64'(increment(mode,sign,v[3:0]));
        if (!dp) v=v<<29;
        if (v[53]) begin v=v>>1; e=e+1; end
        if (e>bias) begin
            saturate=mode==3 || (mode==1 && sign) || (mode==2 && !sign);
            r.bits=encode(dp,sign,saturate ? 11'h7fe : 11'h7ff,{52{saturate}});
            r.flags=5'b10100;
        end else r.bits=encode(dp,sign,v[52] ? 11'(e+bias) : 11'd0,v[51:0]);
        return r;
    endfunction

    function automatic result_t special_nan(input logic dp,dn,input number_t a,b);
        number_t n;
        result_t r;
        n=(a.snan || (!b.snan && a.nan)) ? a : b;
        r.flags={4'd0,a.snan || b.snan || !(a.nan || b.nan)};
        r.bits=encode(dp,(!dn && n.nan) ? n.sign : 1'b0,11'h7ff,
            {1'b1,(!dn && n.nan) ? n.m[50:0] : 51'd0});
        return r;
    endfunction

    function automatic result_t arithmetic(input op_t op,input logic dp,dn,fz,
        input logic [1:0] mode,input number_t a,b,input logic [105:0] product);
        number_t x,y;
        logic [63:0] hi,lo,v;
        logic sign;
        result_t r;
        r='0;
        if (a.nan || b.nan) return special_nan(dp,dn,a,b);
        if (op==MUL || op==NMUL) begin
            sign=a.sign ^ b.sign ^ (op==NMUL);
            if ((a.inf && b.zero) || (a.zero && b.inf)) return special_nan(dp,dn,a,b);
            if (a.inf || b.inf) begin r.bits=encode(dp,sign,11'h7ff,0); return r; end
            v={7'd0,product[105:49]};
            v[0] |= |product[48:0];
            return rounded(dp,sign,int'($signed(a.e))+int'($signed(b.e)),v,mode,fz);
        end
        x=a; y=b;
        y.sign=b.sign ^ (op==SUB);
        if (a.inf && b.inf && x.sign!=y.sign) return special_nan(dp,dn,a,b);
        if (a.inf || b.inf) begin r.bits=encode(dp,a.inf ? x.sign : y.sign,11'h7ff,0); return r; end
        if (a.zero || (!b.zero && (($signed(a.e)<$signed(b.e)) || (a.e==b.e && a.m<b.m)))) begin
            x=b; x.sign=y.sign; y=a;
        end
        hi={8'd0,x.m,3'd0};
        lo=jam({8'd0,y.m,3'd0},int'($signed(x.e))-int'($signed(y.e)));
        v=x.sign==y.sign ? hi+lo : hi-lo;
        sign=(v==0 && x.sign!=y.sign) ? mode==2 : x.sign;
        return rounded(dp,sign,int'($signed(x.e)),v,mode,fz);
    endfunction
endpackage

// Single outstanding operation. Accept start only when ready. Flush suppresses
// writeback, including a previously launched division or square root.
module leg_vfp_fpu import leg_fp::*; (
    input logic clk,rst_n,flush,start,dp,
    input op_t op,
    input logic [63:0] a,b,c,
    input logic [31:0] fpscr,
    output logic ready,done,
    output logic [63:0] result,
    output logic [31:0] fpscr_out
);
    typedef enum logic [2:0] {IDLE,EXECUTE,ROUND,ACCUM,ITERATE,FINISH} state_t;
    state_t state;
    op_t cmd;
    number_t x,y;
    logic dbl;
    logic [31:0] status;
    logic [63:0] acc;
    logic [105:0] product;
    logic [5:0] left;
    logic [111:0] radicand;
    logic [63:0] rem_q, digits;
    logic signed [13:0] exponent;
    wire [1:0] mode=status[23:22];
    wire fz=status[24], dn=status[25];
    assign ready=state==IDLE && !flush;

    task automatic complete(input result_t r);
        result <= r.bits;
        fpscr_out <= status | {27'd0,r.flags};
        done <= 1;
        state <= IDLE;
    endtask

    always_ff @(posedge clk) begin : sequencer
        result_t r;
        logic [63:0] v,w,trial,mag;
        logic neg,uns,less,equal;
        number_t aa,bb;
        logic [3:0] flags;
        int shift;
        done<=0;
        if (!rst_n || flush) state<=IDLE;
        else case(state)
            IDLE: if (start) begin
                aa=unpack_fp(a,dp,fpscr[24]);
                bb=unpack_fp(b,dp,fpscr[24]);
                x<=aa; y<=bb; cmd<=op; status<=fpscr; dbl<=dp; acc<=c;
                state<=EXECUTE;
                if (op inside {ABS,NEG,MOV}) begin
                    v=dp ? a : {32'd0,a[31:0]};
                    if (op==ABS) v[dp ? 63 : 31]=0;
                    if (op==NEG) v[dp ? 63 : 31]=!aa.sign;
                    result<=v; fpscr_out<=fpscr; done<=1; state<=IDLE;
                end else if (op inside {CMP,CMPE}) begin
                    equal=(aa.zero && bb.zero) ||
                        (aa.sign==bb.sign && aa.e==bb.e && aa.m==bb.m);
                    less=(aa.sign!=bb.sign) ? aa.sign :
                        (aa.sign ^ (aa.zero || (!bb.zero && (a[62:0]<b[62:0]))));
                    if (!dp && aa.sign==bb.sign)
                        less=aa.sign ^ (aa.zero || (!bb.zero && (a[30:0]<b[30:0])));
                    flags=(aa.nan || bb.nan) ? 4'h3 : equal ? 4'h6 : less ? 4'h8 : 4'h2;
                    fpscr_out<={flags,fpscr[27:1],fpscr[0] || aa.snan || bb.snan ||
                        (op==CMPE && (aa.nan || bb.nan))};
                    result<=0; done<=1; state<=IDLE;
                end else if (op inside {FROM_S,FROM_U}) acc<=a;
            end
            EXECUTE: begin
                r='0;
                if (cmd inside {DIV,SQRT}) begin
                    bb=y;
                    if (cmd==SQRT) bb='0;
                    neg=x.sign ^ bb.sign;
                    if (x.nan || bb.nan || (cmd==SQRT && x.sign && !x.zero) ||
                        (cmd==DIV && ((x.inf && y.inf) || (x.zero && y.zero))))
                        complete(special_nan(dbl,dn,x,bb));
                    else if (x.inf || (cmd==DIV && y.zero)) begin
                        r.bits=encode(dbl,neg,11'h7ff,0);
                        r.flags[1]=!x.inf;
                        complete(r);
                    end else if (x.zero || bb.inf) begin
                        r.bits=encode(dbl,neg,0,0);
                        complete(r);
                    end else begin
                        left<=56; digits<=0;
                        if (cmd==DIV) begin
                            rem_q<={11'd0,x.m} << (x.m<y.m);
                            exponent<=$signed(x.e)-$signed(y.e)-14'(x.m<y.m);
                        end else begin
                            rem_q<=0;
                            radicand<={1'b0,x.m,58'd0} << x.e[0];
                            exponent<=$signed(x.e) >>> 1;
                        end
                        state<=ITERATE;
                    end
                end else if (cmd==CVT) begin
                    if (x.nan) complete(special_nan(!dbl,dn,x,x));
                    else if (x.inf) begin r.bits=encode(!dbl,x.sign,11'h7ff,0); complete(r); end
                    else complete(rounded(!dbl,x.sign,int'($signed(x.e)),{8'd0,x.m,3'd0},mode,fz));
                end else if (cmd inside {FROM_S,FROM_U}) begin
                    neg=cmd==FROM_S && acc[31];
                    mag={32'd0,neg ? -acc[31:0] : acc[31:0]};
                    complete(rounded(dbl,neg,31,mag<<24,mode,fz));
                end else if (cmd inside {TO_S,TO_U,TRUNC_S,TRUNC_U}) begin
                    uns=cmd inside {TO_U,TRUNC_U};
                    shift=52-int'($signed(x.e));
                    v=jam({8'd0,x.m,3'd0},shift);
                    mag=(v>>3)+64'(increment(cmd inside {TRUNC_S,TRUNC_U} ? 2'd3 : mode,x.sign,v[3:0]));
                    r.flags[4]=|v[2:0];
                    r.bits={32'd0,x.sign ? -mag[31:0] : mag[31:0]};
                    if (x.nan || x.inf || shift<21 ||
                        (uns ? (x.sign ? mag!=0 : mag>64'hffffffff) :
                         mag>(x.sign ? 64'h80000000 : 64'h7fffffff))) begin
                        r.flags=1;
                        r.bits=x.nan ? 0 : uns ? (x.sign ? 0 : 64'hffffffff) :
                            (x.sign ? 64'h80000000 : 64'h7fffffff);
                    end
                    complete(r);
                end else begin
                    product<=x.m*y.m;
                    state<=ROUND;
                end
            end
            ROUND: begin
                if (cmd inside {MLA,MLS,NMLA,NMLS}) begin
                    r=arithmetic(MUL,dbl,dn,fz,mode,x,y,product);
                    status[4:0]<=status[4:0] | r.flags;
                    v=acc;
                    if (cmd inside {NMLA,NMLS}) v[dbl ? 63 : 31]=~v[dbl ? 63 : 31];
                    x<=unpack_fp(v,dbl,fz);
                    y<=unpack_fp(r.bits,dbl,fz);
                    state<=ACCUM;
                end else complete(arithmetic(cmd,dbl,dn,fz,mode,x,y,product));
            end
            ACCUM: complete(arithmetic(cmd inside {MLS,NMLA} ? SUB : ADD,dbl,dn,fz,mode,x,y,0));
            ITERATE: begin
                // Two restoring steps per clock. Square root consumes two input
                // bits per binary digit, division consumes one quotient bit.
                v=rem_q; w=digits;
                for (int k=0;k<2;k++) begin
                    if (cmd==DIV) trial={11'd0,y.m};
                    else begin
                        v=(v<<2) | 64'(radicand[111-2*k -: 2]);
                        trial=(w<<2)|64'd1;
                    end
                    w=(w<<1) | 64'(v>=trial);
                    if (v>=trial) v=v-trial;
                    if (cmd==DIV) v=v<<1;
                end
                digits<=w; rem_q<=v; radicand<=radicand<<4;
                left<=left-2;
                if (left==2) state<=FINISH;
            end
            FINISH: complete(rounded(dbl,cmd==DIV && (x.sign^y.sign),int'($signed(exponent)),
                digits | 64'(rem_q!=0),mode,fz));
            default: state<=IDLE;
        endcase
    end
endmodule
