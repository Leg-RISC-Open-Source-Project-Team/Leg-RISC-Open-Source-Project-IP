################################################################################
# create_max9_zynq_bd.tcl
# Vivado IP Integrator Block Design Script for Max9 + Zynq-7020 S_AXI_HP0 SoC
# Target Board: Mizar Z7 (xc7z020clg400-2)
#
# Connects:
#   - processing_system7_0 (PS7 DDR3 512MB, FCLK_CLK0 = 50MHz, FCLK_RESET0_N,
#     S_AXI_HP0 enabled @ 64-bit AXI3)
#   - max9_zynq_linux_soc (M_AXI_HP0 -> S_AXI_HP0 clamped to 64MB 0x1000_0000..0x13FF_FFFF)
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set proj_dir   "$script_dir/vivado_proj"
set rtl_dir    [file normalize "$script_dir/../rtl"]

create_project -force max9_zynq_linux $proj_dir -part xc7z020clg400-2

add_files -norecurse [list \
    "$rtl_dir/legv7_pkg.sv" \
    "$rtl_dir/legv7_alu_shifter.sv" \
    "$rtl_dir/legv7_vfp_unit.sv" \
    "$rtl_dir/legv7_a32_decoder.sv" \
    "$rtl_dir/legv7_t32_decoder.sv" \
    "$rtl_dir/max9_core.sv" \
    "$rtl_dir/max9_zynq_linux_soc.sv" \
    "$rtl_dir/max9_zynq_soc_wrapper.v" \
]

create_bd_design "system_max9_linux"

# 1. Instantiate Zynq-7020 Processing System (PS7) with 64-bit S_AXI_HP0 Slave
set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0]
set_property -dict [list \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {50.0} \
    CONFIG.PCW_USE_M_AXI_GP0            {0} \
    CONFIG.PCW_USE_S_AXI_HP0            {1} \
    CONFIG.PCW_S_AXI_HP0_DATA_WIDTH     {64} \
] $ps7

# 2. Instantiate Reset Synchronizer for 50 MHz FCLK_CLK0 domain
set rst_gen [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_ps7_50M]

# 3. Instantiate Max9 Linux SoC via RTL Module Reference
set max9_soc [create_bd_cell -type module -reference max9_zynq_soc_wrapper u_max9_soc]

# 4. External Fixed-IO, DDR3 &PL UART Console Ports
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" Master "Disable" Slave "Disable"} $ps7

create_bd_port -dir O uart_tx
create_bd_port -dir I uart_rx
create_bd_port -dir O soc_linux_pass

# 5. Wire Clocks, Resets & 64-bit AXI3 S_AXI_HP0 Direct Path
connect_bd_net [get_bd_pins processing_system7_0/FCLK_CLK0] \
               [get_bd_pins processing_system7_0/S_AXI_HP0_ACLK] \
               [get_bd_pins rst_ps7_50M/slowest_sync_clk] \
               [get_bd_pins u_max9_soc/clk]

connect_bd_net [get_bd_pins processing_system7_0/FCLK_RESET0_N] \
               [get_bd_pins rst_ps7_50M/ext_reset_in]

connect_bd_net [get_bd_pins rst_ps7_50M/peripheral_aresetn] \
               [get_bd_pins u_max9_soc/rst_n]

connect_bd_intf_net [get_bd_intf_pins u_max9_soc/m_axi_hp0] \
                    [get_bd_intf_pins processing_system7_0/S_AXI_HP0]

connect_bd_net [get_bd_pins u_max9_soc/uart_tx]        [get_bd_ports uart_tx]
connect_bd_net [get_bd_pins u_max9_soc/uart_rx]        [get_bd_ports uart_rx]
connect_bd_net [get_bd_pins u_max9_soc/soc_linux_pass] [get_bd_ports soc_linux_pass]

# 6. Assign 64MB PS DDR3 Physical Address Segment [0x1000_0000 .. 0x13FF_FFFF]
assign_bd_address -offset 0x10000000 -range 0x04000000 \
    -target_address_space [get_bd_addr_spaces u_max9_soc/m_axi_hp0] \
    [get_bd_addr_segs processing_system7_0/S_AXI_HP0/HP0_DDR_LOWOCM]

validate_bd_design
save_bd_design
puts "SUCCESS: Zynq-7020 S_AXI_HP0 + Max9 Linux SoC Block Design Validated!"
