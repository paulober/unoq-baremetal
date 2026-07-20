// QEMU prototype: preemptive scheduler. The timer forces the switch, so the
// tasks never yield voluntarily: long A-bursts, then B-bursts. Quit: Ctrl-A x.

.section .text
.global _start

putc:
    movz x1, #0x0900, lsl #16
    strb w0, [x1]
    ret

// Vector table: only the timer IRQ slot is wired up.
.balign 0x800
vectors:
    b hang
.balign 0x80
    b hang
.balign 0x80
    b hang
.balign 0x80
    b hang
.balign 0x80
    b hang              // Sync   Cur EL, SPx
.balign 0x80
    b irq_handler       // IRQ    Cur EL, SPx
.balign 0x80
    b hang
.balign 0x80
    b hang
hang:
    b hang

// irq_handler: preemptive context switch. Saves the full context of the
// running task, acks the timer, round-robins to the other task, restores it.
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
    stp x0, x1,   [sp, #248]     // return PC + processor state

    movz x0, #0x0801, lsl #16
    ldr  w2, [x0, #0x0C]        // IAR
    mrs  x1, CNTFRQ_EL0
    lsr  x1, x1, #4            // ~60 ms time slice
    msr  CNTP_TVAL_EL0, x1
    movz x0, #0x0801, lsl #16
    str  w2, [x0, #0x10]        // EOIR

    // Round-robin. All registers are saved, so x0..x3 are free scratch.
    ldr x0, =current
    ldr x1, [x0]
    ldr x2, =sp_tab
    mov x3, sp
    str x3, [x2, x1, lsl #3]    // sp_tab[current] = sp
    eor x1, x1, #1             // current ^= 1
    str x1, [x0]
    ldr x3, [x2, x1, lsl #3]    // sp of the next task
    mov sp, x3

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

// GICv2 distributor + CPU interface, EL1 physical timer (~60 ms slice).
gic_timer_init:
    movz x0, #0x0800, lsl #16
    mov  w1, #1
    str  w1, [x0, #0x000]
    mov  w1, #(1<<30)
    str  w1, [x0, #0x100]
    movz x0, #0x0801, lsl #16
    mov  w1, #0xF0
    str  w1, [x0, #0x004]
    mov  w1, #1
    str  w1, [x0, #0x000]
    mrs  x0, CNTFRQ_EL0
    lsr  x0, x0, #4
    msr  CNTP_TVAL_EL0, x0
    mov  x0, #1
    msr  CNTP_CTL_EL0, x0
    ret

// Two tasks that never yield.
task_a:
1:  mov w0, #'A'
    bl  putc
    mov x9, #0x40000
2:  subs x9, x9, #1
    b.ne 2b
    b   1b
task_b:
1:  mov w0, #'B'
    bl  putc
    mov x9, #0x40000
2:  subs x9, x9, #1
    b.ne 2b
    b   1b

// buildframe(x0 = stack top, x1 = entry) -> initial context, sp returned in x0.
// Uses x9 as scratch (not x2) so the caller keeps x2.
buildframe:
    sub x0, x0, #272
    str x1, [x0, #248]         // ELR = task entry
    mov x9, #5                 // SPSR = 0b0101 = EL1h, IRQs enabled
    str x9, [x0, #256]
    ret

_start:
    ldr x0, =stack_a_top
    ldr x1, =task_a
    bl  buildframe
    ldr x2, =sp_tab
    str x0, [x2, #0]          // sp_tab[0] = A's initial context

    ldr x0, =stack_b_top
    ldr x1, =task_b
    bl  buildframe
    ldr x2, =sp_tab
    str x0, [x2, #8]          // sp_tab[1] = B's initial context

    ldr x0, =current
    str xzr, [x0]

    ldr x0, =vectors
    msr VBAR_EL1, x0
    bl  gic_timer_init

    // Start task A: load its context and eret into it. SPSR=5 enables IRQs, so
    // the timer can preempt immediately.
    ldr x2, =sp_tab
    ldr x3, [x2]
    ldp x0, x1, [x3, #248]
    msr ELR_EL1, x0
    msr SPSR_EL1, x1
    add sp, x3, #272
    eret

.section .bss
.balign 16
current: .skip 8              // 0 or 1: which task is running
sp_tab:  .skip 16             // saved sp per task
    .skip 8192
stack_a_top:
    .skip 8192
stack_b_top:
