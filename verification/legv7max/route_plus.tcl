# Run from the Plus synthesis output directory.
open_checkpoint synth.dcp
set_param general.maxThreads 4
create_clock -name core -period 200 [get_ports clk]
opt_design
place_design
route_design
report_route_status -file routed_status.rpt
report_utilization -file routed_util.rpt
report_timing_summary -file routed_timing.rpt
report_timing -from [all_registers] -to [all_registers] -max_paths 5 -file routed_paths.rpt
