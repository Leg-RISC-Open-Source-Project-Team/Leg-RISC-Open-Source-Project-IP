`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
module tb_plus;
    import legv7_pkg::*;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic [31:0] ibus_paddr, ibus_rdata0, ibus_rdata1, ibus_rdata2;
    logic [31:0] dbus_rpaddr, dbus_paddr, dbus_wdata, dbus_rdata;
    logic        dbus_ren, dbus_req, dbus_we;
    logic [3:0]  dbus_be;
    logic [1:0]  excl_op;
    logic [31:2] excl_paddr;
    logic        smp_coherent_en, sev_out;
    logic [31:0] dbg_pc, dbg_cpsr, dbg_exec_pc0, dbg_exec_pc1;
    logic        dbg_dual_retired, dbg_trap_event;
    logic [1:0]  dbg_retire_cnt;
    logic [31:0] perf_cycles, perf_instret, perf_dual_issues, perf_dcache_hits, perf_snoop_inv, perf_tlb_walks;

    logic [31:0] ram     [0:65535];
    logic [31:0] vec_ram [0:1023];

    radix_max0_plus_core #(
        .CORE_ID      (0),
        .NUM_CORES    (1),
        .PATENT_EPOCH (2026),
        .RESET_PC     (32'h4000_0000),
        .PERIPHBASE   (32'h1F00_0000),
        .ENABLE_VFP   (1'b1),
        .ALLOW_HW_DIV (1'b1)
    ) dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .ibus_paddr       (ibus_paddr),
        .ibus_rdata0      (ibus_rdata0),
        .ibus_rdata1      (ibus_rdata1),
        .ibus_rdata2      (ibus_rdata2),
        .dbus_rpaddr      (dbus_rpaddr),
        .dbus_ren         (dbus_ren),
        .dbus_req         (dbus_req),
        .dbus_we          (dbus_we),
        .dbus_be          (dbus_be),
        .dbus_paddr       (dbus_paddr),
        .dbus_wdata       (dbus_wdata),
        .dbus_rdata       (dbus_rdata),
        .dbus_ready       (1'b1),
        .excl_op          (excl_op),
        .excl_paddr       (excl_paddr),
        .excl_strex_ok    (1'b1),
        .smp_coherent_en  (smp_coherent_en),
        .snoop_valid      (1'b0),
        .snoop_paddr      (30'd0),
        .scu_inv_all      (1'b0),
        .ext_irq          (1'b0),
        .ext_fiq          (1'b0),
        .event_in         (1'b0),
        .sev_out          (sev_out),
        .dbg_pc           (dbg_pc),
        .dbg_cpsr         (dbg_cpsr),
        .dbg_dual_retired (dbg_dual_retired),
        .dbg_retire_cnt   (dbg_retire_cnt),
        .dbg_trap_event   (dbg_trap_event),
        .dbg_exec_pc0     (dbg_exec_pc0),
        .dbg_exec_pc1     (dbg_exec_pc1),
        .perf_cycles      (perf_cycles),
        .perf_instret     (perf_instret),
        .perf_dual_issues (perf_dual_issues),
        .perf_dcache_hits (perf_dcache_hits),
        .perf_snoop_inv   (perf_snoop_inv),
        .perf_tlb_walks   (perf_tlb_walks)
    );

    function automatic logic [31:0] rd32(input logic [31:0] a);
        if (a[31:18] == 14'h1000)      return ram[a[17:2]];
        else if (a[31:12] == 20'h0)    return vec_ram[a[11:2]];
        else                           return 32'd0;
    endfunction

    always_comb begin
        ibus_rdata0 = rd32({ibus_paddr[31:2], 2'b00});
        ibus_rdata1 = rd32({ibus_paddr[31:2], 2'b00} + 32'd4);
        ibus_rdata2 = rd32({ibus_paddr[31:2], 2'b00} + 32'd8);
        dbus_rdata  = rd32({dbus_rpaddr[31:2], 2'b00});
    end

    always_ff @(posedge clk) begin
        if (rst_n && dbus_req && dbus_we) begin
            if (dbus_paddr[31:18] == 14'h1000) begin
                if (dbus_be[0]) ram[dbus_paddr[17:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) ram[dbus_paddr[17:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) ram[dbus_paddr[17:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) ram[dbus_paddr[17:2]][31:24] <= dbus_wdata[31:24];
            end else if (dbus_paddr[31:12] == 20'h0) begin
                if (dbus_be[0]) vec_ram[dbus_paddr[11:2]][7:0]   <= dbus_wdata[7:0];
                if (dbus_be[1]) vec_ram[dbus_paddr[11:2]][15:8]  <= dbus_wdata[15:8];
                if (dbus_be[2]) vec_ram[dbus_paddr[11:2]][23:16] <= dbus_wdata[23:16];
                if (dbus_be[3]) vec_ram[dbus_paddr[11:2]][31:24] <= dbus_wdata[31:24];
            end
        end
    end

`ifdef BENCHMARK
    `include "benchmark/monitor.svh"
`else
    int fd, stat_fd;
    string g_name, g_mhex, g_vhex, g_outf;

    // Exclude 32 warm-up instructions. The peak stream is aligned to
    // retirement width at both boundaries. No loops or memory latency.
    int start_ir, start_cycle, window_cycles, peak_width, last_count;
    always @(negedge clk) begin
        if (!rst_n) begin
            start_cycle = -1;
            window_cycles = -1;
            peak_width = 0;
            last_count = 0;
        end else begin
            if (perf_instret-last_count > peak_width) peak_width = perf_instret-last_count;
            if (perf_instret>=32 && start_cycle<0) begin
                start_cycle = perf_cycles;
                start_ir = perf_instret;
            end
            if (start_cycle>=0 && perf_instret-start_ir==1024) window_cycles = perf_cycles-start_cycle;
            last_count = perf_instret;
        end
    end

    task automatic rec(
        input int          step,
        input logic [31:0] epc,
        input logic [31:0] r [0:15],
        input logic [31:0] psr,
        input logic [31:0] s [0:31],
        input logic [31:0] fpscr_val,
        input int          dual,
        input int          trap
    );
        $fwrite(fd, "{\"step\":%0d,\"exec_pc\":%0d,\"r\":[", step, epc);
        for (int i = 0; i < 15; i++) $fwrite(fd, "%0d,", r[i]);
        $fwrite(fd, "%0d],\"psr\":%0d,\"s\":[", r[15], psr);
        for (int i = 0; i < 31; i++) $fwrite(fd, "%0d,", s[i]);
        $fwrite(fd, "%0d],\"fpscr\":%0d,\"dual\":%0d,\"trap\":%0d}\n",
                s[31], fpscr_val, dual, trap);
    endtask

    task automatic sample(
        output logic [31:0] r [0:15],
        output logic [31:0] psr,
        output logic [31:0] s [0:31],
        output logic [31:0] fz
    );
        for (int i = 0; i < 15; i++) r[i] = dut.engine.read_gpr_at(i[3:0], dut.engine.cpsr_mode, dut.engine.cpsr_t, dut.engine.pc);
        r[15] = dut.engine.pc;
        psr   = dut.engine.dbg_cpsr;
        for (int i = 0; i < 32; i++) s[i] = dut.engine.vfp_s[i];
        fz    = {dut.engine.fpscr_nzcv, dut.engine.fpscr_low};
    endtask

    task automatic run_one(input logic [31:0] halt_pc, input int max_steps);
        int step, guard;
        logic [31:0] pre_r [0:15];
        logic [31:0] mid_r [0:15];
        logic [31:0] cur_r [0:15];
        logic [31:0] pre_s [0:31];
        logic [31:0] mid_s [0:31];
        logic [31:0] cur_s [0:31];
        logic [31:0] pre_psr, cur_psr, pre_f, cur_f;

        for (int i = 0; i < 65536; i++) ram[i] = 32'd0;
        for (int i = 0; i < 1024;  i++) vec_ram[i] = 32'd0;
        $readmemh(g_mhex, ram);
        $readmemh(g_vhex, vec_ram);
        fd = $fopen(g_outf, "w");

        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        #1 rst_n = 1'b1;
        dut.engine.svc_sp = 32'h4002_0000; // Align initial SVC SP with QEMU loader setup
        #1;

        step  = 0;
        guard = 0;
        sample(cur_r, cur_psr, cur_s, cur_f);
        rec(0, 32'hFFFF_FFFF, cur_r, cur_psr, cur_s, cur_f, 0, 0);

        while (step < max_steps && (cur_r[15] & 32'hFFFF_FFFE) != halt_pc && guard < 200000) begin
            logic        emitted;
            logic [31:0] last_epc;

            @(negedge clk);
            sample(pre_r, pre_psr, pre_s, pre_f);

            @(posedge clk); #1;
            guard++;
            emitted = 1'b0;

            if (dut.engine.dbg_retire_cnt == 2'd2) begin
                for (int i = 0; i < 15; i++) mid_r[i] = pre_r[i];
                for (int i = 0; i < 32; i++) mid_s[i] = pre_s[i];
                if (dut.engine.dbg_s0_we1 && dut.engine.dbg_s0_wa1 < 4'd15)
                    mid_r[dut.engine.dbg_s0_wa1] = dut.engine.dbg_s0_wd1;
                if (dut.engine.dbg_s0_we0 && dut.engine.dbg_s0_wa0 < 4'd15)
                    mid_r[dut.engine.dbg_s0_wa0] = dut.engine.dbg_s0_wd0;
                mid_r[15] = dut.engine.dbg_exec_pc1;
                if (dut.engine.dbg_s0_vfp_we)
                    mid_s[dut.engine.dbg_s0_vfp_wa] = dut.engine.dbg_s0_vfp_wd;

                step++;
                rec(step, dut.engine.dbg_exec_pc0, mid_r, dut.engine.dbg_s0_psr, mid_s,
                    {dut.engine.dbg_s0_fpscr_nzcv, pre_f[27:0]}, 1, 0);

                sample(cur_r, cur_psr, cur_s, cur_f);
                if ((dut.engine.dbg_exec_pc1 & 32'hFFFF_FFFE) == halt_pc) break;

                step++;
                rec(step, dut.engine.dbg_exec_pc1, cur_r, cur_psr, cur_s, cur_f, 2, 0);
                emitted  = 1'b1;
                last_epc = dut.engine.dbg_exec_pc1;
            end else if (dut.engine.dbg_retire_cnt == 2'd1) begin
                sample(cur_r, cur_psr, cur_s, cur_f);
                step++;
                rec(step, dut.engine.dbg_exec_pc0, cur_r, cur_psr, cur_s, cur_f, 0, 0);
                emitted  = 1'b1;
                last_epc = dut.engine.dbg_exec_pc0;
            end else if (dut.engine.dbg_trap_event) begin
                sample(cur_r, cur_psr, cur_s, cur_f);
                step++;
                rec(step, dut.engine.dbg_exec_pc0, cur_r, cur_psr, cur_s, cur_f, 0, 1);
                emitted  = 1'b1;
                last_epc = dut.engine.dbg_exec_pc0;
            end

            if (emitted && (cur_r[15] & 32'hFFFF_FFFE) == (last_epc & 32'hFFFF_FFFE)) break;
        end

        $display("RESULT %s %0d %0d %0d %0d",g_outf,step,dut.engine.perf_cycles,window_cycles,peak_width);
        $fclose(fd);
        $fwrite(stat_fd, "{\"suite\":\"%s\",\"steps\":%0d,\"instret\":%0d,\"dual_issues\":%0d,\"cycles\":%0d,\"ptw\":%0d}\n",
                g_name, step, dut.engine.perf_instret, dut.engine.perf_dual_issues, dut.engine.perf_cycles, dut.engine.perf_tlb_walks);
        $display("[RTL-PLUS] %-20s : %4d steps | %4d instret | %4d dual_issues | %4d cycles | %2d PTW",
                 g_name, step, dut.engine.perf_instret, dut.engine.perf_dual_issues, dut.engine.perf_cycles, dut.engine.perf_tlb_walks);
        // Allow the last registered write to reach the memory array.
        @(posedge clk); #1;
        fd=$fopen({g_outf,".mem"},"w");
        if (!fd) $fatal(1,"memory dump open failed");
        for(int k=0;k<1024;k++) $fwrite(fd,"%08x\n",vec_ram[k]);
        for(int k=0;k<65536;k++) $fwrite(fd,"%08x\n",ram[k]);
        $fclose(fd);
    endtask

    initial begin
        string listf;
        int lf, maxs, n;
        logic [31:0] halt;
        if (!$value$plusargs("LIST=%s", listf)) listf = "cases.txt";
        stat_fd = $fopen("rtl_stats.jsonl", "w");
        lf = $fopen(listf, "r");
        while (!$feof(lf)) begin
            n = $fscanf(lf, "%s %s %s %s %h %d\n", g_name, g_mhex, g_vhex, g_outf, halt, maxs);
            if (n == 6) run_one(halt, maxs);
        end
        $fclose(lf);
        $fclose(stat_fd);
        $finish;
    end

`endif
endmodule
