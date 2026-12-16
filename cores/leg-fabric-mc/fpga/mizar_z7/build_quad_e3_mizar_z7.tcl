################################################################################
# build_quad_e3_mizar_z7.tcl
# Synthesize & Build 4-Core Radix-Embedded3 + LegFabric-MC Bitstream (xc7z020-2)
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set fab_dir    [file normalize "$script_dir/../.."]
set e3_dir     [file normalize "$fab_dir/../radix-embedded3"]
set out_dir    "$script_dir/out_quad_e3"
file mkdir $out_dir

file copy -force "$script_dir/mc_fw_512_even.hex" "$out_dir/mc_fw_512_even.hex"
file copy -force "$script_dir/mc_fw_512_odd.hex"  "$out_dir/mc_fw_512_odd.hex"
cd $out_dir

read_verilog -sv [list \
    "$e3_dir/rtl/legv7_pkg.sv" \
    "$e3_dir/rtl/legv7_alu_shifter.sv" \
    "$e3_dir/rtl/legv7_a32_decoder.sv" \
    "$e3_dir/rtl/legv7_t32_decoder.sv" \
    "$e3_dir/rtl/embedded3_core.sv" \
    "$e3_dir/rtl/radix_embedded3_core.sv" \
    "$fab_dir/rtl/leg_fabric_mc.sv" \
    "$fab_dir/rtl/radix_embedded3_mc_cluster.sv" \
    "$script_dir/legv7_jtag_bridge.sv" \
    "$script_dir/radix_e3_quad_fpga_top.sv" \
]

read_xdc "$script_dir/mizar_z7_quad_e3.xdc"

synth_design -top radix_e3_quad_fpga_top -part xc7z020clg400-2 -control_set_opt_threshold 16
opt_design
place_design
route_design -directive RuntimeOptimized

report_utilization    -file "$out_dir/route_util.rpt"
report_timing_summary -file "$out_dir/route_timing.rpt"

write_bitstream -force "$out_dir/leg_fabric_quad_e3.bit"
puts "BITSTREAM GENERATED: $out_dir/leg_fabric_quad_e3.bit"
exit
