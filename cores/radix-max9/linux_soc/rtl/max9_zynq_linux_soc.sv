`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// max9_zynq_linux_soc.sv
// Synthesizable Zynq-7020 (xc7z020clg400-2) Linux Boot SoC for Max9
//
// Architecture:
// - CPU: Max9 (2-Wide Superscalar OoO ARMv7-A + VMSAv7 MMU + VFPv3-D16)
// - Main Memory: 64MB Zynq PS DDR3 @ PA 0x1000_0000..0x13FF_FFFF via 64-bit
//   AXI3 Master (M_AXI_HP0 -> processing_system7_0/S_AXI_HP0), hardware-clamped
//   to the 64MB partition so PL cannot overwrite PS memory outside [256M..320M).
// - MMIO Peripherals (PA 0xF000_0000..0xF000_3FFF, mapped to VA 0xFF00_0000+):
//     * 0xF000_0000 : 16550A (ns16550a reg-shift=2) / ULite Console UART (IRQ 1)
//     * 0xF000_1000 : 64-bit Clocksource + Periodic Tick Timer (IRQ 0)
//     * 0xF000_2000 : Single-Core Lightweight Interrupt Controller (INTC)
//     * 0xF000_3000 : SoC Boot Stage, Hardware PMU Counters & Verification Status
////////////////////////////////////////////////////////////////////////////////

module max9_zynq_linux_soc #(
    parameter int          PATENT_EPOCH   = 2026,
    parameter logic [31:0] RESET_PC       = 32'h1000_0000,
    parameter int          CLK_FREQ_HZ    = 50_000_000,
    parameter int          UART_BAUD_RATE = 115_200
)(
    input  logic        clk,
    input  logic        rst_n,

    // =========================================================================
    // Zynq-7020 PS7 S_AXI_HP0 64-bit AXI3 Master Interface (64MB PS DDR3)
    // =========================================================================
    output logic [5:0]  m_axi_hp0_awid,
    output logic [31:0] m_axi_hp0_awaddr,
    output logic [3:0]  m_axi_hp0_awlen,
    output logic [2:0]  m_axi_hp0_awsize,
    output logic [1:0]  m_axi_hp0_awburst,
    output logic [1:0]  m_axi_hp0_awlock,
    output logic [3:0]  m_axi_hp0_awcache,
    output logic [2:0]  m_axi_hp0_awprot,
    output logic [3:0]  m_axi_hp0_awqos,
    output logic        m_axi_hp0_awvalid,
    input  logic        m_axi_hp0_awready,

    output logic [5:0]  m_axi_hp0_wid,
    output logic [63:0] m_axi_hp0_wdata,
    output logic [7:0]  m_axi_hp0_wstrb,
    output logic        m_axi_hp0_wlast,
    output logic        m_axi_hp0_wvalid,
    input  logic        m_axi_hp0_wready,

    input  logic [5:0]  m_axi_hp0_bid,
    input  logic [1:0]  m_axi_hp0_bresp,
    input  logic        m_axi_hp0_bvalid,
    output logic        m_axi_hp0_bready,

    output logic [5:0]  m_axi_hp0_arid,
    output logic [31:0] m_axi_hp0_araddr,
    output logic [3:0]  m_axi_hp0_arlen,
    output logic [2:0]  m_axi_hp0_arsize,
    output logic [1:0]  m_axi_hp0_arburst,
    output logic [1:0]  m_axi_hp0_arlock,
    output logic [3:0]  m_axi_hp0_arcache,
    output logic [2:0]  m_axi_hp0_arprot,
    output logic [3:0]  m_axi_hp0_arqos,
    output logic        m_axi_hp0_arvalid,
    input  logic        m_axi_hp0_arready,

    input  logic [5:0]  m_axi_hp0_rid,
    input  logic [63:0] m_axi_hp0_rdata,
    input  logic [1:0]  m_axi_hp0_rresp,
    input  logic        m_axi_hp0_rlast,
    input  logic        m_axi_hp0_rvalid,
    output logic        m_axi_hp0_rready,

    // =========================================================================
    // External Console UART & Status Outputs
    // =========================================================================
    output logic        uart_tx,
    input  logic        uart_rx,

    // Instant simulation / trace tap for console output & acceptance status
    output logic        sim_uart_valid,
    output logic [7:0]  sim_uart_byte,
    output logic [31:0] soc_boot_stage,
    output logic [31:0] soc_pass_magic,
    output logic        soc_linux_pass
);

    // =========================================================================
    // 1. Max9 Core Signals
    // =========================================================================
    logic        ibus_req, ibus_ready;
    logic [31:0] ibus_paddr, ibus_rdata0, ibus_rdata1;

    logic [31:0] dbus_rpaddr, dbus_paddr, dbus_wdata, dbus_rdata;
    logic        dbus_req, dbus_we, dbus_ready;
    logic [3:0]  dbus_be;

    logic        core_irq;
    logic [31:0] dbg_pc, dbg_cpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3;
    logic [31:0] dbg_s0, dbg_s1, dbg_s2, dbg_dfsr, dbg_dfar;
    logic [31:0] perf_cycles, perf_instret, perf_dual_retires, perf_ooo_execs, perf_bp_hits, perf_tlb_walks;

    max9_core #(
        .PATENT_EPOCH(PATENT_EPOCH),
        .RESET_PC    (RESET_PC)
    ) u_max9 (
        .clk               (clk),
        .rst_n             (rst_n),
        .ibus_req          (ibus_req),
        .ibus_paddr        (ibus_paddr),
        .ibus_ready        (ibus_ready),
        .ibus_rdata0       (ibus_rdata0),
        .ibus_rdata1       (ibus_rdata1),
        .dbus_rpaddr       (dbus_rpaddr),
        .dbus_req          (dbus_req),
        .dbus_we           (dbus_we),
        .dbus_be           (dbus_be),
        .dbus_paddr        (dbus_paddr),
        .dbus_wdata        (dbus_wdata),
        .dbus_ready        (dbus_ready),
        .dbus_rdata        (dbus_rdata),
        .ext_irq           (core_irq),
        .ext_fiq           (1'b0),
        .dbg_pc            (dbg_pc),
        .dbg_cpsr          (dbg_cpsr),
        .dbg_r0            (dbg_r0),
        .dbg_r1            (dbg_r1),
        .dbg_r2            (dbg_r2),
        .dbg_r3            (dbg_r3),
        .dbg_s0            (dbg_s0),
        .dbg_s1            (dbg_s1),
        .dbg_s2            (dbg_s2),
        .dbg_dfsr          (dbg_dfsr),
        .dbg_dfar          (dbg_dfar),
        .perf_cycles       (perf_cycles),
        .perf_instret      (perf_instret),
        .perf_dual_retires (perf_dual_retires),
        .perf_ooo_execs    (perf_ooo_execs),
        .perf_bp_hits      (perf_bp_hits),
        .perf_tlb_walks    (perf_tlb_walks)
    );

    // =========================================================================
    // 2. MMIO Decode vs 64MB PS DDR3 Decode
    // =========================================================================
    logic dbus_is_mmio;
    assign dbus_is_mmio = (dbus_paddr[31:28] == 4'hF);

    // Hardware clamp to 64MB PS DDR3 partition [0x1000_0000 .. 0x13FF_FFFF]
    function automatic logic [31:0] clamp_ddr_64m(input logic [31:0] pa);
        return {6'b0001_00, pa[25:3], 3'b000};
    endfunction

    // =========================================================================
    // 3. Peripherals: 16550A/ULite UART, 64-bit Timer, Single-Core INTC, Status
    // =========================================================================
    localparam int UART_DIV = (CLK_FREQ_HZ / UART_BAUD_RATE) > 1 ? (CLK_FREQ_HZ / UART_BAUD_RATE) : 2;

    logic [7:0]  uart_ier, uart_lcr, uart_mcr, uart_scr, uart_dll, uart_dlm;
    logic [9:0]  uart_tx_shift;
    logic [3:0]  uart_tx_bits;
    logic [15:0] uart_tx_baud_cnt;
    logic        uart_thre_irq_pend;

    // 64-bit Monotonic Timer & Periodic Tick Generator
    logic [63:0] timer_cnt64;
    logic [31:0] timer_load, timer_down;
    logic [2:0]  timer_ctrl; // [0]=en, [1]=periodic, [2]=irq_en
    logic        timer_irq_pend;

    // Lightweight Single-Core Interrupt Controller
    logic [3:0]  intc_enable;
    logic        intc_sw_irq;
    logic [3:0]  intc_raw_pend, intc_masked;

    assign intc_raw_pend = {1'b0, intc_sw_irq, (uart_ier[1] & uart_thre_irq_pend), (timer_ctrl[2] & timer_irq_pend)};
    assign intc_masked   = intc_raw_pend & intc_enable;
    assign core_irq      = |intc_masked;

    // Verification & Boot Telemetry Registers
    logic [31:0] reg_boot_stage;
    logic [31:0] reg_pass_magic;
    logic [31:0] reg_scratch0, reg_scratch1;

    assign soc_boot_stage = reg_boot_stage;
    assign soc_pass_magic = reg_pass_magic;
    assign soc_linux_pass = (reg_pass_magic == 32'h4C4E_5839); // "LNX9"
    assign uart_tx        = (uart_tx_bits == 4'd0) ? 1'b1 : uart_tx_shift[0];

    logic        mmio_ack_q;
    logic [31:0] mmio_rdata_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            uart_ier           <= 8'h00;
            uart_lcr           <= 8'h03; // 8N1
            uart_mcr           <= 8'h00;
            uart_scr           <= 8'h00;
            uart_dll           <= 8'h1B;
            uart_dlm           <= 8'h00;
            uart_tx_shift      <= 10'h3FF;
            uart_tx_bits       <= 4'd0;
            uart_tx_baud_cnt   <= 16'd0;
            uart_thre_irq_pend <= 1'b0;
            sim_uart_valid     <= 1'b0;
            sim_uart_byte      <= 8'h00;

            timer_cnt64        <= 64'd0;
            timer_load         <= 32'd50_000;
            timer_down         <= 32'd50_000;
            timer_ctrl         <= 3'b000;
            timer_irq_pend     <= 1'b0;

            intc_enable        <= 4'b0000;
            intc_sw_irq        <= 1'b0;

            reg_boot_stage     <= 32'd0;
            reg_pass_magic     <= 32'd0;
            reg_scratch0       <= 32'd0;
            reg_scratch1       <= 32'd0;

            mmio_ack_q         <= 1'b0;
            mmio_rdata_q       <= 32'd0;
        end else begin
            sim_uart_valid <= 1'b0;
            mmio_ack_q     <= 1'b0;

            // Free-running 64-bit clocksource & tick countdown
            timer_cnt64 <= timer_cnt64 + 64'd1;
            if (timer_ctrl[0]) begin
                if (timer_down <= 32'd1) begin
                    timer_irq_pend <= 1'b1;
                    if (timer_ctrl[1])
                        timer_down <= (timer_load == 32'd0) ? 32'd1 : timer_load;
                    else
                        timer_ctrl[0] <= 1'b0;
                end else begin
                    timer_down <= timer_down - 32'd1;
                end
            end

            // Hardware UART TX baud shifter
            if (uart_tx_bits != 4'd0) begin
                if (uart_tx_baud_cnt == 16'd0) begin
                    uart_tx_shift    <= {1'b1, uart_tx_shift[9:1]};
                    uart_tx_bits     <= uart_tx_bits - 4'd1;
                    uart_tx_baud_cnt <= UART_DIV[15:0] - 16'd1;
                end else begin
                    uart_tx_baud_cnt <= uart_tx_baud_cnt - 16'd1;
                end
            end

            // Single-cycle MMIO Bus Access
            if (dbus_req && dbus_is_mmio && !mmio_ack_q) begin
                mmio_ack_q   <= 1'b1;
                mmio_rdata_q <= 32'd0;

                case (dbus_paddr[15:12])
                    // 0xF000_0xxx: 16550A (reg-shift=2) + UARTLite Console
                    4'h0: begin
                        if (dbus_we) begin
                            case (dbus_paddr[5:2])
                                4'h0: begin // THR / DLL
                                    if (uart_lcr[7]) begin
                                        uart_dll <= dbus_wdata[7:0];
                                    end else begin
                                        sim_uart_valid     <= 1'b1;
                                        sim_uart_byte      <= dbus_wdata[7:0];
                                        uart_thre_irq_pend <= 1'b1;
                                        if (uart_tx_bits == 4'd0) begin
                                            uart_tx_shift    <= {1'b1, dbus_wdata[7:0], 1'b0};
                                            uart_tx_bits     <= 4'd10;
                                            uart_tx_baud_cnt <= UART_DIV[15:0] - 16'd1;
                                        end
                                    end
                                end
                                4'h1: begin // IER / DLM
                                    if (uart_lcr[7]) uart_dlm <= dbus_wdata[7:0];
                                    else begin
                                        uart_ier <= dbus_wdata[7:0];
                                        if (dbus_wdata[1]) uart_thre_irq_pend <= 1'b1;
                                    end
                                end
                                4'h3: uart_lcr <= dbus_wdata[7:0];
                                4'h4: uart_mcr <= dbus_wdata[7:0];
                                4'h7: uart_scr <= dbus_wdata[7:0];
                                4'h9: begin // UARTLite TX FIFO alias (0x24)
                                    sim_uart_valid <= 1'b1;
                                    sim_uart_byte  <= dbus_wdata[7:0];
                                end
                                default: ;
                            endcase
                        end else begin
                            case (dbus_paddr[5:2])
                                4'h0: mmio_rdata_q <= uart_lcr[7] ? {24'd0, uart_dll} : 32'd0;
                                4'h1: mmio_rdata_q <= uart_lcr[7] ? {24'd0, uart_dlm} : {24'd0, uart_ier};
                                4'h2: begin // IIR (reading IIR clears THRE interrupt per 16550A spec)
                                    mmio_rdata_q       <= (uart_ier[1] && uart_thre_irq_pend) ? 32'h0000_0002 : 32'h0000_0001;
                                    uart_thre_irq_pend <= 1'b0;
                                end
                                4'h3: mmio_rdata_q <= {24'd0, uart_lcr};
                                4'h4: mmio_rdata_q <= {24'd0, uart_mcr};
                                4'h5: mmio_rdata_q <= 32'h0000_0060; // LSR: THRE=1, TEMT=1 (always ready for console output)
                                4'h6: mmio_rdata_q <= 32'h0000_00B0; // MSR: CTS/DSR/DCD
                                4'h7: mmio_rdata_q <= {24'd0, uart_scr};
                                4'hA: mmio_rdata_q <= 32'h0000_0004; // UARTLite STAT: TX_EMPTY=1
                                default: mmio_rdata_q <= 32'd0;
                            endcase
                        end
                    end

                    // 0xF000_1xxx: 64-bit Clocksource & Tick Timer
                    4'h1: begin
                        if (dbus_we) begin
                            case (dbus_paddr[5:2])
                                4'h2: begin
                                    timer_load <= dbus_wdata;
                                    timer_down <= (dbus_wdata == 32'd0) ? 32'd1 : dbus_wdata;
                                end
                                4'h3: begin
                                    timer_ctrl <= dbus_wdata[2:0];
                                    if (dbus_wdata[0] && !timer_ctrl[0])
                                        timer_down <= (timer_load == 32'd0) ? 32'd1 : timer_load;
                                end
                                4'h4: if (dbus_wdata[0]) timer_irq_pend <= 1'b0; // W1C
                                default: ;
                            endcase
                        end else begin
                            case (dbus_paddr[5:2])
                                4'h0: mmio_rdata_q <= timer_cnt64[31:0];
                                4'h1: mmio_rdata_q <= timer_cnt64[63:32];
                                4'h2: mmio_rdata_q <= timer_load;
                                4'h3: mmio_rdata_q <= {29'd0, timer_ctrl};
                                4'h4: mmio_rdata_q <= {31'd0, timer_irq_pend};
                                4'h5: mmio_rdata_q <= timer_down;
                                default: mmio_rdata_q <= 32'd0;
                            endcase
                        end
                    end

                    // 0xF000_2xxx: Lightweight Single-Core Interrupt Controller
                    4'h2: begin
                        if (dbus_we) begin
                            case (dbus_paddr[5:2])
                                4'h1: intc_enable <= dbus_wdata[3:0];
                                4'h4: intc_sw_irq <= dbus_wdata[0];
                                default: ;
                            endcase
                        end else begin
                            case (dbus_paddr[5:2])
                                4'h0: mmio_rdata_q <= {28'd0, intc_raw_pend};
                                4'h1: mmio_rdata_q <= {28'd0, intc_enable};
                                4'h2: mmio_rdata_q <= {28'd0, intc_masked};
                                4'h3: begin
                                    if (intc_masked[0])      mmio_rdata_q <= 32'd0; // IRQ 0: Timer
                                    else if (intc_masked[1]) mmio_rdata_q <= 32'd1; // IRQ 1: UART
                                    else if (intc_masked[2]) mmio_rdata_q <= 32'd2; // IRQ 2: SWI
                                    else                     mmio_rdata_q <= 32'hFFFF_FFFF;
                                end
                                4'h4: mmio_rdata_q <= {31'd0, intc_sw_irq};
                                default: mmio_rdata_q <= 32'd0;
                            endcase
                        end
                    end

                    // 0xF000_3xxx: Boot Stage, PMU Telemetry & Verification Status
                    4'h3: begin
                        if (dbus_we) begin
                            case (dbus_paddr[5:2])
                                4'h0: reg_boot_stage <= dbus_wdata;
                                4'h1: reg_pass_magic <= dbus_wdata;
                                4'h8: reg_scratch0   <= dbus_wdata;
                                4'h9: reg_scratch1   <= dbus_wdata;
                                default: ;
                            endcase
                        end else begin
                            case (dbus_paddr[5:2])
                                4'h0: mmio_rdata_q <= reg_boot_stage;
                                4'h1: mmio_rdata_q <= reg_pass_magic;
                                4'h2: mmio_rdata_q <= perf_cycles;
                                4'h3: mmio_rdata_q <= perf_instret;
                                4'h4: mmio_rdata_q <= perf_dual_retires;
                                4'h5: mmio_rdata_q <= perf_ooo_execs;
                                4'h6: mmio_rdata_q <= perf_tlb_walks;
                                4'h7: mmio_rdata_q <= perf_bp_hits;
                                4'h8: mmio_rdata_q <= reg_scratch0;
                                4'h9: mmio_rdata_q <= reg_scratch1;
                                default: mmio_rdata_q <= 32'd0;
                            endcase
                        end
                    end

                    default: mmio_rdata_q <= 32'd0;
                endcase
            end
        end
    end

    // =========================================================================
    // 4. Unified Arbiter & 64-bit AXI3 Master Bridge to Zynq S_AXI_HP0 DDR3
    //    (D-Bus has priority over I-Bus to prevent PTW / Store deadlocks!)
    // =========================================================================
    typedef enum logic [2:0] {
        AXI_IDLE   = 3'd0,
        AXI_D_AW_W = 3'd1,
        AXI_D_B    = 3'd2,
        AXI_D_AR   = 3'd3,
        AXI_D_R    = 3'd4,
        AXI_I_AR   = 3'd5,
        AXI_I_R    = 3'd6
    } axi_fsm_e;

    axi_fsm_e    axi_state;
    logic        aw_sent, w_sent;
    logic [31:0] req_ipaddr_q;
    logic        req_i_cross8_q;
    logic        i_beat_idx;
    logic [31:0] i_first_word_q;

    // 1-Line 64-bit Fetch Holding Buffer (eliminates stale/lost fetch pulses!)
    logic        ibuf_valid;
    logic [31:0] ibuf_paddr;
    logic [31:0] ibuf_d0, ibuf_d1;

    logic        axi_d_ack_q;
    logic [31:0] axi_d_rdata_q;

    // Fixed AXI3 Attributes for Normal Cacheable DDR3 Memory via S_AXI_HP0
    assign m_axi_hp0_awid    = 6'd0;
    assign m_axi_hp0_awlen   = 4'd0;      // 1-beat 64-bit write
    assign m_axi_hp0_awsize  = 3'b011;    // 8 bytes (64-bit bus)
    assign m_axi_hp0_awburst = 2'b01;     // INCR
    assign m_axi_hp0_awlock  = 2'b00;
    assign m_axi_hp0_awcache = 4'b0011;   // Normal Non-cacheable Bufferable / DDR3 coherent
    assign m_axi_hp0_awprot  = 3'b000;
    assign m_axi_hp0_awqos   = 4'd0;
    assign m_axi_hp0_wid     = 6'd0;
    assign m_axi_hp0_wlast   = 1'b1;

    assign m_axi_hp0_arid    = 6'd0;
    assign m_axi_hp0_arsize  = 3'b011;    // 8 bytes (64-bit bus)
    assign m_axi_hp0_arburst = 2'b01;     // INCR
    assign m_axi_hp0_arlock  = 2'b00;
    assign m_axi_hp0_arcache = 4'b0011;
    assign m_axi_hp0_arprot  = 3'b000;
    assign m_axi_hp0_arqos   = 4'd0;

    assign ibus_ready  = ibuf_valid && (ibuf_paddr == ibus_paddr) && !(dbus_req && dbus_we && !dbus_is_mmio);
    assign ibus_rdata0 = ibuf_d0;
    assign ibus_rdata1 = ibuf_d1;

    assign dbus_ready  = dbus_is_mmio ? mmio_ack_q   : axi_d_ack_q;
    assign dbus_rdata  = dbus_is_mmio ? mmio_rdata_q : axi_d_rdata_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            axi_state         <= AXI_IDLE;
            aw_sent           <= 1'b0;
            w_sent            <= 1'b0;
            req_ipaddr_q      <= 32'd0;
            req_i_cross8_q    <= 1'b0;
            i_beat_idx        <= 1'b0;
            i_first_word_q    <= 32'd0;
            ibuf_valid        <= 1'b0;
            ibuf_paddr        <= 32'd0;
            ibuf_d0           <= 32'd0;
            ibuf_d1           <= 32'd0;
            axi_d_ack_q       <= 1'b0;
            axi_d_rdata_q     <= 32'd0;
            m_axi_hp0_awaddr  <= 32'd0;
            m_axi_hp0_awvalid <= 1'b0;
            m_axi_hp0_wdata   <= 64'd0;
            m_axi_hp0_wstrb   <= 8'd0;
            m_axi_hp0_wvalid  <= 1'b0;
            m_axi_hp0_bready  <= 1'b0;
            m_axi_hp0_araddr  <= 32'd0;
            m_axi_hp0_arlen   <= 4'd0;
            m_axi_hp0_arvalid <= 1'b0;
            m_axi_hp0_rready  <= 1'b0;
        end else begin
            axi_d_ack_q <= 1'b0;

            // Invalidate 1-line fetch buffer on any DDR write (self-modifying code / zImage unpack / COW copy!)
            if (dbus_req && dbus_we && !dbus_is_mmio)
                ibuf_valid <= 1'b0;

            case (axi_state)
                AXI_IDLE: begin
                    if (dbus_req && !dbus_is_mmio && !axi_d_ack_q) begin
                        if (dbus_we) begin
                            m_axi_hp0_awaddr  <= clamp_ddr_64m(dbus_paddr);
                            m_axi_hp0_awvalid <= 1'b1;
                            m_axi_hp0_wdata   <= {dbus_wdata, dbus_wdata};
                            m_axi_hp0_wstrb   <= dbus_paddr[2] ? {dbus_be, 4'b0000} : {4'b0000, dbus_be};
                            m_axi_hp0_wvalid  <= 1'b1;
                            aw_sent           <= 1'b0;
                            w_sent            <= 1'b0;
                            axi_state         <= AXI_D_AW_W;
                        end else begin
                            m_axi_hp0_araddr  <= clamp_ddr_64m(dbus_paddr);
                            m_axi_hp0_arlen   <= 4'd0;
                            m_axi_hp0_arvalid <= 1'b1;
                            axi_state         <= AXI_D_AR;
                        end
                    end else if (ibus_req && !(ibuf_valid && ibuf_paddr == ibus_paddr)) begin
                        req_ipaddr_q      <= ibus_paddr;
                        req_i_cross8_q    <= ibus_paddr[2]; // 1 if word0 is at +4 and word1 is at +8!
                        i_beat_idx        <= 1'b0;
                        m_axi_hp0_araddr  <= clamp_ddr_64m(ibus_paddr);
                        m_axi_hp0_arlen   <= ibus_paddr[2] ? 4'd1 : 4'd0; // 2 beats only if crossing 64-bit boundary
                        m_axi_hp0_arvalid <= 1'b1;
                        axi_state         <= AXI_I_AR;
                    end
                end

                AXI_D_AW_W: begin
                    if (m_axi_hp0_awvalid && m_axi_hp0_awready) begin
                        m_axi_hp0_awvalid <= 1'b0;
                        aw_sent           <= 1'b1;
                    end
                    if (m_axi_hp0_wvalid && m_axi_hp0_wready) begin
                        m_axi_hp0_wvalid <= 1'b0;
                        w_sent           <= 1'b1;
                    end
                    if ((aw_sent || (m_axi_hp0_awvalid && m_axi_hp0_awready)) &&
                        (w_sent  || (m_axi_hp0_wvalid  && m_axi_hp0_wready))) begin
                        m_axi_hp0_bready <= 1'b1;
                        axi_state        <= AXI_D_B;
                    end
                end

                AXI_D_B: begin
                    if (m_axi_hp0_bvalid && m_axi_hp0_bready) begin
                        m_axi_hp0_bready <= 1'b0;
                        axi_d_ack_q      <= 1'b1;
                        axi_state        <= AXI_IDLE;
                    end
                end

                AXI_D_AR: begin
                    if (m_axi_hp0_arvalid && m_axi_hp0_arready) begin
                        m_axi_hp0_arvalid <= 1'b0;
                        m_axi_hp0_rready  <= 1'b1;
                        axi_state         <= AXI_D_R;
                    end
                end

                AXI_D_R: begin
                    if (m_axi_hp0_rvalid && m_axi_hp0_rready) begin
                        m_axi_hp0_rready <= 1'b0;
                        axi_d_rdata_q    <= dbus_paddr[2] ? m_axi_hp0_rdata[63:32] : m_axi_hp0_rdata[31:0];
                        axi_d_ack_q      <= 1'b1;
                        axi_state        <= AXI_IDLE;
                    end
                end

                AXI_I_AR: begin
                    if (m_axi_hp0_arvalid && m_axi_hp0_arready) begin
                        m_axi_hp0_arvalid <= 1'b0;
                        m_axi_hp0_rready  <= 1'b1;
                        axi_state         <= AXI_I_R;
                    end
                end

                AXI_I_R: begin
                    if (m_axi_hp0_rvalid && m_axi_hp0_rready) begin
                        if (!req_i_cross8_q) begin
                            // Aligned 64-bit fetch completed in a single beat!
                            m_axi_hp0_rready <= 1'b0;
                            ibuf_valid       <= 1'b1;
                            ibuf_paddr       <= req_ipaddr_q;
                            ibuf_d0          <= m_axi_hp0_rdata[31:0];
                            ibuf_d1          <= m_axi_hp0_rdata[63:32];
                            axi_state        <= AXI_IDLE;
                        end else if (!i_beat_idx) begin
                            i_first_word_q <= m_axi_hp0_rdata[63:32];
                            i_beat_idx     <= 1'b1;
                        end else begin
                            m_axi_hp0_rready <= 1'b0;
                            ibuf_valid       <= 1'b1;
                            ibuf_paddr       <= req_ipaddr_q;
                            ibuf_d0          <= i_first_word_q;
                            ibuf_d1          <= m_axi_hp0_rdata[31:0];
                            axi_state        <= AXI_IDLE;
                        end
                    end
                end

                default: axi_state <= AXI_IDLE;
            endcase
        end
    end

endmodule
