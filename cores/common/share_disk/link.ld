ENTRY(entry)
SECTIONS
{
    . = 0;
    .text : { *(.entry) *(.text .text.*) *(.rodata .rodata.*) . = ALIGN(4); mister_driver = .; }
    .bad : { *(.data .data.*) *(.bss .bss.*) *(COMMON) *(.got .got.*) }
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) }
}
