`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// tb_max9_zynq_linux.sv
// Full Zynq-7020 S_AXI_HP0 DDR3 Behavioral Model + Max9 Linux Kernel Boot &
// User-Mode /init Verification Testbench (Vivado xsim)
//
// Models:
// - 64-bit AXI3 Slave BFM with realistic multi-cycle DDR3 latency & INCR bursts
//   spanning the Zynq PS DDR3 64MB physical partition [0x1000_0000..0x13FF_FFFF]
//   (4MB sparsely/densely backed in xsim = 524,288 x 64-bit words for fast sim)
// - Captures live 16550A MMIO UART console output from kernel & user space
// - Verifies:
//     1. Linux head.S -> paging_init enabling TTBR0/TTBR1 + TTBCR.N=1 high-half
//        0xC000_0000 kernel virtual execution & VBAR high virtual vectors
//     2. Periodic Tick Timer IRQ -> INTC -> SRS/CPS/RFE kernel IRQ handling
//     3. Drop to MODE_USR @ 0x0040_0000 (/init) + TPIDRURO TLS + SVC syscalls
//     4. Copy-on-Write (COW) read-only user page Data Abort -> page copy ->
//        PTE remap + DCCMVAC + TLBIMVA -> faulting STR clean re-execution!
//     5. Lazy VFPv3-D16 context switch: FPEXC.EN=0 -> user VFP traps to MODE_UND
//        -> kernel enables FPEXC.EN=1, restores VFP state via VLDMIA, re-executes!
//     6. LDREX / STREX / CLREX atomic spinlock & contended reservation clearing!
////////////////////////////////////////////////////////////////////////////////

module tb_max9_zynq_linux;

    localparam string HEX_FILE = "sw/linux_boot_test.hex";

    logic        clk   = 1'b0;
    logic        rst_n = 1'b0;
    always #10 clk = ~clk; // 50 MHz FCLK_CLK0

    // 64-bit AXI3 S_AXI_HP0 Interconnect Wires
    logic [5:0]  awid, wid, bid, arid, rid;
    logic [31:0] awaddr, araddr;
    logic [3:0]  awlen, arlen, awcache, arcache, awqos, arqos;
    logic [2:0]  awsize, arsize, awprot, arprot;
    logic [1:0]  awburst, arburst, awlock, arlock, bresp, rresp;
    logic        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    logic        arvalid, arready, rlast, rvalid, rready;
    logic [63:0] wdata, rdata;
    logic [7:0]  wstrb;

    logic        uart_tx;
    logic        sim_uart_valid;
    logic [7:0]  sim_uart_byte;
    logic [31:0] soc_boot_stage, soc_pass_magic;
    logic        soc_linux_pass;

    max9_zynq_linux_soc #(
        .PATENT_EPOCH   (2026),
        .RESET_PC       (32'h1000_0000),
        .CLK_FREQ_HZ    (50_000_000),
        .UART_BAUD_RATE (12_500_000)
    ) dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .m_axi_hp0_awid    (awid),
        .m_axi_hp0_awaddr  (awaddr),
        .m_axi_hp0_awlen   (awlen),
        .m_axi_hp0_awsize  (awsize),
        .m_axi_hp0_awburst (awburst),
        .m_axi_hp0_awlock  (awlock),
        .m_axi_hp0_awcache (awcache),
        .m_axi_hp0_awprot  (awprot),
        .m_axi_hp0_awqos   (awqos),
        .m_axi_hp0_awvalid (awvalid),
        .m_axi_hp0_awready (awready),
        .m_axi_hp0_wid     (wid),
        .m_axi_hp0_wdata   (wdata),
        .m_axi_hp0_wstrb   (wstrb),
        .m_axi_hp0_wlast   (wlast),
        .m_axi_hp0_wvalid  (wvalid),
        .m_axi_hp0_wready  (wready),
        .m_axi_hp0_bid     (bid),
        .m_axi_hp0_bresp   (bresp),
        .m_axi_hp0_bvalid  (bvalid),
        .m_axi_hp0_bready  (bready),
        .m_axi_hp0_arid    (arid),
        .m_axi_hp0_araddr  (araddr),
        .m_axi_hp0_arlen   (arlen),
        .m_axi_hp0_arsize  (arsize),
        .m_axi_hp0_arburst (arburst),
        .m_axi_hp0_arlock  (arlock),
        .m_axi_hp0_arcache (arcache),
        .m_axi_hp0_arprot  (arprot),
        .m_axi_hp0_arqos   (arqos),
        .m_axi_hp0_arvalid (arvalid),
        .m_axi_hp0_arready (arready),
        .m_axi_hp0_rid     (rid),
        .m_axi_hp0_rdata   (rdata),
        .m_axi_hp0_rresp   (rresp),
        .m_axi_hp0_rlast   (rlast),
        .m_axi_hp0_rvalid  (rvalid),
        .m_axi_hp0_rready  (rready),
        .uart_tx           (uart_tx),
        .uart_rx           (1'b1),
        .sim_uart_valid    (sim_uart_valid),
        .sim_uart_byte     (sim_uart_byte),
        .soc_boot_stage    (soc_boot_stage),
        .soc_pass_magic    (soc_pass_magic),
        .soc_linux_pass    (soc_linux_pass)
    );

    // =========================================================================
    // Zynq PS7 S_AXI_HP0 DDR3 Memory Model (4MB active slice of 64MB 0x1000_0000+)
    // =========================================================================
    localparam int DDR_WORDS32 = 1024 * 1024; // 4 MB = 1,048,576 x 32-bit words
    logic [31:0] ddr_mem32 [0:DDR_WORDS32-1];

    initial begin
        for (int i = 0; i < DDR_WORDS32; i++) ddr_mem32[i] = 32'd0;
        $readmemh(HEX_FILE, ddr_mem32);
    end

    // AXI3 Read Channel Responder (models multi-cycle PS DDR3 HP0 latency + bursts)
    typedef enum logic [1:0] { R_IDLE = 2'd0, R_LAT = 2'd1, R_DATA = 2'd2 } r_state_e;
    r_state_e    r_st;
    logic [31:0] r_addr_q;
    logic [3:0]  r_len_q;
    logic [5:0]  r_id_q;
    logic [1:0]  r_wait_q;

    // AXI3 Write Channel Responder
    typedef enum logic [1:0] { W_IDLE = 2'd0, W_RESP = 2'd1 } w_state_e;
    w_state_e    w_st;
    logic [5:0]  w_id_q;

    assign arready = (r_st == R_IDLE);
    assign awready = (w_st == W_IDLE);
    assign wready  = (w_st == W_IDLE);
    assign rresp   = 2'b00; // OKAY
    assign bresp   = 2'b00; // OKAY

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_st     <= R_IDLE;
            r_addr_q <= 32'd0;
            r_len_q  <= 4'd0;
            r_id_q   <= 6'd0;
            r_wait_q <= 2'd0;
            rvalid   <= 1'b0;
            rlast    <= 1'b0;
            rid      <= 6'd0;
            rdata    <= 64'd0;

            w_st     <= W_IDLE;
            w_id_q   <= 6'd0;
            bvalid   <= 1'b0;
            bid      <= 6'd0;
        end else begin
            // Read FSM (2-cycle PS7 HP0 latency + burst beats)
            case (r_st)
                R_IDLE: begin
                    rvalid <= 1'b0;
                    rlast  <= 1'b0;
                    if (arvalid && arready) begin
                        r_addr_q <= {araddr[31:3], 3'b000};
                        r_len_q  <= arlen;
                        r_id_q   <= arid;
                        r_wait_q <= 2'd1;
                        r_st     <= R_LAT;
                    end
                end
                R_LAT: begin
                    if (r_wait_q == 2'd0) begin
                        logic [19:0] idx_lo, idx_hi;
                        idx_lo = r_addr_q[21:2];
                        idx_hi = r_addr_q[21:2] + 20'd1;
                        rdata  <= {ddr_mem32[idx_hi], ddr_mem32[idx_lo]};
                        rid    <= r_id_q;
                        rvalid <= 1'b1;
                        rlast  <= (r_len_q == 4'd0);
                        r_st   <= R_DATA;
                    end else begin
                        r_wait_q <= r_wait_q - 2'd1;
                    end
                end
                R_DATA: begin
                    if (rvalid && rready) begin
                        if (r_len_q == 4'd0) begin
                            rvalid <= 1'b0;
                            rlast  <= 1'b0;
                            r_st   <= R_IDLE;
                        end else begin
                            logic [31:0] nxt_a;
                            logic [19:0] idx_lo, idx_hi;
                            nxt_a    = r_addr_q + 32'd8;
                            r_addr_q <= nxt_a;
                            r_len_q  <= r_len_q - 4'd1;
                            idx_lo   = nxt_a[21:2];
                            idx_hi   = nxt_a[21:2] + 20'd1;
                            rdata    <= {ddr_mem32[idx_hi], ddr_mem32[idx_lo]};
                            rlast    <= (r_len_q == 4'd1);
                        end
                    end
                end
                default: r_st <= R_IDLE;
            endcase

            // Write FSM (64-bit byte-strobed write into PS DDR3 slice 0x1000_0000+)
            case (w_st)
                W_IDLE: begin
                    if (awvalid && wvalid) begin
                        logic [19:0] widx_lo, widx_hi;
                        if (awaddr[31:26] != 6'b0001_00) begin
                            $display("[TB ERROR] AXI write escaped 64MB PS DDR3 window: 0x%08x!", awaddr);
                            $finish;
                        end
                        widx_lo = {awaddr[21:3], 1'b0};
                        widx_hi = {awaddr[21:3], 1'b1};
                        if (wstrb[0]) ddr_mem32[widx_lo][7:0]   <= wdata[7:0];
                        if (wstrb[1]) ddr_mem32[widx_lo][15:8]  <= wdata[15:8];
                        if (wstrb[2]) ddr_mem32[widx_lo][23:16] <= wdata[23:16];
                        if (wstrb[3]) ddr_mem32[widx_lo][31:24] <= wdata[31:24];
                        if (wstrb[4]) ddr_mem32[widx_hi][7:0]   <= wdata[39:32];
                        if (wstrb[5]) ddr_mem32[widx_hi][15:8]  <= wdata[47:40];
                        if (wstrb[6]) ddr_mem32[widx_hi][23:16] <= wdata[55:48];
                        if (wstrb[7]) ddr_mem32[widx_hi][31:24] <= wdata[63:56];
                        bid    <= awid;
                        bvalid <= 1'b1;
                        w_st   <= W_RESP;
                    end
                end
                W_RESP: begin
                    if (bvalid && bready) begin
                        bvalid <= 1'b0;
                        w_st   <= W_IDLE;
                    end
                end
            endcase
        end
    end

    // Live 16550A Console Line Printer
    string console_line = "";
    always @(posedge clk) begin
        if (rst_n && sim_uart_valid) begin
            if (sim_uart_byte == 8'h0A) begin
                $display("[UART0 ttyS0] %s", console_line);
                console_line = "";
            end else if (sim_uart_byte != 8'h0D) begin
                console_line = {console_line, string'(sim_uart_byte)};
            end
        end
    end

    initial begin
        $display("========================================================================");
        $display(" Max9 + Zynq S_AXI_HP0 (64MB PS DDR3) Linux Boot & VMM Acceptance (xsim)");
        $display("========================================================================");
        rst_n = 1'b0;
        repeat (8) @(posedge clk);
        rst_n = 1'b1;

        for (int cyc = 0; cyc < 600000; cyc++) begin
            @(posedge clk);
            if (soc_linux_pass) begin
                repeat (10) @(posedge clk);
                $display("------------------------------------------------------------------------");
                $display("[PASS] Max9 Linux SoC Acceptance Reached 0x%08x ('LNX9') at cycle %0d!", soc_pass_magic, cyc);
                $display("       Boot StageMask : 0x%08x", soc_boot_stage);
                $display("       Perf Cycles    : %0d", dut.perf_cycles);
                $display("       Perf InstRet   : %0d", dut.perf_instret);
                $display("       2-Wide Retires : %0d pairs", dut.perf_dual_retires);
                $display("       OoO Bypasses   : %0d", dut.perf_ooo_execs);
                $display("       2-Lvl PTW Walks: %0d", dut.perf_tlb_walks);
                $display("       gshare BP Hits : %0d", dut.perf_bp_hits);
                $display("========================================================================");
                $finish;
            end
            if (soc_pass_magic == 32'hDEAD_BEEF) begin
                $display("[FAIL] Kernel reported failure at Boot Stage 0x%08x (PC=0x%08x CPSR=0x%08x DFSR=0x%08x DFAR=0x%08x)!",
                         soc_boot_stage, dut.dbg_pc, dut.dbg_cpsr, dut.dbg_dfsr, dut.dbg_dfar);
                $finish;
            end
        end

        $display("[TIMEOUT] Simulation timed out! Stage=0x%08x PC=0x%08x CPSR=0x%08x IFSR=0x%08x IFAR=0x%08x DFSR=0x%08x DFAR=0x%08x",
                 soc_boot_stage, dut.dbg_pc, dut.dbg_cpsr, dut.u_max9.cp15_ifsr, dut.u_max9.cp15_ifar, dut.dbg_dfsr, dut.dbg_dfar);
        $finish;
    end

endmodule
