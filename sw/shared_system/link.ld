ENTRY(_start)
MEMORY {
 ITCM (rwx) : ORIGIN = 0x80000000, LENGTH = 256K
 DTCM (rw) : ORIGIN = 0x90000000, LENGTH = 256K
}
SECTIONS {
 .text : { KEEP(*(.text.init)) *(.text*) } > ITCM
 .rodata : { *(.rodata*) *(.srodata*) } > ITCM
 .data : { *(.data*) *(.sdata*) } > DTCM
 .bss : { *(.bss*) *(.sbss*) *(COMMON) } > DTCM
 ASSERT(SIZEOF(.data) == 0, "no preinitialized DTCM data permitted")
 .report 0x8003f000 : { KEEP(*(.report)) } > ITCM
}
