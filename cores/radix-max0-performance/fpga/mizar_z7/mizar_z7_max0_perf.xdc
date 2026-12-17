################################################################################
# mizar_z7_legv7.xdc
# Physical Pin & Timing Constraints for Mizar Z7 (xc7z020clg400-2)
################################################################################

# 50 MHz PL Oscillator on H16 (20.000 ns)
set_property PACKAGE_PIN H16 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -period 20.000 -name sys_clk_50m [get_ports clk]

# Generated 6.25 MHz Core Clock (160.000 ns) for full single-cycle SDIV/UDIV & VFPv3 timing closure
create_generated_clock -name core_clk_6m25 -source [get_ports clk] -divide_by 8 [get_pins {clk_div_reg[2]/Q}]

# Asynchronous Clock Group between JTAG TCK and Core Clock
create_clock -period 100.000 -name jtag_tck [get_pins u_jtag/u_bscan/TCK]
set_clock_groups -asynchronous -group [get_clocks {sys_clk_50m core_clk_6m25}] -group [get_clocks jtag_tck]

# Active-Low Reset Push Button (PL_KEY1)
set_property PACKAGE_PIN R19 [get_ports PL_KEY1]
set_property IOSTANDARD LVCMOS33 [get_ports PL_KEY1]
set_false_path -from [get_ports PL_KEY1]

# 4x Active-Low Status LEDs
set_property PACKAGE_PIN G14 [get_ports PL_LED1]
set_property PACKAGE_PIN C20 [get_ports PL_LED2]
set_property PACKAGE_PIN B20 [get_ports PL_LED3]
set_property PACKAGE_PIN H17 [get_ports PL_LED4]

set_property IOSTANDARD LVCMOS33 [get_ports PL_LED1]
set_property IOSTANDARD LVCMOS33 [get_ports PL_LED2]
set_property IOSTANDARD LVCMOS33 [get_ports PL_LED3]
set_property IOSTANDARD LVCMOS33 [get_ports PL_LED4]
