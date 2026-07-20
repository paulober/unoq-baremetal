/* QEMU 'virt' loads a -kernel image at 0x40080000 and jumps there, so the code
 * is linked to that address. */

ENTRY(_start)

SECTIONS
{
    . = 0x40080000;

    .text   : { *(.text*)   }
    .rodata : { *(.rodata*) }
    .data   : { *(.data*)   }
    .bss    : { *(.bss*) *(COMMON) }
}
