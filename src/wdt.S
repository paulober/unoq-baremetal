// Qualcomm APSS watchdog (qcom,kpss-wdt) at 0x0F017000.
//
// U-Boot arms it with a 30 s bite and feeds it every second. After
// ExitBootServices nobody does, so feeding it from the timer IRQ keeps the
// reset as a safety net: if the OS hangs, the watchdog still fires.
//
// Register offsets per the kpss watchdog layout.

.equ WDT_BASE, 0x0F017000
.equ WDT_RST,  0x04             // write 1 to restart the countdown
.equ WDT_EN,   0x08             // bit 0 = enable
.equ WDT_BARK, 0x10             // warning timeout (sleep-clock ticks)
.equ WDT_BITE, 0x14             // reset timeout (sleep-clock ticks)

.section .text

// wdt_pet(): restart the watchdog countdown. Leaf.
.global wdt_pet
wdt_pet:
    ldr x9, =WDT_BASE
    mov w4, #1
    str w4, [x9, #WDT_RST]
    ret

// wdt_enabled(): w0 = 1 if the enable bit is set, else 0. Leaf.
.global wdt_enabled
wdt_enabled:
    ldr x9, =WDT_BASE
    ldr w0, [x9, #WDT_EN]
    and w0, w0, #1
    ret

// wdt_bite(): w0 = configured reset timeout (raw sleep-clock ticks). Leaf.
.global wdt_bite
wdt_bite:
    ldr x9, =WDT_BASE
    ldr w0, [x9, #WDT_BITE]
    ret

// wdt_disable(): stop the watchdog. Debug only; prefer wdt_pet.
.global wdt_disable
wdt_disable:
    ldr x9, =WDT_BASE
    str wzr, [x9, #WDT_EN]
    ret
