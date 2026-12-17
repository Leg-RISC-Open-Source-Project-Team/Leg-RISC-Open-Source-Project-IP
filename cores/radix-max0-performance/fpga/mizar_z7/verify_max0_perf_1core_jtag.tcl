set script_dir [file dirname [file normalize [info script]]]
set bit_path   "$script_dir/out_max0_perf_1core/radix_max0_perf_1core.bit"
set rpt_path   "$script_dir/silicon_max0_perf_1core_jtag_report.txt"

open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7z020*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit_path $dev
program_hw_devices $dev

proc jtag_read {addr} {
    set cmd [format "%02x" [expr {$addr & 0x3F}]]
    scan_ir_hw_jtag 6 -tdi 02
    scan_dr_hw_jtag 8 -tdi $cmd
    scan_ir_hw_jtag 6 -tdi 02
    set raw [scan_dr_hw_jtag 32 -tdi 00000000]
    return "0x[string toupper $raw]"
}

# Hold reset then release
scan_ir_hw_jtag 6 -tdi 02
scan_dr_hw_jtag 8 -tdi 80
after 50
scan_ir_hw_jtag 6 -tdi 02
scan_dr_hw_jtag 8 -tdi 00
after 250

set magic     [jtag_read 0]
set status    [jtag_read 1]
set cycles    [jtag_read 2]
set instret   [jtag_read 3]
set dual_iss  [jtag_read 4]
set dchits    [jtag_read 9]
set ptws      [jtag_read 12]
set sig       [jtag_read 32]
set midr      [jtag_read 33]
set cbar      [jtag_read 34]
set va_val    [jtag_read 35]
set irq_cnt   [jtag_read 36]
set excl_cnt  [jtag_read 37]
set vfp_val   [jtag_read 38]
set t2_val    [jtag_read 39]

set fh [open $rpt_path "w"]
puts $fh "========================================================================"
puts $fh "Mizar Z7 (xc7z020clg400-2) Physical Silicon JTAG Signoff Report"
puts $fh "Core: Radix-Max0Performance (1-Core, Legv7Max A7-Class Partial Dual-Issue)"
puts $fh "========================================================================"
puts $fh "JTAG Magic     : $magic  (Expected: 0x4D583050 'MX0P')"
puts $fh "Cluster Status : $status"
puts $fh "Signature      : $sig    (Expected: 0xA702CAFE)"
puts $fh "CP15 MIDR      : $midr   (Expected: 0x4C0FC075)"
puts $fh "CP15 CBAR      : $cbar   (Expected: 0x1F000000)"
puts $fh "MMU VA->PA Val : $va_val (Expected: 0x5C00C0DE)"
puts $fh "SGI+PPI29 IRQ  : $irq_cnt (Expected: 0x00010001)"
puts $fh "LDREX/STREX    : $excl_cnt (Expected: 0x00000064 = 100/100)"
puts $fh "VFPv3 FP32     : $vfp_val (Expected: 0x44978000 = 1212.0f)"
puts $fh "Thumb2 Kernel  : $t2_val"
puts $fh "Cycles         : $cycles"
puts $fh "Inst Retired   : $instret"
puts $fh "Dual-Issue Prs : $dual_iss"
puts $fh "L1 DCache Hits : $dchits"
puts $fh "MMU HW PTWs    : $ptws"
puts $fh "========================================================================"
close $fh

close_hw_target
disconnect_hw_server
close_hw_manager
puts "DONE_JTAG_SIGNOFF: sig=$sig dual=$dual_iss inst=$instret"
exit
