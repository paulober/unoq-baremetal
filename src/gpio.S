// TLMM GPIO driver at 0x00500000 ("qcom,qcm2290-tlmm").
//
// Each GPIO owns a 4 KiB register block (stride 0x1000):
//   CTL = base + gpio*0x1000   bit9 OE (1=output), bits2-4 mux (0=GPIO)
//   IO  = CTL + 4              bit0 IN, bit1 OUT
//
// User LEDs from the shipped device tree (gpio-leds):
//   41 = user-red, 42 = user-green, 60 = user-blue.

.equ TLMM_BASE, 0x00500000
.equ TLMM_IO,   0x4
.equ GPIO_OE,   9               // bit number in CTL
.equ GPIO_MUX,  2               // bits 2-4, function select
.equ GPIO_OUT,  1               // bit number in IO

.equ LED_RED,   41
.equ LED_GREEN, 42
.equ LED_BLUE,  60

.section .text

// gpio_addr(x0 = gpio) -> x0 = CTL register address. Leaf.
.global gpio_addr
gpio_addr:
    mov x1, #TLMM_BASE
    add x0, x1, x0, lsl #12     // base + gpio*0x1000
    ret

// gpio_output(x0 = gpio): select GPIO function and drive as output. Non-leaf.
.global gpio_output
gpio_output:
    stp x29, x30, [sp, #-16]!
    bl  gpio_addr
    ldr w1, [x0]
    bic w1, w1, #(7 << GPIO_MUX)
    orr w1, w1, #(1 << GPIO_OE)
    str w1, [x0]
    ldp x29, x30, [sp], #16
    ret

// gpio_set(x0 = gpio, w1 = 0|1): set output level. Non-leaf.
.global gpio_set
gpio_set:
    stp x29, x30, [sp, #-32]!
    str x19, [sp, #16]
    mov w19, w1                 // survives the gpio_addr call
    bl  gpio_addr
    add x0, x0, #TLMM_IO
    ldr w1, [x0]
    bic w1, w1, #(1 << GPIO_OUT)
    orr w1, w1, w19, lsl #GPIO_OUT
    str w1, [x0]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// leds_init(): drive all three user LEDs as outputs, off. Non-leaf.
.global leds_init
leds_init:
    stp x29, x30, [sp, #-16]!
    mov x0, #LED_RED
    bl  gpio_output
    mov x0, #LED_GREEN
    bl  gpio_output
    mov x0, #LED_BLUE
    bl  gpio_output
    mov w0, #0
    bl  leds_set_mask
    ldp x29, x30, [sp], #16
    ret

// leds_set_mask(w0): bit0 red, bit1 green, bit2 blue. Non-leaf.
.global leds_set_mask
leds_set_mask:
    stp x29, x30, [sp, #-32]!
    str x19, [sp, #16]
    mov w19, w0
    mov x0, #LED_RED
    ubfx w1, w19, #0, #1
    bl  gpio_set
    mov x0, #LED_GREEN
    ubfx w1, w19, #1, #1
    bl  gpio_set
    mov x0, #LED_BLUE
    ubfx w1, w19, #2, #1
    bl  gpio_set
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
