// Exception vectors and EL1 virtual-timer IRQ handling (GICv3).

.section .text

// Vector table: 16 entries, 0x80 bytes each, 2 KiB aligned (VBAR requirement).
// Only the timer IRQ from the current EL on SPx is wired up.
.balign 0x800
.global vectors
vectors:
    b .                         // Sync   Cur EL, SP0
.balign 0x80
    b .                         // IRQ    Cur EL, SP0
.balign 0x80
    b .                         // FIQ    Cur EL, SP0
.balign 0x80
    b .                         // SError Cur EL, SP0
.balign 0x80
    b .                         // Sync   Cur EL, SPx
.balign 0x80
    b irq_handler               // IRQ    Cur EL, SPx
.balign 0x80
    b .                         // FIQ    Cur EL, SPx
.balign 0x80
    b .                         // SError Cur EL, SPx

// Timer IRQ. Preempts arbitrary code, so the full integer context plus the
// exception-return state (ELR/SPSR) is saved and restored.
irq_handler:
    sub sp, sp, #272
    stp x0, x1,   [sp, #0]
    stp x2, x3,   [sp, #16]
    stp x4, x5,   [sp, #32]
    stp x6, x7,   [sp, #48]
    stp x8, x9,   [sp, #64]
    stp x10, x11, [sp, #80]
    stp x12, x13, [sp, #96]
    stp x14, x15, [sp, #112]
    stp x16, x17, [sp, #128]
    stp x18, x19, [sp, #144]
    stp x20, x21, [sp, #160]
    stp x22, x23, [sp, #176]
    stp x24, x25, [sp, #192]
    stp x26, x27, [sp, #208]
    stp x28, x29, [sp, #224]
    str x30,      [sp, #240]
    mrs x0, ELR_EL1
    mrs x1, SPSR_EL1
    stp x0, x1,   [sp, #248]

    mrs x19, ICC_IAR1_EL1       // ack, INTID goes active; kept for the EOI

    adr x9, g_ticks             // bump the tick counter (no I/O in the handler)
    ldr x10, [x9]
    add x10, x10, #1
    str x10, [x9]

    mrs x0, CNTFRQ_EL0          // re-arm for the next one-second interval
    msr CNTV_TVAL_EL0, x0

    msr ICC_EOIR1_EL1, x19      // EOI, or the GIC never delivers again
    bl  wdt_pet

    ldp x0, x1,   [sp, #248]
    msr ELR_EL1, x0
    msr SPSR_EL1, x1
    ldr x30,      [sp, #240]
    ldp x28, x29, [sp, #224]
    ldp x26, x27, [sp, #208]
    ldp x24, x25, [sp, #192]
    ldp x22, x23, [sp, #176]
    ldp x20, x21, [sp, #160]
    ldp x18, x19, [sp, #144]
    ldp x16, x17, [sp, #128]
    ldp x14, x15, [sp, #112]
    ldp x12, x13, [sp, #96]
    ldp x10, x11, [sp, #80]
    ldp x8, x9,   [sp, #64]
    ldp x6, x7,   [sp, #48]
    ldp x4, x5,   [sp, #32]
    ldp x2, x3,   [sp, #16]
    ldp x0, x1,   [sp, #0]
    add sp, sp, #272
    eret

// Arm the EL1 virtual timer for a one-second interval.
.global timer_init
timer_init:
    mrs x0, CNTFRQ_EL0
    msr CNTV_TVAL_EL0, x0
    mov x0, #1                  // ENABLE, IMASK clear
    msr CNTV_CTL_EL0, x0
    ret

.section .bss
.global g_ticks
g_ticks: .space 8
