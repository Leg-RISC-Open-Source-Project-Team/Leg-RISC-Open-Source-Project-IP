.syntax unified
.arm
.section .text.start,"ax"
.global _start
_start:
    ldr sp, =0x40030000
    bl main
1:  b 1b
