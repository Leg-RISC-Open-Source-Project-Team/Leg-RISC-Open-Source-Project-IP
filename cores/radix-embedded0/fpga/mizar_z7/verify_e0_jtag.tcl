set script_dir [file dirname [file normalize [info script]]]
set bitfile    "$script_dir/out_e0/radix_embedded0.bit"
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

bscan_shift38 0xC0; after 10; bscan_shift38 0x80; after 80
set magic  [bscan_read_reg 0x00]
set status [bscan_read_reg 0x01]
set pc     [bscan_read_reg 0x02]
set cyc    [bscan_read_reg 0x03]
set inst   [bscan_read_reg 0x04]
set irqs   [bscan_read_reg 0x05]
set uartc  [bscan_read_reg 0x08]
set sig    [bscan_read_reg 0x20]
set cpuid  [bscan_read_reg 0x21]
set ipr0   [bscan_read_reg 0x22]
set gpio_v [bscan_read_reg 0x23]
set exc_v  [bscan_read_reg 0x24]
set crc_v  [bscan_read_reg 0x25]

puts "========================================================================"
puts " LIVE MIZAR Z7 SILICON REPORT: RADIX-EMBEDDED0 (M0, STRICT_V6M_ISA=1)"
puts [format " Magic=0x%08X ('LEG6') | Status=0x%08X | Sig=0x%08X (expect 0xE600CAFE)" $magic $status $sig]
puts "========================================================================"
puts [format "  CPUID / 2-Bit NVIC_IPR0 : 0x%08X | 0x%08X (expect 0x4C06C200 | 0xC0C0C0C0)" $cpuid $ipr0]
puts [format "  GPIO / UART / Preemption: GPIO=0x%08X | UART_Bytes=%u | ExcCounts=0x%08X (IRQs=%u)" $gpio_v $uartc $exc_v $irqs]
puts [format "  IEEE CRC32 / Resting PC : CRC32=0x%08X (expect 0xCBF43926) | PC=0x%08X | Retired=%u inst" $crc_v $pc $inst]
disconnect
exit
