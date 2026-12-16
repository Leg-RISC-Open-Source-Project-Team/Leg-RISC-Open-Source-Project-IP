################################################################################
# verify_emb3_freertos_jtag.tcl
# Program Mizar Z7 (xc7z020-2) with Embedded3 + Unmodified FreeRTOS V11.1.0,
# let it run > 3,000,000 cycles (~500 ms @ 6.25 MHz), and read back all live
# task counters, tick count, queue CRCs, stack high-water marks & nesting stats!
################################################################################

set script_dir [file dirname [file normalize [info script]]]
set bitfile    "$script_dir/out_emb3_freertos/legv7_emb3_freertos.bit"

puts "=== (emb3_freertos) Connecting to Mizar Z7 JTAG hw_server ==="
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

# Pulse JTAG soft-reset and run 550 ms (~3.43 million core cycles @ 6.25 MHz!)
bscan_shift38 0xC0
after 10
bscan_shift38 0x80
after 550

# Pause TMR0 briefly? Note: queue continues streaming continuously; read Snapshot #1
set magic   [bscan_read_reg 0x00]
set status  [bscan_read_reg 0x01]
set cyc1    [bscan_read_reg 0x03]
set inst1   [bscan_read_reg 0x04]
set irqs1   [bscan_read_reg 0x05]
set msp1    [bscan_read_reg 0x06]
set psp1    [bscan_read_reg 0x07]

set sig     [bscan_read_reg 0x20]
set cntA1   [bscan_read_reg 0x21]
set cntB1   [bscan_read_reg 0x22]
set cntC1   [bscan_read_reg 0x23]
set tick1   [bscan_read_reg 0x24]
set tx_cnt  [bscan_read_reg 0x25]
set tx_crc  [bscan_read_reg 0x26]
set rx_crc  [bscan_read_reg 0x27]
set rx_err  [bscan_read_reg 0x28]
set t_viol  [bscan_read_reg 0x29]
set irq1    [bscan_read_reg 0x2A]
set irq1_n  [bscan_read_reg 0x2B]
set irq1_bp [bscan_read_reg 0x2C]
set hwm_min [bscan_read_reg 0x2D]
set tx_fail [bscan_read_reg 0x2E]
set failinf [bscan_read_reg 0x2F]
set passcyc [bscan_read_reg 0x30]
set rx_cnt  [bscan_read_reg 0x31]
set hwm_a   [bscan_read_reg 0x32]
set hwm_b   [bscan_read_reg 0x33]
set hwm_c   [bscan_read_reg 0x34]
set hwm_idl [bscan_read_reg 0x35]
set ab_sw   [bscan_read_reg 0x36]
set prio_rb [bscan_read_reg 0x37]
set idl_cnt [bscan_read_reg 0x38]
set isr0_n  [bscan_read_reg 0x39]
set checks  [bscan_read_reg 0x3A]
set stxcrc  [bscan_read_reg 0x3C]
set srxcrc  [bscan_read_reg 0x3D]

# Wait another 250 ms (~1.56 million more cycles -> ~5,000,000 cycles!) to confirm monotonic liveness
after 250
set cyc2    [bscan_read_reg 0x03]
set tick2   [bscan_read_reg 0x24]
set cntA2   [bscan_read_reg 0x21]
set cntB2   [bscan_read_reg 0x22]
set cntC2   [bscan_read_reg 0x23]
set sig2    [bscan_read_reg 0x20]
set rerr2   [bscan_read_reg 0x28]
set tviol2  [bscan_read_reg 0x29]

puts "================================================================"
puts " LIVE MIZAR Z7 SILICON REPORT: EMBEDDED3 + UNMODIFIED FREERTOS"
puts [format " Magic = 0x%08X | Status = 0x%08X | Sig = 0x%08X -> 0x%08X" $magic $status $sig $sig2]
puts "================================================================"
puts [format "  Pass Reached At Cycle        : %u (Checks = 0x%04X / expect 0x3FFF)" $passcyc $checks]
puts [format "  Live Core Cycles (Snap1->2)  : %u -> %u (>= 1,000,000 req)" $cyc1 $cyc2]
puts [format "  Total Instructions / Exceptions: %u inst / %u exc (Sustained IPC = %.3f)" $inst1 $irqs1 [expr {double($inst1)/double($cyc1)}]]
puts [format "  xTaskGetTickCount (Snap1->2) : %u -> %u (Monotonic violations = %u)" $tick1 $tick2 $tviol2]
puts [format "  Task A Counter    (Snap1->2) : %u -> %u (A<->B Time-Slice Switches = %u)" $cntA1 $cntA2 $ab_sw]
puts [format "  Task B Counter    (Snap1->2) : %u -> %u" $cntB1 $cntB2]
puts [format "  Task C Counter    (Snap1->2) : %u -> %u (Idle WFI Hook = %u)" $cntC1 $cntC2 $idl_cnt]
puts [format "  ISR->TaskC Queue  (Err/Drop) : rx_err = %u, tx_fail = %u | Drained CRC: TX=0x%08X RX=0x%08X" $rerr2 $tx_fail $stxcrc $srxcrc]
puts [format "  NVIC IPR[2] Probe Readback   : 0x%02X (expect 0xF0, 4 prio bits)" $prio_rb]
puts [format "  High-Prio IRQ1 (0x20) Preempt: total=%u | nested_in_ISR=%u | fired_under_BASEPRI=%u | ISR0_nested=%u" $irq1 $irq1_n $irq1_bp $isr0_n]
puts [format "  Stack High-Water Marks (wds) : min=%u (TaskA=%u, TaskB=%u, TaskC=%u, Idle=%u)" $hwm_min $hwm_a $hwm_b $hwm_c $hwm_idl]
puts [format "  Active Stack Pointers        : MSP=0x%08X | PSP=0x%08X | FailInfo=0x%08X" $msp1 $psp1 $failinf]

disconnect
exit
