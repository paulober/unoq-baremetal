// UEFI boot-services wrappers. Valid only before ExitBootServices.
//
// SystemTable layout used here:
//   +64  ConOut        (+8 OutputString)
//   +96  BootServices  (+56 GetMemoryMap, +232 ExitBootServices)

.section .text

// efi_init(x0 = ImageHandle, x1 = SystemTable): stash both.
.global efi_init
efi_init:
    adr x2, g_imghandle
    str x0, [x2]
    adr x2, g_systab
    str x1, [x2]
    ret

// efi_puts(x0 = ASCII string): widen to UTF-16 and print via ConOut.
.global efi_puts
efi_puts:
    stp x29, x30, [sp, #-16]!
    adr x1, g_wbuf
1:  ldrb w2, [x0], #1
    strh w2, [x1], #2
    cbnz w2, 1b
    adr x2, g_systab
    ldr x2, [x2]
    ldr x0, [x2, #64]           // ConOut (the "This" argument)
    adr x1, g_wbuf
    ldr x9, [x0, #8]            // OutputString
    blr x9
    ldp x29, x30, [sp], #16
    ret

// efi_exit_boot_services(): fetch the memory map for its MapKey, then exit.
// Past this point there is no ConOut or UEFI. Returns EFI_STATUS in x0.
//   GetMemoryMap(&MapSize, MapBuf, &MapKey, &DescSize, &DescVer)
//   ExitBootServices(ImageHandle, MapKey)
.global efi_exit_boot_services
efi_exit_boot_services:
    stp x29, x30, [sp, #-32]!
    str x19, [sp, #16]
    adr x19, g_systab
    ldr x19, [x19]
    ldr x19, [x19, #96]         // BootServices
    adr x0, g_mapsize
    mov x1, #16384
    str x1, [x0]
    adr x1, g_mapbuf
    adr x2, g_mapkey
    adr x3, g_descsize
    adr x4, g_descver
    ldr x9, [x19, #56]
    blr x9
    adr x0, g_imghandle
    ldr x0, [x0]
    adr x1, g_mapkey
    ldr x1, [x1]
    ldr x9, [x19, #232]
    blr x9
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.section .data
.balign 8
g_imghandle: .quad 0
g_systab:    .quad 0

.section .bss
.balign 2
g_wbuf: .skip 512               // UTF-16, up to 255 chars

.balign 8
g_mapsize:  .skip 8
g_mapkey:   .skip 8
g_descsize: .skip 8
g_descver:  .skip 8
g_mapbuf:   .skip 16384
