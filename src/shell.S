// Interactive shell with a table-driven command dispatcher.
//
// Commands live in cmd_table as (name, function) pairs terminated by a NULL
// entry. Adding a command is one table row plus a function; the dispatcher
// never changes. The rest of the line after the first space is passed to the
// command in x0 as its argument string.

.equ LINEBUF_SIZE, 128
.equ CH_BS,    8
.equ CH_DEL,   127              // some terminals send DEL for backspace
.equ CH_CR,    13
.equ CH_LF,    10
.equ CH_SPACE, 32
.equ CH_ESC,   27

.section .text

// gets(x0 = buffer): read a line until Enter, echo it, NUL-terminate.
// Handles backspace and swallows ESC sequences (arrow keys) so they neither
// echo control codes nor land in the buffer.
.global gets
gets:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
    mov x19, x0                 // buffer start (backspace limit)
    mov x20, x0                 // write pointer
1:  bl  geni_getc
    cmp w0, #CH_CR
    b.eq 4f
    cmp w0, #CH_LF
    b.eq 4f

    cmp w0, #CH_ESC             // ESC [ x : drop the next two bytes
    b.ne 2f
    bl  geni_getc
    bl  geni_getc
    b   1b

2:  cmp w0, #CH_BS
    b.eq 3f
    cmp w0, #CH_DEL
    b.ne 5f
3:  cmp x20, x19               // backspace: nothing to erase at line start
    b.eq 1b
    sub x20, x20, #1
    mov w0, #CH_BS             // walk back, overwrite, walk back
    bl  geni_putc
    mov w0, #CH_SPACE
    bl  geni_putc
    mov w0, #CH_BS
    bl  geni_putc
    b   1b

5:  add x4, x19, #(LINEBUF_SIZE - 1)   // drop the char if the buffer is full
    cmp x20, x4
    b.hs 1b
    strb w0, [x20], #1
    bl   geni_putc
    b    1b

4:  strb wzr, [x20]
    adr  x0, sh_nl
    bl   geni_puts
    ldp  x19, x20, [sp, #16]
    ldp  x29, x30, [sp], #32
    ret

// streq(x0, x1): 1 if the two NUL-terminated strings are equal, else 0. Leaf.
.global streq
streq:
1:  ldrb w2, [x0]
    ldrb w3, [x1]
    cmp  w2, w3
    b.ne 2f
    cbz  w2, 3f
    add  x0, x0, #1
    add  x1, x1, #1
    b    1b
2:  mov  w0, #0
    ret
3:  mov  w0, #1
    ret

// str_split(x0 = string): split at the first space. Overwrites the space with
// a NUL and returns a pointer to the remainder in x0; with no space the result
// points at the terminator (an empty string). Copies nothing.
.global str_split
str_split:
1:  ldrb w2, [x0]
    cmp  w2, #CH_SPACE
    b.ne 2f
    strb wzr, [x0]
    add  x0, x0, #1
    ret
2:  add  x0, x0, #1
    cbnz w2, 1b
    sub  x0, x0, #1            // back onto the terminator
    ret

// shell_run(): prompt, read a line, dispatch. Never returns.
.global shell_run
shell_run:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
1:  adr x0, sh_prompt
    bl  geni_puts
    adr x0, linebuf
    bl  gets

    adr x0, linebuf            // split off the argument, keep it in x19
    bl  str_split
    mov x19, x0

    adr x20, cmd_table
2:  ldr x1, [x20]             // command name, NULL at end of table
    cbz x1, 4f
    adr x0, linebuf
    bl  streq
    cbnz w0, 3f
    add x20, x20, #16         // next (name, fn) pair
    b   2b

3:  ldr x2, [x20, #8]         // function pointer
    mov x0, x19               // argument
    blr x2
    b   1b

4:  adr x0, sh_unknown
    bl  geni_puts
    b   1b

// --- commands: each takes its argument in x0 and returns ---

cmd_help:
    stp x29, x30, [sp, #-16]!
    adr x0, sh_help
    bl  geni_puts
    ldp x29, x30, [sp], #16
    ret

cmd_el:
    stp x29, x30, [sp, #-16]!
    adr x0, sh_elpre
    bl  geni_puts
    mrs x0, CurrentEL
    lsr x0, x0, #2
    add w0, w0, #'0'
    bl  geni_putc
    adr x0, sh_nl
    bl  geni_puts
    ldp x29, x30, [sp], #16
    ret

cmd_uptime:
    stp x29, x30, [sp, #-16]!
    adr x0, sh_uppre
    bl  geni_puts
    adr x0, g_ticks
    ldr x0, [x0]
    bl  geni_puthex
    adr x0, sh_nl
    bl  geni_puts
    ldp x29, x30, [sp], #16
    ret

// cmd_led(x0 = colour name): look it up in color_table, set the RGB mask.
cmd_led:
    stp x29, x30, [sp, #-32]!
    stp x19, x20, [sp, #16]
    mov x19, x0
    adr x20, color_table
1:  ldr x1, [x20]
    cbz x1, 3f
    mov x0, x19
    bl  streq
    cbnz w0, 2f
    add x20, x20, #16
    b   1b
2:  ldr w0, [x20, #8]         // stored RGB mask
    bl  leds_set_mask
    b   4f
3:  adr x0, sh_ledusage
    bl  geni_puts
4:  ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// cmd_rainbow(): cycle the LED through colours, one per timer tick (1 Hz),
// until a key is pressed. Ties the timer IRQ (g_ticks), the GPIO driver
// (leds_set_mask) and the shell together.
cmd_rainbow:
    stp x29, x30, [sp, #-32]!
    str x19, [sp, #16]
1:  adr x0, g_ticks
    ldr x0, [x0]
    mov x19, x0                // keep the raw tick for the wait below

    // colour = (tick % 7) + 1, so the sequence is 1..7 and never 0 (off).
    // (and x0, x0, #7 would be simpler but includes off in the rotation.)
    mov  x1, #7
    udiv x2, x0, x1
    msub x0, x2, x1, x0
    add  x0, x0, #1
    bl   leds_set_mask

    bl  geni_haschar           // stop on any key
    cbz w0, 2f
    bl  geni_getc              // drain it so it does not hit the next prompt
    b   3f

2:  adr x1, g_ticks            // pace to the timer: spin until the tick moves
    ldr x0, [x1]
    cmp x0, x19
    b.eq 2b
    b   1b

3:  mov w0, #0                 // leave the LED off on exit
    bl  leds_set_mask
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// cmd_wdt(): report the watchdog state the timer IRQ keeps fed.
cmd_wdt:
    stp x29, x30, [sp, #-16]!
    // TODO WD1: print sh_wdten, then wdt_enabled() as a single '0'/'1' digit
    //   (add w0, w0, #'0'; geni_putc), then sh_nl.
    adr x0, sh_wdten
    bl geni_puts
    bl wdt_enabled
    add w0, w0, #'0'
    bl geni_putc
    adr x0, sh_nl
    bl geni_puts

    // TODO WD2: print sh_wdtbite, then wdt_bite() via geni_puthex, then sh_nl.
    adr x0, sh_wdtbite
    bl geni_puts
    bl wdt_bite
    bl geni_puthex
    adr x0, sh_nl
    bl geni_puts

    ldp x29, x30, [sp], #16
    ret

// Command table. Add a command with one row here plus its function above.
.section .rodata
.balign 8
cmd_table:
    .quad str_help,   cmd_help
    .quad str_el,     cmd_el
    .quad str_uptime, cmd_uptime
    .quad str_led,     cmd_led
    .quad str_rainbow, cmd_rainbow
    .quad str_wdt,     cmd_wdt
    .quad 0, 0

str_help:    .asciz "help"
str_el:      .asciz "el"
str_uptime:  .asciz "uptime"
str_led:     .asciz "led"
str_rainbow: .asciz "rainbow"
str_wdt:     .asciz "wdt"

// Colour name -> RGB mask (bit0 red, bit1 green, bit2 blue). Add a colour with
// one row here.
.balign 8
color_table:
    .quad str_off,     0b000
    .quad str_red,     0b001
    .quad str_green,   0b010
    .quad str_blue,    0b100
    .quad str_yellow,  0b011
    .quad str_cyan,    0b110
    .quad str_magenta, 0b101
    .quad str_white,   0b111
    .quad 0, 0

str_off:     .asciz "off"
str_red:     .asciz "red"
str_green:   .asciz "green"
str_blue:    .asciz "blue"
str_yellow:  .asciz "yellow"
str_cyan:    .asciz "cyan"
str_magenta: .asciz "magenta"
str_white:   .asciz "white"

sh_prompt:   .asciz "uno-q> "
sh_nl:       .asciz "\r\n"
sh_unknown:  .asciz "unknown command (try help)\r\n"
sh_elpre:    .asciz "CurrentEL = EL"
sh_uppre:    .asciz "ticks = 0x"
sh_help:     .asciz "help          this list\r\nel            current exception level\r\nuptime        timer ticks since boot\r\nled <colour>  off red green blue yellow cyan magenta white\r\nrainbow       cycle colours at 1 Hz until a key is pressed\r\nwdt           watchdog state\r\n"
sh_ledusage: .asciz "usage: led off|red|green|blue|yellow|cyan|magenta|white\r\n"
sh_wdten:    .asciz "watchdog enabled = "
sh_wdtbite:  .asciz "bite timeout     = 0x"

.section .bss
.balign 8
linebuf: .space LINEBUF_SIZE
