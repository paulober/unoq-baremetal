// QEMU 'virt' prototype: the OS bring-up worked out before the board port.
// PL011 UART at 0x09000000, GICv2, EL1 physical timer. Quit QEMU: Ctrl-A x.
//
// This is the QEMU-side sketch. The board version (../../src) replaces the
// PL011 UART with the GENI serial engine and GICv2 with GICv3.

.section .text
.global _start

// puts(x0 = string): write until NUL. Leaf.
_puts:
    movz x1, #0x0900, lsl #16
_puts_loop:
    ldrb w4, [x0]
    cbz  w4, _puts_ret
    strb w4, [x1]
    add  x0, x0, #1
    b    _puts_loop
_puts_ret:
    ret

// putc(w0 = byte). Leaf.
putc:
    movz x1, #0x0900, lsl #16
    strb w0, [x1]
    ret

// getc(): block until a byte arrives, return it in w0. Leaf.
// Flag register at 0x18, RXFE (RX empty) is bit 4.
getc:
    movz x1, #0x0900, lsl #16
1:  ldr  w2, [x1, #0x18]
    tbnz w2, #4, 1b
    ldrb w0, [x1]
    ret

// gets(x0 = buffer): read a line, echo it, NUL-terminate. Non-leaf.
gets:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
    mov x20, x0                 // write pointer (survives getc/putc)
gets_loop:
    bl  getc
    cmp w0, #13                 // CR (interactive Enter)
    b.eq gets_done
    cmp w0, #10                 // LF (piped Enter)
    b.eq gets_done
    bl  putc
    strb w0, [x20]
    add x20, x20, #1
    b   gets_loop
gets_done:
    strb wzr, [x20]
    adr x0, nl
    bl  _puts
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// streq(x0, x1): 1 if the NUL-terminated strings are equal, else 0. Leaf.
streq:
    ldrb w2, [x0]
    ldrb w3, [x1]
    cmp  w2, w3
    b.ne streq_ne
    cbz  w2, streq_eq
    add  x0, x0, #1
    add  x1, x1, #1
    b    streq
streq_ne:
    mov w0, #0
    ret
streq_eq:
    mov w0, #1
    ret

// str_to_uint(x0 = decimal string): parse to a number in x0. Leaf.
str_to_uint:
    mov x2, #0                  // accumulator
    mov x3, #10
stu_loop:
    ldrb w1, [x0]
    cmp  w1, #'0'
    b.lo stu_done
    cmp  w1, #'9'
    b.hi stu_done
    sub  w1, w1, #'0'
    mul  x2, x2, x3
    add  x2, x2, x1
    add  x0, x0, #1
    b    stu_loop
stu_done:
    mov x0, x2
    ret

// print_hex(x0): print x0 as 16 hex digits. Non-leaf.
print_hex:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
    mov x19, x0                 // value survives the putc calls
    mov x20, #60                // top nibble first
ph_loop:
    lsr x0, x19, x20
    and x0, x0, #0xf
    cmp x0, #10
    b.lo 1f
    add w0, w0, #('a'-10)
    b   2f
1:  add w0, w0, #'0'
2:  bl  putc
    subs x20, x20, #4
    b.ge ph_loop
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// greet(): print the banner. Non-leaf.
greet:
    stp x29, x30, [sp, #-16]!
    adr x0, msg1
    bl  _puts
    adr x0, msg2
    bl  _puts
    ldp x29, x30, [sp], #16
    ret

// Vector table: 16 entries, 0x80 bytes each, 2 KiB aligned.
.balign 0x800
vectors:
    b hang            // Sync   Cur EL, SP0
.balign 0x80
    b hang            // IRQ    Cur EL, SP0
.balign 0x80
    b hang            // FIQ    Cur EL, SP0
.balign 0x80
    b hang            // SError Cur EL, SP0
.balign 0x80
    b sync_handler    // Sync   Cur EL, SPx   (svc lands here)
.balign 0x80
    b irq_handler     // IRQ    Cur EL, SPx   (timer lands here)
.balign 0x80
    b hang            // FIQ    Cur EL, SPx
.balign 0x80
    b hang            // SError Cur EL, SPx

hang:
    b hang

// sync_handler: report ESR and return. May call _puts/print_hex (they clobber
// x0..x18); eret uses ELR/SPSR, which bl does not touch.
sync_handler:
    adr x0, exc_msg
    bl  _puts
    mrs x0, ESR_EL1
    bl  print_hex
    adr x0, nl
    bl  _puts
    eret

// irq_handler: timer IRQ. Preempts arbitrary code, so every register it touches
// is saved. GICv2 CPU interface (MMIO) at 0x08010000.
irq_handler:
    stp x0, x1, [sp, #-48]!
    stp x2, x3, [sp, #16]
    stp x4, x30, [sp, #32]

    movz x0, #0x0801, lsl #16
    ldr  w2, [x0, #0x0C]       // GICC_IAR: ack, read INTID

    adr x0, tick_count         // bump the tick counter
    ldr x1, [x0]
    add x1, x1, #1
    str x1, [x0]

    mrs x0, CNTFRQ_EL0         // re-arm for the next interval
    msr CNTP_TVAL_EL0, x0

    movz x0, #0x0801, lsl #16
    str  w2, [x0, #0x10]       // GICC_EOIR: end of interrupt

    ldp x4, x30, [sp, #32]
    ldp x2, x3, [sp, #16]
    ldp x0, x1, [sp], #48
    eret

// gic_timer_init: GICv2 distributor + CPU interface, EL1 physical timer.
// QEMU 'virt': GICD 0x08000000, GICC 0x08010000, timer PPI = INTID 30.
gic_timer_init:
    movz x0, #0x0800, lsl #16
    mov  w1, #1
    str  w1, [x0, #0x000]      // GICD_CTLR enable
    mov  w1, #(1<<30)
    str  w1, [x0, #0x100]      // GICD_ISENABLER0: enable INTID 30
    movz x0, #0x0801, lsl #16
    mov  w1, #0xF0
    str  w1, [x0, #0x004]      // GICC_PMR: open the priority mask
    mov  w1, #1
    str  w1, [x0, #0x000]      // GICC_CTLR enable
    mrs  x0, CNTFRQ_EL0
    msr  CNTP_TVAL_EL0, x0     // one-second countdown
    mov  x0, #1
    msr  CNTP_CTL_EL0, x0      // ENABLE, IMASK clear
    ret

_start:
    ldr x0, =stack_top
    mov sp, x0

    adr x0, vectors            // install vectors before the first svc
    msr VBAR_EL1, x0

    bl   greet
    adr  x0, done_msg
    bl   _puts

    // current exception level
    adr  x0, el_msg
    bl   _puts
    mrs  x0, CurrentEL
    lsr  x0, x0, #2
    add  w0, w0, #'0'
    bl   putc
    adr  x0, nl
    bl   _puts

    // print_hex smoke test
    adr  x0, hex_pre
    bl   _puts
    movz x0, #0xBEEF
    movk x0, #0xDEAD, lsl #16
    bl   print_hex
    adr  x0, nl
    bl   _puts

    // trigger a synchronous exception and return from it
    adr  x0, svc_msg
    bl   _puts
    svc  #0
    adr  x0, back_msg
    bl   _puts

    bl   gic_timer_init
    msr  DAIFClr, #2           // unmask IRQ

// Shell with a linear command chain (the board version uses a dispatch table).
shell_loop:
    adr  x0, prompt
    bl   _puts
    adr  x0, linebuf
    bl   gets

    adr  x0, linebuf           // streq consumes x0/x1, reload before each
    adr  x1, cmd_help
    bl   streq
    cbnz w0, sh_help
    adr  x0, linebuf
    adr  x1, cmd_el
    bl   streq
    cbnz w0, sh_el
    adr  x0, linebuf
    adr  x1, cmd_uptime
    bl   streq
    cbnz w0, sh_uptime
    adr  x0, linebuf           // leading digit -> treat the line as a number
    ldrb w1, [x0]
    cmp  w1, #'0'
    b.lo sh_unknown
    cmp  w1, #'9'
    b.hi sh_unknown
    b    sh_num

sh_unknown:
    adr  x0, unknown_msg
    bl   _puts
    b    shell_loop

sh_num:
    adr  x0, linebuf
    bl   str_to_uint
    mov  x19, x0
    adr  x0, hex_pre
    bl   _puts
    mov  x0, x19
    bl   print_hex
    adr  x0, nl
    bl   _puts
    b    shell_loop

sh_help:
    adr  x0, help_msg
    bl   _puts
    b    shell_loop

sh_el:
    adr  x0, el_msg
    bl   _puts
    mrs  x0, CurrentEL
    lsr  x0, x0, #2
    add  w0, w0, #'0'
    bl   putc
    adr  x0, nl
    bl   _puts
    b    shell_loop

sh_uptime:
    adr  x0, up_pre
    bl   _puts
    adr  x0, tick_count
    ldr  x0, [x0]
    bl   print_hex
    adr  x0, nl
    bl   _puts
    b    shell_loop

.section .data
msg1:     .asciz "Hello "
msg2:     .asciz "world\n"
done_msg: .asciz "DONE\n"
el_msg:   .asciz "CurrentEL: EL"
nl:       .asciz "\n"
hex_pre:  .asciz "0x"
prompt:   .asciz "> "
cmd_help:    .asciz "help"
cmd_el:      .asciz "el"
cmd_uptime:  .asciz "uptime"
up_pre:      .asciz "ticks=0x"
help_msg:    .asciz "commands: help, el, uptime  |  or a number -> hex\n"
unknown_msg: .asciz "unknown command\n"
svc_msg:  .asciz "triggering svc ...\n"
exc_msg:  .asciz "== Exception! ESR_EL1=0x"
back_msg: .asciz "... returned from the exception\n"

.section .bss
.balign 16
stack_bottom:
    .skip 4096
stack_top:

linebuf:
    .skip 128

.balign 8
tick_count:
    .skip 8
