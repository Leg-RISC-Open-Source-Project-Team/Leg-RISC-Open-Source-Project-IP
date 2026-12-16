`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
// max9_zynq_soc_wrapper.v
// Verilog-2001 Wrapper with Xilinx AXI3 X_INTERFACE_INFO Attributes for
// Seamless Vivado IP Integrator Block Design Connection to PS7 S_AXI_HP0
////////////////////////////////////////////////////////////////////////////////

module max9_zynq_soc_wrapper #(
    parameter integer PATENT_EPOCH   = 2026,
    parameter [31:0]  RESET_PC       = 32'h1000_0000,
    parameter integer CLK_FREQ_HZ    = 50000000,
    parameter integer UART_BAUD_RATE = 115200
)(
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF m_axi_hp0, ASSOCIATED_RESET rst_n, FREQ_HZ 50000000" *)
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    input  wire        clk,

    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst_n RST" *)
    input  wire        rst_n,

    // 64-bit AXI3 Master -> processing_system7_0/S_AXI_HP0
    (* X_INTERFACE_PARAMETER = "PROTOCOL AXI3, DATA_WIDTH 64, ADDR_WIDTH 32, ID_WIDTH 6" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWID" *)    output wire [5:0]  m_axi_hp0_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWADDR" *)  output wire [31:0] m_axi_hp0_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWLEN" *)   output wire [3:0]  m_axi_hp0_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWSIZE" *)  output wire [2:0]  m_axi_hp0_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWBURST" *) output wire [1:0]  m_axi_hp0_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWLOCK" *)  output wire [1:0]  m_axi_hp0_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWCACHE" *) output wire [3:0]  m_axi_hp0_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWPROT" *)  output wire [2:0]  m_axi_hp0_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWQOS" *)   output wire [3:0]  m_axi_hp0_awqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWVALID" *) output wire        m_axi_hp0_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 AWREADY" *) input  wire        m_axi_hp0_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WID" *)     output wire [5:0]  m_axi_hp0_wid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WDATA" *)   output wire [63:0] m_axi_hp0_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WSTRB" *)   output wire [7:0]  m_axi_hp0_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WLAST" *)   output wire        m_axi_hp0_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WVALID" *)  output wire        m_axi_hp0_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 WREADY" *)  input  wire        m_axi_hp0_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 BID" *)     input  wire [5:0]  m_axi_hp0_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 BRESP" *)   input  wire [1:0]  m_axi_hp0_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 BVALID" *)  input  wire        m_axi_hp0_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 BREADY" *)  output wire        m_axi_hp0_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARID" *)    output wire [5:0]  m_axi_hp0_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARADDR" *)  output wire [31:0] m_axi_hp0_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARLEN" *)   output wire [3:0]  m_axi_hp0_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARSIZE" *)  output wire [2:0]  m_axi_hp0_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARBURST" *) output wire [1:0]  m_axi_hp0_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARLOCK" *)  output wire [1:0]  m_axi_hp0_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARCACHE" *) output wire [3:0]  m_axi_hp0_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARPROT" *)  output wire [2:0]  m_axi_hp0_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARQOS" *)   output wire [3:0]  m_axi_hp0_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARVALID" *) output wire        m_axi_hp0_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 ARREADY" *) input  wire        m_axi_hp0_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RID" *)     input  wire [5:0]  m_axi_hp0_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RDATA" *)   input  wire [63:0] m_axi_hp0_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RRESP" *)   input  wire [1:0]  m_axi_hp0_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RLAST" *)   input  wire        m_axi_hp0_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RVALID" *)  input  wire        m_axi_hp0_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_hp0 RREADY" *)  output wire        m_axi_hp0_rready,

    output wire        uart_tx,
    input  wire        uart_rx,
    output wire        soc_linux_pass
);

    wire        unused_sim_uart_valid;
    wire [7:0]  unused_sim_uart_byte;
    wire [31:0] unused_boot_stage;
    wire [31:0] unused_pass_magic;

    max9_zynq_linux_soc #(
        .PATENT_EPOCH   (PATENT_EPOCH),
        .RESET_PC       (RESET_PC),
        .CLK_FREQ_HZ    (CLK_FREQ_HZ),
        .UART_BAUD_RATE (UART_BAUD_RATE)
    ) u_soc (
        .clk               (clk),
        .rst_n             (rst_n),
        .m_axi_hp0_awid    (m_axi_hp0_awid),
        .m_axi_hp0_awaddr  (m_axi_hp0_awaddr),
        .m_axi_hp0_awlen   (m_axi_hp0_awlen),
        .m_axi_hp0_awsize  (m_axi_hp0_awsize),
        .m_axi_hp0_awburst (m_axi_hp0_awburst),
        .m_axi_hp0_awlock  (m_axi_hp0_awlock),
        .m_axi_hp0_awcache (m_axi_hp0_awcache),
        .m_axi_hp0_awprot  (m_axi_hp0_awprot),
        .m_axi_hp0_awqos   (m_axi_hp0_awqos),
        .m_axi_hp0_awvalid (m_axi_hp0_awvalid),
        .m_axi_hp0_awready (m_axi_hp0_awready),
        .m_axi_hp0_wid     (m_axi_hp0_wid),
        .m_axi_hp0_wdata   (m_axi_hp0_wdata),
        .m_axi_hp0_wstrb   (m_axi_hp0_wstrb),
        .m_axi_hp0_wlast   (m_axi_hp0_wlast),
        .m_axi_hp0_wvalid  (m_axi_hp0_wvalid),
        .m_axi_hp0_wready  (m_axi_hp0_wready),
        .m_axi_hp0_bid     (m_axi_hp0_bid),
        .m_axi_hp0_bresp   (m_axi_hp0_bresp),
        .m_axi_hp0_bvalid  (m_axi_hp0_bvalid),
        .m_axi_hp0_bready  (m_axi_hp0_bready),
        .m_axi_hp0_arid    (m_axi_hp0_arid),
        .m_axi_hp0_araddr  (m_axi_hp0_araddr),
        .m_axi_hp0_arlen   (m_axi_hp0_arlen),
        .m_axi_hp0_arsize  (m_axi_hp0_arsize),
        .m_axi_hp0_arburst (m_axi_hp0_arburst),
        .m_axi_hp0_arlock  (m_axi_hp0_arlock),
        .m_axi_hp0_arcache (m_axi_hp0_arcache),
        .m_axi_hp0_arprot  (m_axi_hp0_arprot),
        .m_axi_hp0_arqos   (m_axi_hp0_arqos),
        .m_axi_hp0_arvalid (m_axi_hp0_arvalid),
        .m_axi_hp0_arready (m_axi_hp0_arready),
        .m_axi_hp0_rid     (m_axi_hp0_rid),
        .m_axi_hp0_rdata   (m_axi_hp0_rdata),
        .m_axi_hp0_rresp   (m_axi_hp0_rresp),
        .m_axi_hp0_rlast   (m_axi_hp0_rlast),
        .m_axi_hp0_rvalid  (m_axi_hp0_rvalid),
        .m_axi_hp0_rready  (m_axi_hp0_rready),
        .uart_tx           (uart_tx),
        .uart_rx           (uart_rx),
        .sim_uart_valid    (unused_sim_uart_valid),
        .sim_uart_byte     (unused_sim_uart_byte),
        .soc_boot_stage    (unused_boot_stage),
        .soc_pass_magic    (unused_pass_magic),
        .soc_linux_pass    (soc_linux_pass)
    );

endmodule
