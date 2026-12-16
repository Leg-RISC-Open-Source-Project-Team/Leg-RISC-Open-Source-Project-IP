set script_dir [file dirname [file normalize [info script]]]
set bitfile    "$script_dir/out_e0plus_dual/radix_embedded0plus_dual.bit"
connect
after 250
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
    while {[string length $hex] < 10} { set hex "0$hex" }
    set b0 [string range $hex 0 1]; set b1 [string range $hex 2 3]
    set b2 [string range $hex 4 5]; set b3 [string range $hex 6 7]
    return [expr "0x${b3}${b2}${b1}${b0}"]
}

bscan_shift38 0xC0; after 10; bscan_shift38 0x80; after 100
set magic   [bscan_read_reg 0x00]
set tot_ins [bscan_read_reg 0x03]
set i0      [bscan_read_reg 0x04]
set i1      [bscan_read_reg 0x05]
set fgpio   [bscan_read_reg 0x08]
set iow     [bscan_read_reg 0x09]
set sig     [bscan_read_reg 0x20]
set cpuid   [bscan_read_reg 0x21]
set mput    [bscan_read_reg 0x22]
set mpuf    [bscan_read_reg 0x23]
set iocyc   [bscan_read_reg 0x24]
set gpio_mb [bscan_read_reg 0x25]
set spin_s  [bscan_read_reg 0x26]

puts "========================================================================"
puts " LIVE MIZAR Z7 SILICON REPORT: DUAL-CORE RADIX-EMBEDDED0PLUS (M0+)"
puts [format " Magic=0x%08X ('M0P2') | Sig=0x%08X (expect 0xE60BCAFE)" $magic $sig]
puts "========================================================================"
puts [format "  CPUID / PMSAv6 MPU_TYPE  : 0x%08X | 0x%08X (expect 0x4C06C601 | 0x00000800)" $cpuid $mput]
puts [format "  SRAM VTOR & MPU Recovery : Precise PMSAv6 Faults Caught & Recovered = %u (expect 1)" $mpuf]
puts [format "  1-Cycle Fast IOPORT      : 4 Atomic Ops = %u cyc | Dual-Core GPIO = 0x%08X (Writes=%u)" $iocyc $fgpio $iow]
puts [format "  Dual-Core Spinlock       : %u / 600 | Retired Instructions: C0=%u, C1=%u (Total=%u)" $spin_s $i0 $i1 $tot_ins]
disconnect
exit
