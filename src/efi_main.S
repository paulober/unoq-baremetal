// UEFI application entry. Loaded by U-Boot's EFI loader on the QRB2210.
//
// Runs as a firmware guest (ConOut) until ExitBootServices, then drives the
// hardware directly: own GENI UART, GICv3, EL1 virtual timer, watchdog, shell.

.section .text
.global efi_main
efi_main:
    stp x29, x30, [sp, #-16]!
    bl  efi_init                // x0=ImageHandle, x1=SystemTable
    adr x0, msg_boot
    bl  efi_puts
    adr x0, msg_geni
    bl  geni_puts               // own driver, firmware still up

    bl  efi_exit_boot_services  // past this point the machine is ours
    adr x0, msg_own
    bl  geni_puts

    // Report the exception level UEFI left us at.
    adr x0, msg_el
    bl  geni_puts
    mrs x0, CurrentEL
    lsr x0, x0, #2
    add w0, w0, #'0'
    bl  geni_putc
    adr x0, nl
    bl  geni_puts

    // Install vectors and take over interrupts.
    adr x0, vectors
    msr VBAR_EL1, x0
    bl  gicv3_init
    bl  timer_init
    msr DAIFClr, #2             // unmask IRQ
    bl  leds_init
    bl  shell_run               // never returns

.section .rodata
msg_boot: .asciz "uno-q: UEFI guest up (ConOut)\r\n"
msg_geni: .asciz "uno-q: GENI UART driver up\r\n"
msg_own:  .asciz "uno-q: ExitBootServices done, running bare metal\r\n"
msg_el:   .asciz "uno-q: CurrentEL = EL"
nl:       .asciz "\r\n"
