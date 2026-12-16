`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// Project: Leg RISC Open Source Project — Leg v6 / Legv6Embedded Profile
// Module:  radix_embedded0_mcu_soc
// Turnkey Ultra-Low-Gate-Count M0 MCU SoC around Radix-Embedded0:
//   0x0000_0000  16 KB Flash/ROM (Zero-Wait Even/Odd Word Banks)
//   0x2000_0000  16 KB SRAM (Zero-Wait Asynchronous Read, Byte-Enable Write)
//   0x4000_0000  32-Word Telemetry & Result Mailbox
//   0x4000_1000  Dual 32-bit Auto-Reload Timers (TMR0 -> IRQ0, TMR1 -> IRQ1)
//   0x4000_2000  MMIO UART Transmitter (TXDATA, STATUS)
//   0x4000_3000  32-bit General-Purpose I/O (GPIO_OUT, GPIO_OE, GPIO_IN)
//
// SPDX-License-Identifier: Apache-2.0
////////////////////////////////////////////////////////////////////////////////

module radix_embedded0_mcu_soc #(
    parameter int    PATENT_EPOCH   = 2026,
    parameter bit    STRICT_V6M_ISA = 1'b0,
    parameter int    ROM_WORDS      = 4096,
    parameter int    RAM_WORDS      = 4096,
    parameter string ROM_EVEN_HEX   = "sw/m0_fw_even.hex",
    parameter string ROM_ODD_HEX    = "sw/m0_fw_odd.hex"
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [5:0]  mon_addr,
    output logic [31:0] mon_rdata,
    input  logic [31:0] gpio_in     = 32'hA5A5_5A5A,
    output logic [31:0] gpio_out,
    output logic [31:0] gpio_oe,
    output logic        uart_tx_valid,
    output logic [7:0]  uart_tx_byte,
    output logic        fw_pass,
    output logic        fw_fail
);

    localparam int RA = $clog2(ROM_WORDS);
    localparam int MA = $clog2(RAM_WORDS);

    (* rom_style = "distributed" *) logic [31:0] rom_even [0:ROM_WORDS/2-1];
    (* rom_style = "distributed" *) logic [31:0] rom_odd  [0:ROM_WORDS/2-1];
    (* ram_style = "distributed" *) logic [7:0]  ram_b0   [0:RAM_WORDS-1];
    (* ram_style = "distributed" *) logic [7:0]  ram_b1   [0:RAM_WORDS-1];
    (* ram_style = "distributed" *) logic [7:0]  ram_b2   [0:RAM_WORDS-1];
    (* ram_style = "distributed" *) logic [7:0]  ram_b3   [0:RAM_WORDS-1];

    initial begin
        for (int i = 0; i < ROM_WORDS/2; i++) begin rom_even[i] = 32'd0; rom_odd[i] = 32'd0; end
        if (ROM_EVEN_HEX != "") $readmemh(ROM_EVEN_HEX, rom_even);
        if (ROM_ODD_HEX  != "") $readmemh(ROM_ODD_HEX,  rom_odd);
        for (int i = 0; i < RAM_WORDS; i++) {ram_b3[i], ram_b2[i], ram_b1[i], ram_b0[i]} = 32'd0;
    end

    logic [31:0] imem_addr, ilo, ihi;
    logic [31:0] draddr, daddr, dwdata, drdata;
    logic        dren, dreq, dwe;
    logic [3:0]  dbe;
    logic [31:0] ext_irq;
    logic [31:0] dbg_pc, dbg_xpsr, dbg_msp, dbg_psp, perf_cycles, perf_instret, perf_irqs;

    radix_embedded0_core #(
        .PATENT_EPOCH   (PATENT_EPOCH),
        .INIT_VTOR      (32'h0000_0000),
        .STRICT_V6M_ISA (STRICT_V6M_ISA)
    ) u_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (imem_addr),
        .imem_rdata_lo (ilo),
        .imem_rdata_hi (ihi),
        .dmem_raddr    (draddr),
        .dmem_ren      (dren),
        .dmem_req      (dreq),
        .dmem_we       (dwe),
        .dmem_be       (dbe),
        .dmem_addr     (daddr),
        .dmem_wdata    (dwdata),
        .dmem_rdata    (drdata),
        .ext_irq       (ext_irq),
        .sev_out       (),
        .dbg_pc        (dbg_pc),
        .dbg_xpsr      (dbg_xpsr),
        .dbg_msp       (dbg_msp),
        .dbg_psp       (dbg_psp),
        .perf_cycles   (perf_cycles),
        .perf_instret  (perf_instret),
        .perf_irqs     (perf_irqs)
    );

    logic [RA-1:0] iw, iw1;
    assign iw  = imem_addr[RA+1:2];
    assign iw1 = iw + 1'b1;
    assign ilo = iw[0] ? rom_odd[iw[RA-1:1]] : rom_even[iw1[RA-1:1]];
    assign ihi = iw[0] ? rom_even[iw1[RA-1:1]] : rom_odd[iw[RA-1:1]];

    logic [31:0] mbox [0:31];
    logic [31:0] t0_load, t0_cnt, t1_load, t1_cnt, uart_tx_cnt;
    logic        t0_en, t1_en;

    always_comb begin
        logic [RA-1:0] dw;
        logic [31:0]   rom_d, ram_d, per_d;
        dw    = draddr[RA+1:2];
        rom_d = dw[0] ? rom_odd[dw[RA-1:1]] : rom_even[dw[RA-1:1]];
        ram_d = {ram_b3[draddr[MA+1:2]], ram_b2[draddr[MA+1:2]], ram_b1[draddr[MA+1:2]], ram_b0[draddr[MA+1:2]]};
        per_d = 32'd0;
        case (draddr[15:12])
            4'h0: per_d = mbox[draddr[6:2]];
            4'h1: case (draddr[7:0])
                8'h00: per_d = t0_load;
                8'h04: per_d = {31'd0, t0_en};
                8'h08: per_d = t0_cnt;
                8'h10: per_d = t1_load;
                8'h14: per_d = {31'd0, t1_en};
                8'h18: per_d = t1_cnt;
                default: per_d = 32'd0;
            endcase
            4'h2: per_d = {16'd0, uart_tx_cnt[15:0]};
            4'h3: case (draddr[3:0])
                4'h0: per_d = gpio_out;
                4'h4: per_d = gpio_oe;
                4'h8: per_d = (gpio_out & gpio_oe) | (gpio_in & ~gpio_oe);
                default: per_d = 32'd0;
            endcase
            default: per_d = 32'd0;
        endcase
        case (draddr[31:28])
            4'h0:    drdata = rom_d;
            4'h2:    drdata = ram_d;
            4'h4:    drdata = per_d;
            default: drdata = 32'd0;
        endcase
    end

    always_ff @(posedge clk) if (dreq && dwe && daddr[31:28] == 4'h2 && dbe[0]) ram_b0[daddr[MA+1:2]] <= dwdata[7:0];
    always_ff @(posedge clk) if (dreq && dwe && daddr[31:28] == 4'h2 && dbe[1]) ram_b1[daddr[MA+1:2]] <= dwdata[15:8];
    always_ff @(posedge clk) if (dreq && dwe && daddr[31:28] == 4'h2 && dbe[2]) ram_b2[daddr[MA+1:2]] <= dwdata[23:16];
    always_ff @(posedge clk) if (dreq && dwe && daddr[31:28] == 4'h2 && dbe[3]) ram_b3[daddr[MA+1:2]] <= dwdata[31:24];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 32; i++) mbox[i] <= 32'd0;
            t0_load <= 32'd0; t0_cnt <= 32'd0; t0_en <= 1'b0;
            t1_load <= 32'd0; t1_cnt <= 32'd0; t1_en <= 1'b0;
            gpio_out <= 32'd0; gpio_oe <= 32'd0;
            uart_tx_valid <= 1'b0; uart_tx_byte <= 8'd0; uart_tx_cnt <= 32'd0;
            ext_irq <= 32'd0;
        end else begin
            uart_tx_valid <= 1'b0;
            ext_irq       <= 32'd0;
            if (t0_en) begin
                if (t0_cnt == 32'd0) begin t0_cnt <= t0_load; ext_irq[0] <= 1'b1; end
                else                       t0_cnt <= t0_cnt - 32'd1;
            end
            if (t1_en) begin
                if (t1_cnt == 32'd0) begin t1_cnt <= t1_load; ext_irq[1] <= 1'b1; end
                else                       t1_cnt <= t1_cnt - 32'd1;
            end

            if (dreq && dwe && daddr[31:28] == 4'h4) begin
                case (daddr[15:12])
                    4'h0: mbox[daddr[6:2]] <= dwdata;
                    4'h1: case (daddr[7:0])
                        8'h00: begin t0_load <= dwdata; t0_cnt <= dwdata; end
                        8'h04: t0_en <= dwdata[0];
                        8'h10: begin t1_load <= dwdata; t1_cnt <= dwdata; end
                        8'h14: t1_en <= dwdata[0];
                        default: ;
                    endcase
                    4'h2: if (daddr[3:0] == 4'h0) begin
                        uart_tx_valid <= 1'b1;
                        uart_tx_byte  <= dwdata[7:0];
                        uart_tx_cnt   <= uart_tx_cnt + 32'd1;
                    end
                    4'h3: case (daddr[3:0])
                        4'h0: gpio_out <= dwdata;
                        4'h4: gpio_oe  <= dwdata;
                        default: ;
                    endcase
                    default: ;
                endcase
            end
        end
    end

    assign fw_pass = (mbox[0] == 32'hE600_CAFE);
    assign fw_fail = (mbox[0][31:16] == 16'hFA11);

    always_comb begin
        if (mon_addr[5]) mon_rdata = mbox[mon_addr[4:0]];
        else case (mon_addr[4:0])
            5'h00: mon_rdata = 32'h4C45_4736; // "LEG6"
            5'h01: mon_rdata = {16'(PATENT_EPOCH), 14'd0, fw_fail, fw_pass};
            5'h02: mon_rdata = dbg_pc;
            5'h03: mon_rdata = perf_cycles;
            5'h04: mon_rdata = perf_instret;
            5'h05: mon_rdata = perf_irqs;
            5'h06: mon_rdata = dbg_msp;
            5'h07: mon_rdata = dbg_psp;
            5'h08: mon_rdata = uart_tx_cnt;
            default: mon_rdata = 32'd0;
        endcase
    end

endmodule
