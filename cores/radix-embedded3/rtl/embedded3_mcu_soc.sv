`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// embedded3_mcu_soc.sv  —  Leg RISC ISA Open Source Project · Leg v7
// Radix-Embedded3 MCU system for running unmodified FreeRTOS (GCC/ARM_CM3 port)
//
//   0x0000_0000  ROM  16 KB  (even/odd word banks -> 1 fetch port per bank)
//   0x2000_0000  SRAM 16 KB  (byte-writable, async read)
//   0x4000_0000  Mailbox[0..31]   firmware -> JTAG telemetry
//   0x4000_1000  TMR0 LOAD / CTRL / COUNT   -> IRQ0 (ext_irq[0])
//   0x4000_1010  TMR1 LOAD / CTRL / COUNT   -> IRQ1 (ext_irq[1])
//   0x4000_1020  SoC cycle counter (RO)
//   0xE000_E000  PPB (SysTick / NVIC / SCB) is inside embedded3_core
////////////////////////////////////////////////////////////////////////////////

module embedded3_mcu_soc #(
    parameter int    PATENT_EPOCH = 2026,
    parameter int    ROM_WORDS    = 4096,
    parameter int    RAM_WORDS    = 4096,
    parameter string ROM_EVEN_HEX = "sw/freertos_demo/fw_even.hex",
    parameter string ROM_ODD_HEX  = "sw/freertos_demo/fw_odd.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    output logic        fw_pass,
    output logic        fw_fail,
    output logic        fw_running
);
    localparam int RA = $clog2(ROM_WORDS);   // ROM word-address bits
    localparam int MA = $clog2(RAM_WORDS);   // RAM word-address bits

    // ------------------------------------------------------------------
    // Memories
    // ------------------------------------------------------------------
    (* rom_style = "distributed" *) logic [31:0] rom_even [0:ROM_WORDS/2-1];
    (* rom_style = "distributed" *) logic [31:0] rom_odd  [0:ROM_WORDS/2-1];
    (* ram_style = "distributed" *) logic [31:0] ram      [0:RAM_WORDS-1];

    initial begin
        $readmemh(ROM_EVEN_HEX, rom_even);
        $readmemh(ROM_ODD_HEX,  rom_odd);
        for (int i = 0; i < RAM_WORDS; i++) ram[i] = 32'd0;
    end

    // ------------------------------------------------------------------
    // Core
    // ------------------------------------------------------------------
    logic [31:0] imem_addr, ilo, ihi;
    logic [31:0] draddr, daddr, dwdata, drdata;
    logic        dreq, dwe;
    logic [3:0]  dbe;
    logic [7:0]  ext_irq;
    logic [31:0] dbg_pc, dbg_xpsr, dbg_r0, dbg_r1, dbg_r2, dbg_r3, dbg_msp, dbg_psp;
    logic [31:0] perf_cycles, perf_instret, perf_irqs;

    embedded3_core #(.PATENT_EPOCH(PATENT_EPOCH), .INIT_VTOR(32'h0000_0000)) u_core (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_rdata_lo(ilo), .imem_rdata_hi(ihi),
        .dmem_raddr(draddr), .dmem_req(dreq), .dmem_we(dwe), .dmem_be(dbe),
        .dmem_addr(daddr), .dmem_wdata(dwdata), .dmem_rdata(drdata),
        .ext_irq(ext_irq),
        .dbg_pc(dbg_pc), .dbg_xpsr(dbg_xpsr), .dbg_r0(dbg_r0), .dbg_r1(dbg_r1),
        .dbg_r2(dbg_r2), .dbg_r3(dbg_r3), .dbg_msp(dbg_msp), .dbg_psp(dbg_psp),
        .perf_cycles(perf_cycles), .perf_instret(perf_instret), .perf_irqs(perf_irqs)
    );

    // ------------------------------------------------------------------
    // Instruction fetch: lo = word[iw], hi = word[iw+1], one read per bank
    // ------------------------------------------------------------------
    logic [RA-1:0] iw, iw1;
    logic [31:0]   e_rd, o_rd;
    assign iw   = imem_addr[RA+1:2];
    assign iw1  = iw + 1'b1;
    assign e_rd = rom_even[iw1[RA-1:1]];
    assign o_rd = rom_odd [iw [RA-1:1]];
    assign ilo  = iw[0] ? o_rd : e_rd;
    assign ihi  = iw[0] ? e_rd : o_rd;

    // ------------------------------------------------------------------
    // Peripherals
    // ------------------------------------------------------------------
    logic [31:0] mbox [0:31];
    logic [31:0] t0_load, t0_cnt, t1_load, t1_cnt, cyc;
    logic        t0_en, t1_en;

    // Data read (combinational, zero-wait)
    logic [RA-1:0] dw;
    logic [31:0]   rom_d, ram_d, per_d;
    assign dw    = draddr[RA+1:2];
    assign rom_d = dw[0] ? rom_odd[dw[RA-1:1]] : rom_even[dw[RA-1:1]];
    assign ram_d = ram[draddr[MA+1:2]];

    always_comb begin
        per_d = 32'd0;
        if (draddr[15:12] == 4'h0) begin
            per_d = mbox[draddr[6:2]];
        end else begin
            case (draddr[15:0])
                16'h1000: per_d = t0_load;
                16'h1004: per_d = {31'd0, t0_en};
                16'h1008: per_d = t0_cnt;
                16'h1010: per_d = t1_load;
                16'h1014: per_d = {31'd0, t1_en};
                16'h1018: per_d = t1_cnt;
                16'h1020: per_d = cyc;
                default:  per_d = 32'd0;
            endcase
        end
        case (draddr[31:28])
            4'h0:    drdata = rom_d;
            4'h2:    drdata = ram_d;
            4'h4:    drdata = per_d;
            default: drdata = 32'd0;
        endcase
    end

    // SRAM write port (no reset -> clean distributed-RAM inference)
    always_ff @(posedge clk) begin
        if (dreq && dwe && daddr[31:28] == 4'h2) begin
            if (dbe[0]) ram[daddr[MA+1:2]][7:0]   <= dwdata[7:0];
            if (dbe[1]) ram[daddr[MA+1:2]][15:8]  <= dwdata[15:8];
            if (dbe[2]) ram[daddr[MA+1:2]][23:16] <= dwdata[23:16];
            if (dbe[3]) ram[daddr[MA+1:2]][31:24] <= dwdata[31:24];
        end
    end

    // Peripheral registers + timers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i < 32; i++) mbox[i] <= 32'd0;
            t0_load <= 32'd0; t0_cnt <= 32'd0; t0_en <= 1'b0;
            t1_load <= 32'd0; t1_cnt <= 32'd0; t1_en <= 1'b0;
            cyc     <= 32'd0;
            ext_irq <= 8'd0;
        end else begin
            cyc     <= cyc + 32'd1;
            ext_irq <= 8'd0;

            if (t0_en) begin
                if (t0_cnt == 32'd0) begin t0_cnt <= t0_load; ext_irq[0] <= 1'b1; end
                else                       t0_cnt <= t0_cnt - 32'd1;
            end
            if (t1_en) begin
                if (t1_cnt == 32'd0) begin t1_cnt <= t1_load; ext_irq[1] <= 1'b1; end
                else                       t1_cnt <= t1_cnt - 32'd1;
            end

            if (dreq && dwe && daddr[31:28] == 4'h4) begin
                if (daddr[15:12] == 4'h0) begin
                    mbox[daddr[6:2]] <= dwdata;
                end else begin
                    case (daddr[15:0])
                        16'h1000: begin t0_load <= dwdata; t0_cnt <= dwdata; end
                        16'h1004: t0_en <= dwdata[0];
                        16'h1010: begin t1_load <= dwdata; t1_cnt <= dwdata; end
                        16'h1014: t1_en <= dwdata[0];
                        default: ;
                    endcase
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Status + JTAG telemetry
    // ------------------------------------------------------------------
    assign fw_pass    = (mbox[0] == 32'h5041_5353);          // "PASS"
    assign fw_fail    = (mbox[0][31:16] == 16'hFA11);
    assign fw_running = (mbox[0] == 32'h5255_4E21);          // "RUN!"

    always_comb begin
        case (mon_addr)
            6'h00: mon_rdata = 32'h4C45_4737;                // 'LEG7'
            6'h01: mon_rdata = {16'(PATENT_EPOCH), 13'd0, fw_running, fw_fail, fw_pass};
            6'h02: mon_rdata = dbg_pc;
            6'h03: mon_rdata = perf_cycles;
            6'h04: mon_rdata = perf_instret;
            6'h05: mon_rdata = perf_irqs;
            6'h06: mon_rdata = dbg_msp;
            6'h07: mon_rdata = dbg_psp;
            6'h08: mon_rdata = dbg_xpsr;
            6'h09: mon_rdata = cyc;
            default: mon_rdata = (mon_addr[5]) ? mbox[mon_addr[4:0]] : 32'd0;
        endcase
    end

endmodule
