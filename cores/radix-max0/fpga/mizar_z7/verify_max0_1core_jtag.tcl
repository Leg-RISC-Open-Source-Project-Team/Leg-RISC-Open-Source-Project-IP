set script_dir [file dirname [file normalize [info script]]]
set bitfile    "$script_dir/out_max0_1core/radix_max0_1core.bit"
connect; after 250
targets -set -filter {name =~ "*xc7z020*"}
fpga -file $bitfile; after 250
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
    while {[string length $hex] < 10} { set hex "0$hex" }
    set b0 [string range $hex 0 1]; set b1 [string range $hex 2 3]
    set b2 [string range $hex 4 5]; set b3 [string range $hex 6 7]
    return [expr "0x${b3}${b2}${b1}${b0}"]
}

bscan_shift38 0xC0; after 10; bscan_shift38 0x80; after 100
set magic  [bscan_read_reg 0x00]
set inst0  [bscan_read_reg 0x04]
set dchits [bscan_read_reg 0x08]
set ptws   [bscan_read_reg 0x0B]
set sig    [bscan_read_reg 0x20]
set midr   [bscan_read_reg 0x21]
set cbar   [bscan_read_reg 0x22]
set va_val [bscan_read_reg 0x23]
set irqs   [bscan_read_reg 0x24]
set excl_c [bscan_read_reg 0x25]
set vfp_v  [bscan_read_reg 0x26]
puts "========================================================================"
puts " LIVE MIZAR Z7 SINGLE-CORE REPORT: RADIX-MAX0 (MPCORE-CLASS, MMU+VFP)"
puts [format " Magic=0x%08X | Sig=0x%08X (expect 0x114CCAFE) | MIDR=0x%08X | CBAR=0x%08X" $magic $sig $midr $cbar]
puts [format " 2-Level MMU VA(0x80000000)=0x%08X (PTWs=%u, DCacheHits=%u) | SGI+PPI29=0x%08X" $va_val $ptws $dchits $irqs]
puts [format " LDREX/STREX=%u/100 | Hardware VFP FP32=0x%08X (expect 0x44978000) | Retired=%u" $excl_c $vfp_v $inst0]
puts "========================================================================"
disconnect
exit
