ENTRY(_start)
PHDRS { code PT_LOAD FLAGS(5); constants PT_LOAD FLAGS(4); }
SECTIONS {
    . = 0x100000;
    .text : { *(.text*) } :code
    .rodata ALIGN(16) : { *(.rodata*) *(.sdata*) } :constants
    /DISCARD/ : { *(.pdr) *(.comment) *(.reginfo) *(.MIPS.abiflags) *(.gnu.attributes) *(.mdebug*) }
}
