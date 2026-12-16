################################################################################
# build_mizar_z7_freertos.tcl
# Synthesize & Build Embedded3 + Unmodified FreeRTOS V11.1.0 Bitstream (xc7z020-2)
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set core_dir   [file normalize "$script_dir/../.."]
set out_dir    "$script_dir/out_emb3_freertos"
file mkdir $out_dir

file copy -force "$core_dir/sw/freertos_demo/fw_even.hex" "$out_dir/fw_even.hex"
file copy -force "$core_dir/sw/freertos_demo/fw_odd.hex"  "$out_dir/fw_odd.hex"
cd $out_dir

read_verilog -sv [list \
    "$core_dir/rtl/legv7_pkg.sv" \
    "$core_dir/rtl/legv7_alu_shifter.sv" \
    "$core_dir/rtl/legv7_a32_decoder.sv" \
    "$core_dir/rtl/legv7_t32_decoder.sv" \
    "$core_dir/rtl/embedded3_core.sv" \
    "$core_dir/rtl/embedded3_mcu_soc.sv" \
    "$script_dir/legv7_jtag_bridge.sv" \
    "$script_dir/embedded3_freertos_fpga_top.sv" \
]

read_xdc "$script_dir/mizar_z7_emb3.xdc"

synth_design -top embedded3_freertos_fpga_top -part xc7z020clg400-2 -directive RuntimeOptimized
opt_design   -directive RuntimeOptimized
place_design -directive RuntimeOptimized
route_design -directive RuntimeOptimized

report_utilization    -file "$out_dir/route_util.rpt"
report_timing_summary -file "$out_dir/route_timing.rpt"

write_bitstream -force "$out_dir/legv7_emb3_freertos.bit"
puts "BITSTREAM GENERATED: $out_dir/legv7_emb3_freertos.bit"
exit
