ENTRY(_start)
MEMORY {
 ITCM (rwx) : ORIGIN = 0x80000000, LENGTH = 256K
 DTCM (rw)  : ORIGIN = 0x90000000, LENGTH = 256K
}
SECTIONS {
 .text : { KEEP(*(.text.init)) *(.text*) } > ITCM
 .rodata : { *(.rodata*) *(.srodata*) } > DTCM
 .data : { *(.data*) *(.sdata*) } > DTCM
 .bss : { *(.bss*) *(.sbss*) *(COMMON) } > DTCM
 __dtcm_end = .;
 .report 0x8003f000 : { KEEP(*(.report)) } > ITCM
 ASSERT(__dtcm_end < 0x9003f000, "data overlaps DTCM stack")
}
