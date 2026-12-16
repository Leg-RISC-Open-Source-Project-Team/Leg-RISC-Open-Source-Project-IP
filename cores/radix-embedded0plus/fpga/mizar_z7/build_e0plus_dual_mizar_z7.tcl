set script_dir [file dirname [file normalize [info script]]]
set core_dir   [file normalize "$script_dir/../.."]
set e3_dir     [file normalize "$core_dir/../radix-embedded3"]
set fab_dir    [file normalize "$core_dir/../leg-fabric-mc"]
set out_dir    "$script_dir/out_e0plus_dual"
file mkdir $out_dir
file copy -force "$core_dir/sw/m0p_fw_even.hex" "$out_dir/m0p_fw_even.hex"
file copy -force "$core_dir/sw/m0p_fw_odd.hex"  "$out_dir/m0p_fw_odd.hex"
cd $out_dir

read_verilog -sv [list \
    "$e3_dir/rtl/legv7_pkg.sv" \
    "$e3_dir/rtl/legv7_alu_shifter.sv" \
    "$e3_dir/rtl/legv7_a32_decoder.sv" \
    "$e3_dir/rtl/legv7_t32_decoder.sv" \
    "$fab_dir/rtl/leg_fabric_mc.sv" \
    "$core_dir/rtl/radix_embedded0plus_core.sv" \
    "$core_dir/rtl/radix_embedded0plus_dual_mcu_soc.sv" \
    "$script_dir/legv7_jtag_bridge.sv" \
    "$script_dir/radix_e0plus_dual_fpga_top.sv" \
]
read_xdc "$script_dir/mizar_z7_e0plus_dual.xdc"

synth_design -top radix_e0plus_dual_fpga_top -part xc7z020clg400-2
opt_design
place_design
route_design -directive RuntimeOptimized
report_utilization    -file "$out_dir/route_util.rpt"
report_timing_summary -file "$out_dir/route_timing.rpt"
write_bitstream -force "$out_dir/radix_embedded0plus_dual.bit"
exit
