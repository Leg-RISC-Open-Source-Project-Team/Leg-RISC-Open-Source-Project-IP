# Run in a writable build directory. No board or pin constraints required.
set root [file normalize [file join [file dirname [info script]] ../..]]
set model [lindex $argv 0]
set part [lindex $argv 1]
if {$part eq ""} { set part xc7z020clg400-2 }
if {$model ni {plus baseline performance ultra}} {error "model: plus, baseline, performance or ultra"}
set big [expr {$model in {performance ultra}}]
set cpu [expr {$big ? "radix-max9" : "radix-embedded3"}]
set_param general.maxThreads 4
set files {}
foreach f {pkg alu_shifter a32_decoder t32_decoder} {
    lappend files $root/cores/$cpu/rtl/legv7_${f}.sv
}
if {$big} {
    lappend files $root/common/legv7/leg_vfp_fpu.sv
    foreach f {leg_fast_div leg_bp_tagescl leg_dsb_cache leg_mmu_tlb leg_cache_hier max9_core} {
        lappend files $root/cores/$cpu/rtl/${f}.sv
    }
    set top radix_max9_${model}_core
    lappend files $root/cores/radix-max9-$model/rtl/$top.sv
} else {
    foreach f {vfp dual_decoder core} {
        lappend files $root/cores/radix-max0-performance/rtl/radix_max0_perf_${f}.sv
    }
    set top radix_max0_perf_core
    if {$model eq "plus"} {
        set top radix_max0_plus_core
        lappend files $root/cores/radix-max0-plus/rtl/$top.sv
    }
}
read_verilog -sv $files
synth_design -mode out_of_context -top $top -part $part -flatten_hierarchy rebuilt
create_clock -name core -period 10 [get_ports clk]
report_utilization -file util.rpt
report_utilization -hierarchical -file hierarchy.rpt
report_timing_summary -file timing.rpt
report_timing -from [all_registers] -to [all_registers] -max_paths 5 -file paths.rpt
write_checkpoint -force synth.dcp
