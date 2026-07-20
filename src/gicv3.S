// GICv3 setup for the EL1 virtual timer PPI (INTID 19).
//
// Addresses from the shipped device tree ("arm,gic-v3"):
//   GICD (distributor)   0x0F200000
//   GICR (redistributor) 0x0F300000, SGI frame at +0x10000
//
// Unlike GICv2 the CPU interface is system registers (ICC_*), not MMIO, and
// PPIs are enabled in the redistributor. The SGI-frame registers are bitmaps,
// one bit per INTID, 32 INTIDs per word (IPRIORITYR is one byte per INTID).
//
// The init ordering is load-bearing: the distributor enable bits only take
// while it is disabled, and the redistributor must not be wiped (see below).
// Cross-checked against the mainline GICv3 driver's init sequence.

.equ GICR_BASE,        0x0F300000
.equ GICR_SGI_BASE,    0x0F310000
.equ GICR_WAKER,       0x0014          // bit1 ProcessorSleep, bit2 ChildrenAsleep
.equ GICR_IGROUPR0,    0x0080
.equ GICR_ISENABLER0,  0x0100
.equ GICR_IPRIORITYR,  0x0400          // one byte per INTID, 8 words for 0..31

.equ GICD_BASE,        0x0F200000
.equ GICD_CTLR,        0x0000
.equ GICD_CTLR_G1NS,   (1 << 0)        // ENABLE_G1
.equ GICD_CTLR_G1A,    (1 << 1)        // ENABLE_G1A
.equ GICD_CTLR_ARE_NS, (1 << 4)
.equ GICD_CTLR_RWP,    31              // bit number, Register Write Pending

// EL1 uses the virtual timer (EL2 would use the physical): 3rd of the four
// armv8-timer PPIs -> GIC_PPI 3 -> INTID 19. Confirmed against the running
// kernel (/proc/interrupts "GICv3 19 arch_timer").
.equ TIMER_INTID,      19
.equ PPI_PRIORITY,     0xC0            // matches the kernel

.section .text
.global gicv3_init
gicv3_init:
    // Distributor: enable bits only latch while it is disabled, so clear it,
    // wait for RWP, then write ARE_NS + Group 1, wait for RWP again.
    ldr x9, =GICD_BASE
    str wzr, [x9, #GICD_CTLR]
    dsb sy
1:  ldr w10, [x9, #GICD_CTLR]
    tbnz w10, #GICD_CTLR_RWP, 1b
    mov w10, #(GICD_CTLR_ARE_NS | GICD_CTLR_G1A | GICD_CTLR_G1NS)
    str w10, [x9, #GICD_CTLR]
    dsb sy
2:  ldr w10, [x9, #GICD_CTLR]
    tbnz w10, #GICD_CTLR_RWP, 2b

    // Wake the redistributor: clear ProcessorSleep, wait for ChildrenAsleep.
    // Base address built by hand once to show the movz/movk pair that a
    // "ldr =GICR_BASE" would otherwise hide (movz = bits 31:16, movk = 15:0).
    movz x9, #0x0F30, lsl #16
    ldr w10, [x9, #GICR_WAKER]
    bic w10, w10, #0x2
    str w10, [x9, #GICR_WAKER]
3:  ldr w10, [x9, #GICR_WAKER]
    tbnz w10, #2, 3b

    ldr x11, =GICR_SGI_BASE

    // Do NOT wipe ICENABLER0/ICPENDR0 first: that write sets RWP, and an
    // ISENABLER0 write while RWP is pending is UNPREDICTABLE and swallows our
    // enable. The firmware already configured the block; we add one PPI.

    // Group 1 for SGIs/PPIs (NS RAZ/WI on this part, but kept for fidelity).
    mov w10, #-1
    str w10, [x11, #GICR_IGROUPR0]

    // Priorities: 8 words of 0xC0C0C0C0. Must be numerically below ICC_PMR_EL1
    // (0xFF), otherwise the priority mask drops the interrupt.
    movz w12, #0xC0C0, lsl #16
    movk w12, #0xC0C0
    add x14, x11, #GICR_IPRIORITYR
    mov w13, #8
4:  str w12, [x14], #4
    subs w13, w13, #1
    b.ne 4b

    // Enable only the timer PPI; enabling all would invite unhandled PPIs.
    mov w14, #(1 << TIMER_INTID)
    str w14, [x11, #GICR_ISENABLER0]

    // CPU interface (system registers). SRE enables the register interface,
    // isb so the following ICC_ writes see it; PMR opens the mask; IGRPEN1
    // routes Group 1 as IRQ.
    mrs x0, ICC_SRE_EL1
    orr x0, x0, #1
    msr ICC_SRE_EL1, x0
    isb
    mov x0, #0xFF
    msr ICC_PMR_EL1, x0
    mov x0, #1
    msr ICC_IGRPEN1_EL1, x0
    isb
    ret
