.section .text.init
.globl _start
.option norvc
_start:
  lui sp, 0x90040
  addi sp, sp, -16
  call main
  mv gp, a0
  j bench_done
.org 0xf0
.globl bench_done
bench_done:
  j bench_done
