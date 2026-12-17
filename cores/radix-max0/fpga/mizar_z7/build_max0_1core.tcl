set script_dir [file dirname [file normalize [info script]]]
set core_dir   [file normalize "$script_dir/../.."]
set e3_dir     [file normalize "$core_dir/../radix-embedded3"]
set m9_dir     [file normalize "$core_dir/../radix-max9"]
set out_dir    "$script_dir/out_max0_1core"
file mkdir $out_dir
file copy -force "$script_dir/max0_1c.hex" "$out_dir/max0_1c.hex"
cd $out_dir

read_verilog -sv [list \
    "$e3_dir/rtl/legv7_pkg.sv" \
    "$e3_dir/rtl/legv7_alu_shifter.sv" \
    "$e3_dir/rtl/legv7_a32_decoder.sv" \
    "$e3_dir/rtl/legv7_t32_decoder.sv" \
    "$m9_dir/rtl/legv7_vfp_unit.sv" \
    "$core_dir/rtl/radix_max0_a32_decoder.sv" \
    "$core_dir/rtl/radix_max0_core.sv" \
    "$core_dir/rtl/radix_max0_cluster.sv" \
    "$script_dir/legv7_jtag_bridge.sv" \
    "$script_dir/radix_max0_1core_fpga_top.sv" \
]
read_xdc "$script_dir/mizar_z7_max0.xdc"

synth_design -top radix_max0_1core_fpga_top -part xc7z020clg400-2
opt_design
place_design
route_design -directive RuntimeOptimized
report_utilization    -file "$out_dir/route_util.rpt"
report_timing_summary -file "$out_dir/route_timing.rpt"
write_bitstream -force "$out_dir/radix_max0_1core.bit"
exit
