`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// tb_rt4_accept.sv -- Standalone RT4 acceptance testbench (xsim)
//  * 1 MB unified ITCM/DTCM image (0x0000_0000 .. 0x000F_FFFF), $readmemh +HEX=
//  * MMIO @ 0x4000_0000:
//      +00 W putchar          +04 W exit(code) -> $finish
//      +08 W FIQ ack          +0C W IRQ ack
//      +10 R cycle counter    +14 W irq-gen ctrl (b0 FIQ en, b1 IRQ en)
//      +18 W FIQ interval {mask[31:16], min[15:0]}
//      +1C W IRQ interval {mask[31:16], min[15:0]}
//      +20 W print hex        +24 R #FIQ asserted  +28 R #IRQ asserted
//      +2C W bus-load DMA-style hammer (unused, reserved)
//      +34 W FIQ latency probe address (first handler instruction)
//      +38 R $urandom          +3C W print decimal
//  * FIQ latency probe: cycles from ext_fiq assertion edge to the first cycle in
//    which the core is about to execute the probe address (RT_RUN && pc==probe).
////////////////////////////////////////////////////////////////////////////////
module tb_rt4_accept;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;

    localparam int MEMW = 262144;
    logic [31:0] mem [0:MEMW-1];

    logic [31:0] iaddr, ir0, ir1, draddr, daddr, dwdata, drdata;
    logic        dreq, dwe;
    logic [3:0]  dbe;
    logic        fiq_line = 1'b0, irq_line = 1'b0;
    logic [31:0] dbg_pc, dbg_cpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_dfsr, dbg_dfar;
    logic [31:0] p_cyc, p_inst, p_dual, p_abt;

    rt4_core #(.PATENT_EPOCH(2026)) u_core (
        .clk(clk), .rst_n(rst_n),
        .itcm_addr(iaddr), .itcm_rdata0(ir0), .itcm_rdata1(ir1),
        .dtcm_raddr(draddr), .dtcm_req(dreq), .dtcm_we(dwe), .dtcm_be(dbe),
        .dtcm_addr(daddr), .dtcm_wdata(dwdata), .dtcm_rdata(drdata),
        .ext_fiq(fiq_line), .ext_irq(irq_line),
        .dbg_pc(dbg_pc), .dbg_cpsr(dbg_cpsr), .dbg_r0(dbg_r0), .dbg_r1(dbg_r1),
        .dbg_r2(dbg_r2), .dbg_r3(dbg_r3), .dbg_dfsr(dbg_dfsr), .dbg_dfar(dbg_dfar),
        .perf_cycles(p_cyc), .perf_instret(p_inst), .perf_dual_issues(p_dual),
        .perf_mpu_aborts(p_abt)
    );

    assign ir0 = mem[iaddr[19:2]];
    assign ir1 = mem[iaddr[19:2] + 18'd1];

    longint unsigned cyc = 0;
    int unsigned fiq_cnt = 0, irq_cnt = 0;
    logic [31:0] ctrl = 0, fiq_iv = 32'h01FF_0040, irq_iv = 32'h00FF_0020;
    longint unsigned fiq_next = 0, irq_next = 0;
    logic [31:0] probe_addr = 32'hFFFF_FFFF;
    logic [31:0] rnd;

    always_comb begin
        if (draddr[31:28] == 4'h4) begin
            case (draddr[7:0])
                8'h10: drdata = cyc[31:0];
                8'h24: drdata = fiq_cnt;
                8'h28: drdata = irq_cnt;
                8'h38: drdata = rnd;
                8'h40: drdata = p_inst;
                8'h44: drdata = p_dual;
                default: drdata = 32'd0;
            endcase
        end else begin
            drdata = mem[draddr[19:2]];
        end
    end

    // Latency statistics
    longint unsigned fiq_t0 = 0;
    bit              fiq_meas = 0;
    longint unsigned lat_n = 0, lat_sum = 0, lat_min = 64'hFFFF_FFFF, lat_max = 0;
    longint unsigned vec_min = 64'hFFFF_FFFF, vec_max = 0, vec_sum = 0;
    bit              vec_seen = 0;
    int unsigned     lat_hist [0:127];

    bit trace = 0;
    longint unsigned maxcyc = 64'd50_000_000;
    string hexfile;

    task automatic report_and_finish(input logic [31:0] code);
        $display("----------------------------------------------------------------");
        $display("[TB] EXIT code=0x%08x at cycle %0d  (perf_cycles=%0d instret=%0d dual=%0d mpu_aborts=%0d)",
                 code, cyc, p_cyc, p_inst, p_dual, p_abt);
        $display("[TB] FIQ asserted=%0d  IRQ asserted=%0d", fiq_cnt, irq_cnt);
        if (lat_n > 0) begin
            $display("[TB] FIQ latency (assert -> first handler insn ISSUE  @0x%08x): n=%0d min=%0d max=%0d avg=%0.2f jitter=%0d cycles",
                     probe_addr, lat_n, lat_min, lat_max, real'(lat_sum)/real'(lat_n), lat_max - lat_min);
            $display("[TB] FIQ latency (assert -> first handler insn RETIRE @0x%08x): n=%0d min=%0d max=%0d avg=%0.2f jitter=%0d cycles",
                     probe_addr, lat_n, lat_min + 1, lat_max + 1, (real'(lat_sum)/real'(lat_n)) + 1.0, lat_max - lat_min);
            $display("[TB] FIQ latency (assert -> vector 0x1C issue):                 min=%0d max=%0d avg=%0.2f jitter=%0d cycles",
                     vec_min, vec_max, real'(vec_sum)/real'(lat_n), vec_max - vec_min);
            for (int i = 0; i < 128; i++) if (lat_hist[i] != 0) $display("[TB]   issue_lat=%0d (retire_lat=%0d) : %0d", i, i + 1, lat_hist[i]);
        end
        if (code == 32'd0) $display("[TB] RESULT: PASS");
        else               $display("[TB] RESULT: FAIL");
        $finish;
    endtask

    initial begin
        for (int i = 0; i < MEMW; i++) mem[i] = 32'd0;
        for (int i = 0; i < 128; i++) lat_hist[i] = 0;
        if (!$value$plusargs("HEX=%s", hexfile)) hexfile = "prog.hex";
        if ($test$plusargs("TRACE")) trace = 1;
        void'($value$plusargs("MAXCYC=%d", maxcyc));
        $readmemh(hexfile, mem);
        $display("[TB] loaded %s, maxcyc=%0d", hexfile, maxcyc);
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
    end

    always @(posedge clk) begin
        if (rst_n) begin
            cyc <= cyc + 1;
            rnd = $urandom;
            if (cyc >= maxcyc) begin
                $display("[TB] TIMEOUT pc=0x%08x cpsr=0x%08x", dbg_pc, dbg_cpsr);
                report_and_finish(32'hDEAD_0001);
            end
            // memory / MMIO writes
            if (dreq && dwe) begin
                if (daddr[31:28] == 4'h4) begin
                    case (daddr[7:0])
                        8'h00: $write("%c", dwdata[7:0]);
                        8'h04: report_and_finish(dwdata);
                        8'h08: fiq_line <= 1'b0;
                        8'h0C: irq_line <= 1'b0;
                        8'h14: ctrl <= dwdata;
                        8'h18: fiq_iv <= dwdata;
                        8'h1C: irq_iv <= dwdata;
                        8'h20: $display("[SW] 0x%08x (cyc %0d)", dwdata, cyc);
                        8'h34: probe_addr <= dwdata;
                        8'h3C: $display("[SW] %0d", dwdata);
                        default: ;
                    endcase
                end else begin
                    if (dbe[0]) mem[daddr[19:2]][7:0]   <= dwdata[7:0];
                    if (dbe[1]) mem[daddr[19:2]][15:8]  <= dwdata[15:8];
                    if (dbe[2]) mem[daddr[19:2]][23:16] <= dwdata[23:16];
                    if (dbe[3]) mem[daddr[19:2]][31:24] <= dwdata[31:24];
                end
            end
            // random interrupt generator
            if (ctrl[0]) begin
                if (!fiq_line && cyc >= fiq_next) begin
                    fiq_line <= 1'b1;
                    fiq_cnt  <= fiq_cnt + 1;
                    fiq_t0   <= cyc + 1;   // line visible to core from next cycle
                    fiq_meas <= 1'b1;
                    vec_seen <= 1'b0;
                    fiq_next <= cyc + 1 + fiq_iv[15:0] + ($urandom & fiq_iv[31:16]);
                end
            end
            if (ctrl[1]) begin
                if (!irq_line && cyc >= irq_next) begin
                    irq_line <= 1'b1;
                    irq_cnt  <= irq_cnt + 1;
                    irq_next <= cyc + 1 + irq_iv[15:0] + ($urandom & irq_iv[31:16]);
                end
            end
            // latency probe (sampled on the cycle the instruction is presented in RT_RUN)
            if (fiq_meas && fiq_line && u_core.state == 3'd0) begin
                if (!vec_seen && dbg_pc == 32'h0000_001C) begin
                    longint unsigned l;
                    l = cyc - fiq_t0;
                    vec_seen <= 1'b1;
                    vec_sum  <= vec_sum + l;
                    if (l < vec_min) vec_min <= l;
                    if (l > vec_max) vec_max <= l;
                end
                if (dbg_pc == probe_addr) begin
                    longint unsigned l;
                    l = cyc - fiq_t0;
                    fiq_meas <= 1'b0;
                    lat_n    <= lat_n + 1;
                    lat_sum  <= lat_sum + l;
                    if (l < lat_min) lat_min <= l;
                    if (l > lat_max) lat_max <= l;
                    if (l < 128) lat_hist[l] <= lat_hist[l] + 1;
                end
            end
            if (trace && u_core.state == 3'd0)
                $display("T %0d pc=%08x i0=%08x i1=%08x cpsr=%08x dual=%0b", cyc, dbg_pc, ir0, ir1, dbg_cpsr, u_core.can_dual_issue);
        end
    end
endmodule
