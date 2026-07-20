// QEMU prototype: cooperative context switch between two tasks.
// Prints an endless "ABAB..." as the tasks hand off. Quit QEMU: Ctrl-A x.
//
// swtch() returns to a different place than it was called from. Because it is
// reached via bl, it only has to save callee-saved x19..x30; the caller owns
// the rest. That is the whole trick.

.section .text
.global _start

putc:
    movz x1, #0x0900, lsl #16
    strb w0, [x1]
    ret

// swtch(x0 = &sp of the current task, x1 = sp of the other task).
swtch:
    stp x19, x20, [sp, #-96]!   // save callee-saved onto the current stack
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]

    mov x2, sp                  // remember this task's sp
    str x2, [x0]
    mov sp, x1                  // switch to the other stack

    ldp x19, x20, [sp, #0]
    ldp x21, x22, [sp, #16]
    ldp x23, x24, [sp, #32]
    ldp x25, x26, [sp, #48]
    ldp x27, x28, [sp, #64]
    ldp x29, x30, [sp, #80]
    add sp, sp, #96
    ret                         // returns into the other task's x30

// Two tasks: each prints its letter, spins briefly, then yields.
task_a:
1:  mov w0, #'A'
    bl  putc
    mov x3, #0x300000
2:  subs x3, x3, #1
    b.ne 2b
    ldr x0, =sp_a
    ldr x1, =sp_b
    ldr x1, [x1]
    bl  swtch
    b   1b

task_b:
1:  mov w0, #'B'
    bl  putc
    mov x3, #0x300000
2:  subs x3, x3, #1
    b.ne 2b
    ldr x0, =sp_b
    ldr x1, =sp_a
    ldr x1, [x1]
    bl  swtch
    b   1b

_start:
    // Fake B's first switch frame: its x30 slot points at task_b so the very
    // first ret inside swtch jumps cleanly into task_b.
    ldr x0, =stack_b_top
    sub x0, x0, #96
    ldr x1, =task_b
    str x1, [x0, #88]           // x30 slot (x29/x30 pair at [sp,#80])
    ldr x1, =sp_b
    str x0, [x1]

    ldr x0, =stack_a_top        // start task A on its own stack
    mov sp, x0
    b   task_a

.section .bss
.balign 16
sp_a:   .skip 8
sp_b:   .skip 8
    .skip 4096
stack_a_top:
    .skip 4096
stack_b_top:
