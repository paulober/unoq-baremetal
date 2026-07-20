// GENI serial-engine UART driver (SE4, the console) at 0x04A90000.
//
// Direct register access, no firmware service. U-Boot has already set up clock,
// baud and pinmux, so this only moves bytes. Register offsets per the public
// GENI documentation. The engine has two independent command sequencers:
// M_* drives transmit, S_* drives receive.

.equ GENI_BASE,          0x04A90000

// Transmit (M sequencer)
.equ SE_UART_TX_LEN,     0x270          // byte count to send
.equ SE_GENI_M_CMD0,     0x600          // UART_START_TX << 27
.equ SE_GENI_M_IRQ_STAT, 0x610          // bit0 = M_CMD_DONE
.equ SE_GENI_M_IRQ_CLR,  0x618
.equ SE_GENI_TX_FIFO,    0x700

// Receive (S sequencer)
.equ SE_GENI_STATUS,       0x040        // bit12 = S command active
.equ SE_GENI_S_CMD0,       0x630        // UART_START_READ << 27
.equ SE_GENI_RX_FIFO,      0x780        // up to 4 bytes per word
.equ SE_GENI_RX_FIFO_STAT, 0x804        // bits 24:0 = word count

.equ M_CMD_DONE,       0                // bit number
.equ S_CMD_ACTIVE,     12               // bit number
.equ UART_START_TX,    1
.equ UART_START_READ,  1
.equ OPCODE_SHFT,      27
.equ RX_FIFO_WC_MSK,   0x01FFFFFF       // GENMASK(24,0)

.section .text

// geni_putc(w0 = byte). Blocks until the byte has been queued. Leaf.
.global geni_putc
geni_putc:
    movz x9, #0x04A9, lsl #16           // == ldr x9, =GENI_BASE
    mov w10, #1
    str w10, [x9, #SE_UART_TX_LEN]
    mov w10, #(UART_START_TX << OPCODE_SHFT)
    str w10, [x9, #SE_GENI_M_CMD0]
    str w0,  [x9, #SE_GENI_TX_FIFO]
1:  ldr w10, [x9, #SE_GENI_M_IRQ_STAT]
    tbz w10, #M_CMD_DONE, 1b
    mov w10, #1
    str w10, [x9, #SE_GENI_M_IRQ_CLR]
    ret

// geni_getc(): blocks until a byte arrives, returns it in w0. Leaf.
// Issues a read command if the S sequencer is idle, then drains one FIFO word.
// Only the low byte is returned; a word can hold up to four, so pasted input
// beyond one byte per word is dropped (the kernel caches them).
.global geni_getc
geni_getc:
    movz x9, #0x04A9, lsl #16
    ldr w10, [x9, #SE_GENI_STATUS]
    tbnz w10, #S_CMD_ACTIVE, 1f
    mov w10, #(UART_START_READ << OPCODE_SHFT)
    str w10, [x9, #SE_GENI_S_CMD0]
1:  ldr w10, [x9, #SE_GENI_RX_FIFO_STAT]
    ands w10, w10, #RX_FIFO_WC_MSK
    b.eq 1b
    ldr w0, [x9, #SE_GENI_RX_FIFO]
    uxtb w0, w0
    ret

// geni_haschar(): 1 if a byte is waiting in the RX FIFO, else 0. Never blocks.
// Same read-command kick as geni_getc, but returns the FIFO word count instead
// of draining it.
.global geni_haschar
geni_haschar:
    movz x9, #0x04A9, lsl #16
    ldr w10, [x9, #SE_GENI_STATUS]
    tbnz w10, #S_CMD_ACTIVE, 1f
    mov w10, #(UART_START_READ << OPCODE_SHFT)
    str w10, [x9, #SE_GENI_S_CMD0]
1:  ldr w0, [x9, #SE_GENI_RX_FIFO_STAT]
    ands w0, w0, #RX_FIFO_WC_MSK
    cset w0, ne                 // 1 if any word present, else 0
    ret

// geni_puts(x0 = NUL-terminated string). Non-leaf.
.global geni_puts
geni_puts:
    stp x29, x30, [sp, #-32]!
    str x19, [sp, #16]
    mov x19, x0
1:  ldrb w0, [x19], #1
    cbz  w0, 2f
    bl   geni_putc
    b    1b
2:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// geni_puthex(x0): print x0 as 16 hex digits. Non-leaf.
.global geni_puthex
geni_puthex:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, #60                        // top nibble first
1:  lsr x0, x19, x20
    and x0, x0, #0xf
    cmp x0, #10
    b.lo 2f
    add w0, w0, #('a'-10)
    b   3f
2:  add w0, w0, #'0'
3:  bl  geni_putc
    subs x20, x20, #4
    b.ge 1b
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
