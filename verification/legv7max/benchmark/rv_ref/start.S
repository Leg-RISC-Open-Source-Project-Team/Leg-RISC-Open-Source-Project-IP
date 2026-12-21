.section .text.start,"ax"
.global _start
_start:
    li sp, 0x40030000
    call main
1:  j 1b
