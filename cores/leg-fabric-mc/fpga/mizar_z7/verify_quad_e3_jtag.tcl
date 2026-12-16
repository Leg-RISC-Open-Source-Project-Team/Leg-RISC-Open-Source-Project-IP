################################################################################
# verify_quad_e3_jtag.tcl
# Program Mizar Z7 (xc7z020-2) with 4-Core Radix-Embedded3 + LegFabric-MC,
# run multi-core SMP bring-up, IPI RPC, Spinlock & Global LDREX/STREX torture,
# and read back all live 4-core hardware counters via BSCANE2 USER4 (0x23).
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set bitfile    "$script_dir/out_quad_e3/leg_fabric_quad_e3.bit"

puts "=== (quad_e3_legfabric) Connecting to Mizar Z7 JTAG hw_server ==="
connect
after 300

targets -set -filter {name =~ "*xc7z020*"}
fpga -file $bitfile
after 250

jtag targets -set -filter {name =~ "*xc7z020*"}

proc bscan_shift38 {val38} {
    set seq [jtag sequence]
    $seq irshift -state IDLE -int 6 0x23
    $seq drshift -state IDLE -capture -int 38 $val38
    set raw [$seq run]
    $seq delete
    return $raw
}

proc bscan_read_reg {addr} {
    set a [expr {$addr & 0x3F}]
    set seq [jtag sequence]
    $seq irshift -state IDLE -int 6 0x23
    $seq drshift -state IDLE -int 38 $a
    $seq state IDLE 2000
    $seq drshift -state IDLE -capture -int 38 $a
    set raw_list [$seq run]
    $seq delete
    set hex [string trim [join $raw_list ""]]
    regsub {^0x} $hex "" hex
    regsub -all {[^0-9a-fA-F]} $hex "" hex
    while {[string length $hex] < 10} {
        set hex "0$hex"
    }
    set b0 [string range $hex 0 1]
    set b1 [string range $hex 2 3]
    set b2 [string range $hex 4 5]
    set b3 [string range $hex 6 7]
    return [expr "0x${b3}${b2}${b1}${b0}"]
}

# Pulse JTAG soft-reset and wait 150 ms (~937,500 cycles @ 6.25 MHz; benchmark completes in ~38,015 cycles)
bscan_shift38 0xC0
after 10
bscan_shift38 0x80
after 150

set magic    [bscan_read_reg 0x00]
set status   [bscan_read_reg 0x01]
set cyc      [bscan_read_reg 0x02]
set tot_inst [bscan_read_reg 0x03]
set inst0    [bscan_read_reg 0x04]
set inst1    [bscan_read_reg 0x05]
set inst2    [bscan_read_reg 0x06]
set inst3    [bscan_read_reg 0x07]
set pc0      [bscan_read_reg 0x08]
set pc1      [bscan_read_reg 0x09]
set pc2      [bscan_read_reg 0x0A]
set pc3      [bscan_read_reg 0x0B]
set stalls   [bscan_read_reg 0x0C]
set ex_ok    [bscan_read_reg 0x0D]
set ex_col   [bscan_read_reg 0x0E]
set ipis     [bscan_read_reg 0x0F]

set sig      [bscan_read_reg 0x20]
set ncores   [bscan_read_reg 0x21]
set mask     [bscan_read_reg 0x22]
set spin_sum [bscan_read_reg 0x23]
set excl_sum [bscan_read_reg 0x24]
set par_sum  [bscan_read_reg 0x25]
set ref_sum  [bscan_read_reg 0x26]
set retries  [bscan_read_reg 0x27]
set wall_cyc [bscan_read_reg 0x28]
set err_code [bscan_read_reg 0x2F]

puts "========================================================================"
puts " LIVE MIZAR Z7 SILICON REPORT: 4-CORE RADIX-EMBEDDED3 + LEGFABRIC-MC"
puts [format " Magic = 0x%08X ('LFMC') | Status = 0x%08X | Sig = 0x%08X ('MCPA')" $magic $status $sig]
puts "========================================================================"
puts [format "  Instantiated / Online Cores  : %u cores | Active Mask = 0x%X (expect 0xF)" $ncores $mask]
puts [format "  32-Spinlock Torture Counter  : %u (expect 1600, 0 lost updates)" $spin_sum]
puts [format "  Global LDREX/STREX Counter   : %u (expect 4800) | SW Retries = %u | HW Collisions = %u" $excl_sum $retries $ex_col]
puts [format "  4-Core Parallel Map-Reduce   : 0x%08X == Golden 0x%08X" $par_sum $ref_sum]
puts [format "  Benchmark Wall-Clock Cycles  : %u cycles (Cluster Benchmark IPC = %.3f)" $wall_cyc [expr {double($tot_inst)/double($wall_cyc > 0 ? $wall_cyc : 1)}]]
puts [format "  Per-Core Retired Instructions: C0=%u, C1=%u, C2=%u, C3=%u (Total=%u)" $inst0 $inst1 $inst2 $inst3 $tot_inst]
puts [format "  Per-Core Resting WFI PCs     : C0=0x%08X, C1=0x%08X, C2=0x%08X, C3=0x%08X" $pc0 $pc1 $pc2 $pc3]
puts [format "  LegFabric-MC Telemetry       : ArbStalls=%u | ExclCommits=%u | IPI Broadcasts=%u | Err=0x%08X" $stalls $ex_ok $ipis $err_code]

disconnect
exit
