`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
module tb_leg_slc;
    localparam int NUM_MASTERS = 4;
    localparam int SLC_KB      = 16;
    localparam int WAYS        = 4;
    localparam int LINE_BYTES  = 32;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [NUM_MASTERS-1:0]       m_req, m_we, m_ready, m_rvalid;
    logic [NUM_MASTERS-1:0][3:0]  m_be;
    logic [NUM_MASTERS-1:0][31:0] m_addr, m_wdata, m_rdata;
    logic [NUM_MASTERS-1:0]       snoop_valid;
    logic [31:2]                  snoop_paddr;

    logic        mem_req, mem_we, mem_ready, mem_rvalid;
    logic [3:0]  mem_be;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;

    logic        reg_we;
    logic [7:0]  reg_addr;
    logic [31:0] reg_wdata, reg_rdata;
    logic [31:0] perf_hits, perf_misses, perf_evictions, perf_snoops;
    logic        maint_busy;

    leg_slc #(
        .NUM_MASTERS   (NUM_MASTERS),
        .SLC_KB        (SLC_KB),
        .WAYS          (WAYS),
        .LINE_BYTES    (LINE_BYTES),
        .CACHEABLE_HI4 (4'h4)
    ) dut (.*);

    // Backing DRAM (64 KiB at 0x4000_0000) + MMIO scratch (0x1000_0000)
    logic [31:0] dram   [0:16383];
    logic [31:0] golden [0:16383];
    logic [31:0] mmio_reg;
    int mem_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_rvalid <= 1'b0;
            mem_rdata  <= 32'd0;
            mem_cnt    <= 0;
            mmio_reg   <= 32'hCAFE_0000;
        end else begin
            mem_rvalid <= 1'b0;
            mem_cnt    <= mem_cnt + 1;
            if (mem_req && mem_ready) begin
                if (mem_addr[31:28] == 4'h4) begin
                    if (mem_we) begin
                        for (int b = 0; b < 4; b++)
                            if (mem_be[b]) dram[mem_addr[15:2]][8*b +: 8] <= mem_wdata[8*b +: 8];
                    end else begin
                        mem_rvalid <= 1'b1;
                        mem_rdata  <= dram[mem_addr[15:2]];
                    end
                end else begin
                    if (mem_we) mmio_reg <= mem_wdata;
                    else begin
                        mem_rvalid <= 1'b1;
                        mem_rdata  <= mmio_reg;
                    end
                end
            end
        end
    end
    // Deterministic occasional backpressure on downstream RAM
    assign mem_ready = (mem_cnt % 5) != 0;

    int snoop_seen;
    always @(posedge clk) if (rst_n) begin
        if (|snoop_valid) snoop_seen++;
    end

    task automatic do_req(
        input  int          mid,
        input  logic        we,
        input  logic [3:0]  be,
        input  logic [31:0] addr,
        input  logic [31:0] wdata,
        output logic [31:0] rdata
    );
        @(negedge clk);
        m_req[mid]   = 1'b1;
        m_we[mid]    = we;
        m_be[mid]    = be;
        m_addr[mid]  = addr;
        m_wdata[mid] = wdata;
        do @(posedge clk); while (!m_ready[mid]);
        @(negedge clk);
        m_req[mid]   = 1'b0;
        while (!m_rvalid[mid]) @(posedge clk);
        rdata = m_rdata[mid];
    endtask

    logic [31:0] rv;
    logic [31:0] rng;

    initial begin
        m_req = '0; m_we = '0; m_be = '0; m_addr = '0; m_wdata = '0;
        reg_we = 1'b0; reg_addr = 8'd0; reg_wdata = 32'd0;
        snoop_seen = 0;
        for (int i = 0; i < 16384; i++) begin
            dram[i]   = 32'hA000_0000 ^ i;
            golden[i] = 32'hA000_0000 ^ i;
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;

        // 1. Verify CONFIG MMIO
        @(negedge clk);
        reg_addr = 8'h04; #1;
        if (reg_rdata !== {16'(SLC_KB), 8'(WAYS), 8'(LINE_BYTES)})
            $fatal(1, "SLC_CONFIG mismatch: %h", reg_rdata);

        // 2. Cold read miss -> fill -> cross-master hit
        do_req(0, 1'b0, 4'hF, 32'h4000_0004, 32'd0, rv);
        if (rv !== golden[1]) $fatal(1, "Cold miss read mismatch: %h vs %h", rv, golden[1]);
        do_req(2, 1'b0, 4'hF, 32'h4000_0008, 32'd0, rv);
        if (rv !== golden[2]) $fatal(1, "Shared hit read mismatch: %h vs %h", rv, golden[2]);

        // 3. Partial byte-enable write hit + snoop broadcast check
        do_req(1, 1'b1, 4'b0110, 32'h4000_0004, 32'hDEAD_BEEF, rv);
        golden[1] = (golden[1] & 32'hFF00_00FF) | (32'hDEAD_BEEF & 32'h00FF_FF00);
        do_req(3, 1'b0, 4'hF, 32'h4000_0004, 32'd0, rv);
        if (rv !== golden[1]) $fatal(1, "Byte-enable write hit mismatch: %h vs %h", rv, golden[1]);
        if (perf_snoops == 32'd0) $fatal(1, "Expected peer snoop broadcast");

        // 4. Force 4-way set conflict & dirty write-back eviction
        // SETS = 16KB / (4*32) = 128, stride = 128 * 32 = 4096 (0x1000)
        for (int w = 0; w < 5; w++) begin
            logic [31:0] a, d;
            a = 32'h4000_0000 + (w * 32'h1000);
            d = 32'h5500_0000 | w;
            do_req(w % NUM_MASTERS, 1'b1, 4'hF, a, d, rv);
            golden[a[15:2]] = d;
        end
        if (perf_evictions == 32'd0) $fatal(1, "Expected dirty eviction on 5th way");
        // Verify evicted dirty word reached backing DRAM
        if (dram[0] !== golden[0]) $fatal(1, "Evicted dirty word missing from DRAM: %h vs %h", dram[0], golden[0]);

        // 5. Non-cacheable MMIO bypass
        do_req(0, 1'b1, 4'hF, 32'h1000_0000, 32'h1234_5678, rv);
        do_req(2, 1'b0, 4'hF, 32'h1000_0000, 32'd0, rv);
        if (rv !== 32'h1234_5678) $fatal(1, "Bypass read mismatch: %h", rv);

        // 6. Randomized 200-op multi-master stress
        rng = 32'h1357_2468;
        for (int t = 0; t < 200; t++) begin
            int mid;
            logic we;
            logic [3:0] be;
            logic [31:0] addr, wdata;
            rng = rng ^ (rng << 13);
            rng = rng ^ (rng >> 17);
            rng = rng ^ (rng << 5);
            mid   = int'(rng[1:0]);
            we    = rng[2];
            be    = (rng[6:3] == 4'd0) ? 4'hF : rng[6:3];
            // Keep addresses across 8 sets x 8 ways to stress hits, misses & evictions
            addr  = 32'h4000_0000 | {17'd0, rng[14:12], 5'd0, rng[11:9], rng[8:7], 2'b00};
            wdata = rng ^ 32'hFACE_B00C;
            do_req(mid, we, be, addr, wdata, rv);
            if (we) begin
                for (int b = 0; b < 4; b++)
                    if (be[b]) golden[addr[15:2]][8*b +: 8] = wdata[8*b +: 8];
            end else begin
                if (rv !== golden[addr[15:2]])
                    $fatal(1, "Stress t=%0d addr=%h got=%h exp=%h", t, addr, rv, golden[addr[15:2]]);
            end
        end

        // 7. Clean + Invalidate flush all dirty lines back to DRAM
        @(negedge clk);
        reg_we = 1'b1; reg_addr = 8'h08; reg_wdata = 32'h2;
        @(posedge clk);
        @(negedge clk);
        reg_we = 1'b0;
        do @(posedge clk); while (maint_busy);

        for (int i = 0; i < 16384; i++) begin
            if (dram[i] !== golden[i])
                $fatal(1, "Post-flush DRAM mismatch at word %0d: got=%h exp=%h", i, dram[i], golden[i]);
        end

        if (snoop_seen != int'(perf_snoops))
            $fatal(1, "Snoop counter mismatch: seen=%0d perf=%0d", snoop_seen, perf_snoops);

        $display("LEG_SLC PASS hits=%0d misses=%0d evictions=%0d snoops=%0d",
                 perf_hits, perf_misses, perf_evictions, perf_snoops);
        $finish;
    end

    initial #500000 $fatal(1, "tb_leg_slc timeout");
endmodule
