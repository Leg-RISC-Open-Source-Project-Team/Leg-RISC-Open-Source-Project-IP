`timescale 1ns / 1ps
// SPDX-License-Identifier: Apache-2.0
// Minimal 1-cycle synchronous SRAM OBI harness for CVA6 CoreMark comparison.
// Matches tb_performance.sv (LEG_SYNC=1): 256 KiB RAM at 0x4000_0000, mailbox at 0x4003_FF00.

`include "obi/typedef.svh"
`include "rvfi_types.svh"
`include "cvxif_types.svh"

module tb_cva6_obi;
    import ariane_pkg::*;

    function automatic config_pkg::cva6_user_cfg_t make_cfg();
        config_pkg::cva6_user_cfg_t c;
        c = cva6_config_pkg::cva6_cfg;
        c.RVF = 1'b0; // CoreMark is integer-only; disable unused FPU for faster RTL simulation
        return c;
    endfunction

    localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(make_cfg());

    localparam type obi_fetch_a_optional_t = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiFetchbusCfg);
    localparam type obi_fetch_a_chan_t     = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiFetchbusCfg, obi_fetch_a_optional_t);
    localparam type obi_fetch_req_t        = `OBI_CFG_INTEGRITY_REQ_T(obi_fetch_a_chan_t);
    localparam type obi_fetch_r_optional_t = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiFetchbusCfg);
    localparam type obi_fetch_r_chan_t     = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiFetchbusCfg, obi_fetch_r_optional_t);
    localparam type obi_fetch_rsp_t        = `OBI_CFG_INTEGRITY_RSP_T(obi_fetch_r_chan_t);

    localparam type obi_store_a_optional_t = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiStorebusCfg);
    localparam type obi_store_a_chan_t     = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiStorebusCfg, obi_store_a_optional_t);
    localparam type obi_store_req_t        = `OBI_CFG_INTEGRITY_REQ_T(obi_store_a_chan_t);
    localparam type obi_store_r_optional_t = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiStorebusCfg);
    localparam type obi_store_r_chan_t     = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiStorebusCfg, obi_store_r_optional_t);
    localparam type obi_store_rsp_t        = `OBI_CFG_INTEGRITY_RSP_T(obi_store_r_chan_t);

    localparam type obi_amo_a_optional_t   = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiAmobusCfg);
    localparam type obi_amo_a_chan_t       = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiAmobusCfg, obi_amo_a_optional_t);
    localparam type obi_amo_req_t          = `OBI_CFG_INTEGRITY_REQ_T(obi_amo_a_chan_t);
    localparam type obi_amo_r_optional_t   = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiAmobusCfg);
    localparam type obi_amo_r_chan_t       = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiAmobusCfg, obi_amo_r_optional_t);
    localparam type obi_amo_rsp_t          = `OBI_CFG_INTEGRITY_RSP_T(obi_amo_r_chan_t);

    localparam type obi_load_a_optional_t  = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiLoadbusCfg);
    localparam type obi_load_a_chan_t      = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiLoadbusCfg, obi_load_a_optional_t);
    localparam type obi_load_req_t         = `OBI_CFG_INTEGRITY_REQ_T(obi_load_a_chan_t);
    localparam type obi_load_r_optional_t  = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiLoadbusCfg);
    localparam type obi_load_r_chan_t      = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiLoadbusCfg, obi_load_r_optional_t);
    localparam type obi_load_rsp_t         = `OBI_CFG_INTEGRITY_RSP_T(obi_load_r_chan_t);

    localparam type obi_mmu_ptw_a_optional_t = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiMmuPtwbusCfg);
    localparam type obi_mmu_ptw_a_chan_t     = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiMmuPtwbusCfg, obi_mmu_ptw_a_optional_t);
    localparam type obi_mmu_ptw_req_t        = `OBI_CFG_INTEGRITY_REQ_T(obi_mmu_ptw_a_chan_t);
    localparam type obi_mmu_ptw_r_optional_t = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiMmuPtwbusCfg);
    localparam type obi_mmu_ptw_r_chan_t     = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiMmuPtwbusCfg, obi_mmu_ptw_r_optional_t);
    localparam type obi_mmu_ptw_rsp_t        = `OBI_CFG_INTEGRITY_RSP_T(obi_mmu_ptw_r_chan_t);

    localparam type obi_zcmt_a_optional_t  = `OBI_CFG_ALL_A_OPTIONAL_T(CVA6Cfg.ObiZcmtbusCfg);
    localparam type obi_zcmt_a_chan_t      = `OBI_CFG_A_CHAN_T(CVA6Cfg.ObiZcmtbusCfg, obi_zcmt_a_optional_t);
    localparam type obi_zcmt_req_t         = `OBI_CFG_INTEGRITY_REQ_T(obi_zcmt_a_chan_t);
    localparam type obi_zcmt_r_optional_t  = `OBI_CFG_ALL_R_OPTIONAL_T(CVA6Cfg.ObiZcmtbusCfg);
    localparam type obi_zcmt_r_chan_t      = `OBI_CFG_R_CHAN_T(CVA6Cfg.ObiZcmtbusCfg, obi_zcmt_r_optional_t);
    localparam type obi_zcmt_rsp_t         = `OBI_CFG_INTEGRITY_RSP_T(obi_zcmt_r_chan_t);

    typedef struct packed {
        obi_fetch_req_t   obi_fetch_req;
        obi_store_req_t   obi_store_req;
        obi_load_req_t    obi_load_req;
        obi_amo_req_t     obi_amo_req;
        obi_mmu_ptw_req_t obi_mmu_ptw_req;
        obi_zcmt_req_t    obi_zcmt_req;
        struct packed {
            logic inflight;
            logic presented;
        } obi_fetch_flush;
    } noc_req_t;

    typedef struct packed {
        obi_fetch_rsp_t   obi_fetch_rsp;
        obi_store_rsp_t   obi_store_rsp;
        obi_load_rsp_t    obi_load_rsp;
        obi_amo_rsp_t     obi_amo_rsp;
        obi_mmu_ptw_rsp_t obi_mmu_ptw_rsp;
        obi_zcmt_rsp_t    obi_zcmt_rsp;
    } noc_resp_t;

    localparam type readregflags_t      = `READREGFLAGS_T(CVA6Cfg);
    localparam type writeregflags_t     = `WRITEREGFLAGS_T(CVA6Cfg);
    localparam type id_t                = `ID_T(CVA6Cfg);
    localparam type hartid_t            = `HARTID_T(CVA6Cfg);
    localparam type x_compressed_req_t  = `X_COMPRESSED_REQ_T(CVA6Cfg, hartid_t);
    localparam type x_compressed_resp_t = `X_COMPRESSED_RESP_T(CVA6Cfg);
    localparam type x_issue_req_t       = `X_ISSUE_REQ_T(CVA6Cfg, hartid_t, id_t);
    localparam type x_issue_resp_t      = `X_ISSUE_RESP_T(CVA6Cfg, writeregflags_t, readregflags_t);
    localparam type x_register_t        = `X_REGISTER_T(CVA6Cfg, hartid_t, id_t, readregflags_t);
    localparam type x_commit_t          = `X_COMMIT_T(CVA6Cfg, hartid_t, id_t);
    localparam type x_result_t          = `X_RESULT_T(CVA6Cfg, hartid_t, id_t, writeregflags_t);
    localparam type cvxif_req_t         = `CVXIF_REQ_T(CVA6Cfg, x_compressed_req_t, x_issue_req_t, x_register_t, x_commit_t);
    localparam type cvxif_resp_t        = `CVXIF_RESP_T(CVA6Cfg, x_compressed_resp_t, x_issue_resp_t, x_result_t);

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    noc_req_t   noc_req;
    noc_resp_t  noc_resp;
    cvxif_req_t cvxif_req;
    cvxif_resp_t cvxif_resp = '0;
    logic [3:0] dcls_alarm;

    cva6_example_obi #(
        .CVA6Cfg    (CVA6Cfg),
        .noc_req_t  (noc_req_t),
        .noc_resp_t (noc_resp_t)
    ) dut (
        .clk_i         (clk),
        .rst_ni        (rst_n),
        .boot_addr_i   (32'h4000_0000),
        .hart_id_i     (32'd0),
        .irq_i         (2'b00),
        .ipi_i         (1'b0),
        .time_irq_i    (1'b0),
        .debug_req_i   (1'b0),
        .rvfi_probes_o (),
        .cvxif_req_o   (cvxif_req),
        .cvxif_resp_i  (cvxif_resp),
        .noc_req_o     (noc_req),
        .noc_resp_i    (noc_resp),
        .dcls_alarm_o  (dcls_alarm)
    );

    logic [31:0] ram [0:65535];
    function automatic logic [31:0] rd32(input logic [31:0] a);
        if (a[31:18] == 14'h1000) return ram[a[17:2]];
        return 32'd0;
    endfunction

    // 1-cycle synchronous SRAM OBI responder (fetch 64b/32b, load 32b, store 32b)
    logic        f_rvalid, l_rvalid, s_rvalid, a_rvalid;
    logic [CVA6Cfg.FETCH_WIDTH-1:0] f_rdata;
    logic [31:0] l_rdata, s_rdata, a_rdata;
    logic [$bits(noc_req.obi_fetch_req.a.aid)-1:0] f_rid;
    logic [$bits(noc_req.obi_load_req.a.aid)-1:0]  l_rid;
    logic [$bits(noc_req.obi_store_req.a.aid)-1:0] s_rid;
    logic [$bits(noc_req.obi_amo_req.a.aid)-1:0]   a_rid;

    wire f_stall = f_rvalid && !noc_req.obi_fetch_req.rready;
    wire l_stall = l_rvalid && !noc_req.obi_load_req.rready;
    wire s_stall = s_rvalid && !noc_req.obi_store_req.rready;
    wire a_stall = a_rvalid && !noc_req.obi_amo_req.rready;

    always_comb begin
        noc_resp = '0;
        noc_resp.obi_fetch_rsp.gnt       = !f_stall;
        noc_resp.obi_fetch_rsp.gntpar    = f_stall;
        noc_resp.obi_fetch_rsp.rvalid    = f_rvalid;
        noc_resp.obi_fetch_rsp.rvalidpar = !f_rvalid;
        noc_resp.obi_fetch_rsp.r.rdata   = f_rdata;
        noc_resp.obi_fetch_rsp.r.rid     = f_rid;
        noc_resp.obi_fetch_rsp.r.err     = 1'b0;

        noc_resp.obi_load_rsp.gnt        = !l_stall;
        noc_resp.obi_load_rsp.gntpar     = l_stall;
        noc_resp.obi_load_rsp.rvalid     = l_rvalid;
        noc_resp.obi_load_rsp.rvalidpar  = !l_rvalid;
        noc_resp.obi_load_rsp.r.rdata    = l_rdata;
        noc_resp.obi_load_rsp.r.rid      = l_rid;
        noc_resp.obi_load_rsp.r.err      = 1'b0;

        noc_resp.obi_store_rsp.gnt       = !s_stall;
        noc_resp.obi_store_rsp.gntpar    = s_stall;
        noc_resp.obi_store_rsp.rvalid    = s_rvalid;
        noc_resp.obi_store_rsp.rvalidpar = !s_rvalid;
        noc_resp.obi_store_rsp.r.rdata   = s_rdata;
        noc_resp.obi_store_rsp.r.rid     = s_rid;
        noc_resp.obi_store_rsp.r.err     = 1'b0;

        noc_resp.obi_amo_rsp.gnt         = !a_stall;
        noc_resp.obi_amo_rsp.gntpar      = a_stall;
        noc_resp.obi_amo_rsp.rvalid      = a_rvalid;
        noc_resp.obi_amo_rsp.rvalidpar   = !a_rvalid;
        noc_resp.obi_amo_rsp.r.rdata     = a_rdata;
        noc_resp.obi_amo_rsp.r.rid       = a_rid;
        noc_resp.obi_amo_rsp.r.err       = 1'b0;

        noc_resp.obi_mmu_ptw_rsp.gnt     = 1'b1;
        noc_resp.obi_mmu_ptw_rsp.gntpar  = 1'b0;
        noc_resp.obi_zcmt_rsp.gnt        = 1'b1;
        noc_resp.obi_zcmt_rsp.gntpar     = 1'b0;
    end

    logic [63:0] cyc;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cyc <= 64'd0;
            f_rvalid <= 1'b0; f_rdata <= '0; f_rid <= '0;
            l_rvalid <= 1'b0; l_rdata <= '0; l_rid <= '0;
            s_rvalid <= 1'b0; s_rdata <= '0; s_rid <= '0;
            a_rvalid <= 1'b0; a_rdata <= '0; a_rid <= '0;
        end else begin
            cyc <= cyc + 64'd1;

            // Fetch port
            if (!f_stall) begin
                f_rvalid <= noc_req.obi_fetch_req.req;
                if (noc_req.obi_fetch_req.req) begin
                    logic [31:0] fa;
                    fa = noc_req.obi_fetch_req.a.addr[31:0];
                    f_rid <= noc_req.obi_fetch_req.a.aid;
                    if (CVA6Cfg.FETCH_WIDTH == 64)
                        f_rdata <= {rd32({fa[31:3], 3'b100}), rd32({fa[31:3], 3'b000})};
                    else
                        f_rdata <= rd32({fa[31:2], 2'b00});
                end
            end

            // Load port (write-first forwarding if obi_store writes same word on same edge)
            if (!l_stall) begin
                l_rvalid <= noc_req.obi_load_req.req;
                if (noc_req.obi_load_req.req) begin
                    logic [31:0] la, lword;
                    la    = noc_req.obi_load_req.a.addr[31:0];
                    lword = rd32({la[31:2], 2'b00});
                    if (!s_stall && noc_req.obi_store_req.req && noc_req.obi_store_req.a.we &&
                        (noc_req.obi_store_req.a.addr[31:2] == la[31:2])) begin
                        for (int b = 0; b < 4; b++)
                            if (noc_req.obi_store_req.a.be[b])
                                lword[8*b +: 8] = noc_req.obi_store_req.a.wdata[8*b +: 8];
                    end
                    l_rid   <= noc_req.obi_load_req.a.aid;
                    l_rdata <= lword;
                end
            end

            // Store port
            if (!s_stall) begin
                s_rvalid <= noc_req.obi_store_req.req;
                if (noc_req.obi_store_req.req) begin
                    logic [31:0] sa;
                    sa = noc_req.obi_store_req.a.addr[31:0];
                    s_rid   <= noc_req.obi_store_req.a.aid;
                    s_rdata <= 32'd0;
                    if (noc_req.obi_store_req.a.we && sa[31:18] == 14'h1000) begin
                        if (noc_req.obi_store_req.a.be[0]) ram[sa[17:2]][7:0]   <= noc_req.obi_store_req.a.wdata[7:0];
                        if (noc_req.obi_store_req.a.be[1]) ram[sa[17:2]][15:8]  <= noc_req.obi_store_req.a.wdata[15:8];
                        if (noc_req.obi_store_req.a.be[2]) ram[sa[17:2]][23:16] <= noc_req.obi_store_req.a.wdata[23:16];
                        if (noc_req.obi_store_req.a.be[3]) ram[sa[17:2]][31:24] <= noc_req.obi_store_req.a.wdata[31:24];
                    end
                end
            end

            // AMO port
            if (!a_stall) begin
                a_rvalid <= noc_req.obi_amo_req.req;
                if (noc_req.obi_amo_req.req) begin
                    a_rid   <= noc_req.obi_amo_req.a.aid;
                    a_rdata <= rd32({noc_req.obi_amo_req.a.addr[31:2], 2'b00});
                end
            end
        end
    end

    // Monitor CoreMark mailbox (0x4003_FF00..0x4003_FF1C) identically to monitor.svh
    initial begin
        string image;
        longint start_cyc, elapsed, guard;
        longint start_ir, retired;
        if (!$value$plusargs("IMAGE=%s", image)) image = "rv32im.hex";
        for (int i = 0; i < 65536; i++) ram[i] = 32'd0;
        $readmemh(image, ram);
        rst_n = 1'b0;
        repeat (10) @(negedge clk);
        rst_n = 1'b1;
        start_cyc = 0; elapsed = 0; guard = 0; start_ir = 0; retired = 0;
        while (ram['hffc0] != 32'd3 && guard < 2000000) begin
            @(negedge clk);
            guard++;
            if (guard % 25000 == 0)
                $display("CVA6 Progress cyc=%0d ir=%0d f_req=%0b f_addr=%h", guard,
                         dut.i_cva6_top.gen_cva6.i_cva6.i_cva6_pipeline.csr_regfile_i.instret_q,
                         noc_req.obi_fetch_req.req, noc_req.obi_fetch_req.a.addr[31:0]);
            if (ram['hffc0] == 32'd1 && start_cyc == 0) begin
                start_cyc = longint'(cyc);
                start_ir  = longint'(dut.i_cva6_top.gen_cva6.i_cva6.i_cva6_pipeline.csr_regfile_i.instret_q);
                $display("BEGIN %0d", start_cyc);
            end
            if (ram['hffc0] == 32'd2 && elapsed == 0) begin
                elapsed = longint'(cyc) - start_cyc;
                retired = longint'(dut.i_cva6_top.gen_cva6.i_cva6.i_cva6_pipeline.csr_regfile_i.instret_q) - start_ir;
                ram['hffc7] = elapsed[31:0];
                $display("END %0d %0d", elapsed, retired);
            end
        end
        $display("CRC %h %h %h %h %h", ram['hffc1], ram['hffc2], ram['hffc3], ram['hffc4], ram['hffc5]);
        if (start_cyc == 0 || elapsed <= 0 || ram['hffc0] !== 32'd3 ||
            ram['hffc1] !== 32'he9f5 || ram['hffc2] !== 32'he714 ||
            ram['hffc3] !== 32'h1fd7 || ram['hffc4] !== 32'h8e3a ||
            ram['hffc5] !== 32'he714)
            $fatal(1, "CVA6 invalid CoreMark run status=%h", ram['hffc0]);
        $display("CVA6 COREMARK PASS cycles=%0d inst=%0d", elapsed, retired);
        $finish;
    end
endmodule
