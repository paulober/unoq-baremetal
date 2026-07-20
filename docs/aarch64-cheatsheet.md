# AArch64 cheat sheet

## Registers
| | |
|---|---|
| `x0`–`x30` | 64-bit. `w0`–`w30` are the **same** registers, low 32 bits |
| `xzr` / `wzr` | constant 0 (writes discard) |
| `sp` | stack pointer (grows **down**) |
| `x30` (LR) | return address — `bl` writes it, `ret` jumps to it |
| `x29` (FP) | frame pointer |

**Call contract (AAPCS64):**
- `x0`–`x7` = arguments **and** return values
- `x0`–`x18` **caller-saved** — may be clobbered by a `bl`
- `x19`–`x28` **callee-saved** — survive `bl`; whoever uses them must save them

---

## `[ ]` addressing (the heart of it)
> **Rule: `[ ]` always means "the memory AT this address".**

| Form | Meaning | changes the register? |
|---|---|---|
| `[x0]` | address = x0 | no |
| `[x0, #16]` | address = x0+16 | **no** |
| `[x0, #16]!` | address = x0+16, **pre-index** | **yes**, x0 += 16 (before) |
| `[x0], #16` | address = x0, **post-index** | **yes**, x0 += 16 (after) |
| `[x0, x1, lsl #3]` | address = x0 + (x1 * 8) | no — for **arrays** |

**Note:** `!` = "compute first, then access". No `!` but `, #n` **after** the
bracket = "access first, then compute".

---

## Instructions used here

### Getting values into registers
| | |
|---|---|
| `mov x0, x1` | copy register |
| `mov w0, #5` | small constant |
| `mov w0, #-1` | all bits set (`0xFFFFFFFF`) |
| `movz x0, #0x0F30, lsl #16` | set 16 bits, **rest = 0** -> builds `0x0F300000` |
| `movk x0, #0xDEAD, lsl #16` | set 16 bits, **rest kept** (to assemble constants) |
| `adr x0, label` | **address** of a label (PC-relative) |
| `ldr x0, =label` | address via literal pool (longer reach) |

### Memory <-> register
> **Value on the left, address in `[ ]` on the right.**

| | Width |
|---|---|
| `ldrb w0, [x1]` / `strb w0, [x1]` | **1 byte** |
| `ldrh w0, [x1]` / `strh w0, [x1]` | **2 bytes** |
| `ldr w0, [x1]` / `str w0, [x1]` | **4 bytes** (w register!) |
| `ldr x0, [x1]` / `str x0, [x1]` | **8 bytes** (x register!) |
| `ldp x0, x1, [sp]` / `stp` | **two** registers at once (16 bytes) |

> **For MMIO the width must match the hardware register.** A 32-bit peripheral
> register -> always `w`. With `x` you clobber the neighbouring register.

### Arithmetic & bits
| | |
|---|---|
| `add` / `sub` | plus / minus |
| `subs` | like `sub`, **also sets the flags** (for loop counters) |
| `mul` | multiply; `udiv` + `msub` for modulo |
| `and x0,x0,#0xf` | **keep** bits (mask) |
| `orr x0,x0,#2` | **set** bits |
| `bic x0,x0,#2` | **clear** bits (= AND NOT) |
| `eor x0,x0,#1` | XOR (flip 0<->1) |
| `lsl` / `lsr` | shift left / right |
| `ubfx w1,w0,#2,#3` | extract a bit field (3 bits from bit 2) |

> **`orr` sets, `bic` clears, `and` filters.** A shifted register operand comes
> free: `add x0, x1, x0, lsl #12`.

### Compare & branch
| | |
|---|---|
| `cmp w0, #10` | compare (computes `w0-10`, keeps only the flags) |
| `b label` | always branch |
| `b.eq/.ne` | equal / not equal |
| `b.lo/.hi` | lower / higher (**unsigned** — use for addresses) |
| `b.ge/.lt` | greater-equal / less (**signed**) |
| `cbz w0, l` / `cbnz` | branch if register **==0** / **!=0** (no `cmp`) |
| `tbz w0,#3,l` / `tbnz` | branch if **bit 3** ==0 / !=0 |

### Functions
| | |
|---|---|
| `bl label` | call (return address -> `x30`) |
| `blr x9` | call via a **function pointer** in a register |
| `ret` | return (jumps to `x30`) |

**Prologue/epilogue** (needed once the function itself does `bl`/`blr`):
```
    stp x29, x30, [sp, #-16]!     // save
    ...
    ldp x29, x30, [sp], #16       // restore
    ret
```

### System & exceptions
| | |
|---|---|
| `mrs x0, REG` | **read** a system register (e.g. `CurrentEL`) |
| `msr REG, x0` | **write** a system register (e.g. `VBAR_EL1`) |
| `isb` | pipeline barrier — **after** system-register changes that affect following instructions |
| `eret` | return from exception (PC <- `ELR_EL1`, state <- `SPSR_EL1`) |
| `svc #0` | deliberately raise an exception |

> **`ret` vs `eret`:** `ret` = normal function (jumps to `x30`). `eret` = from an
> exception/IRQ (also restores the **processor state**). In handlers, always `eret`.

---

## Gotchas

- **`w` is the low half of `x`.** `w1` and `x1` are one register. Address in `x1`,
  data in `w1` -> the address is destroyed.
- **Bit number != mask.** `bic/orr/and` take a **value** (bit n -> `2^n`);
  `tbz/tbnz` take the **number** (n). Bit 1 -> mask `#2`, but `tbnz …, #1`.
- **Address != contents.** `adr x0, var` gives the *address*. If `var` holds a
  pointer, dereferencing needs **two** steps: `adr` + `ldr`.
- **Loops consume pointers.** Walking a string with `[x0], #1` leaves the **end**
  in the register; reload before reusing it.
- **After `bl`, `x0`–`x18` may be clobbered.** Keep long-lived values in
  `x19`–`x28` (saved first).
- **Offset fields are small** (~4 KB). Large distance -> into the **base**, small
  remainder -> offset.

---

## Touching an MMIO register — the standard recipe
```
1. base address into a register       (movz …, lsl #16)
2. prepare the value                  (mov / movz)
3. access with the matching WIDTH     (str w… / ldr w…)
```
**Change a bit without disturbing its neighbours** = read-modify-write:
```
    ldr w10, [x9, #OFF]      // read
    orr w10, w10, #MASK      // modify (or bic to clear)
    str w10, [x9, #OFF]      // write back
```
**Wait on hardware** (polling) — the `ldr` must be **inside** the loop:
```
1:  ldr  w10, [x9, #STATUS]
    tbnz w10, #BIT, 1b       // while the bit is set: keep waiting
```

---

## Where do base addresses & offsets come from?

Never guessed. There are exactly three sources.

### 1. Base address of a peripheral block -> the **device tree** (`.dtsi`)
The DTS says where each block sits in memory. The node name carries the address,
`reg = <…>` confirms it:
```
intc: interrupt-controller@f200000 {
    reg = <0x0 0x0f200000 0x0 0x10000>,   // block 1: GICD
          <0x0 0x0f300000 0x0 0x100000>;  // block 2: GICR (RD_base)
};
uart4: serial@4a90000 { reg = <0x0 0x04a90000 …>; }   // GENI UART
```
**Multiple `reg` entries = multiple blocks.** Their order is in the binding docs
(`Documentation/devicetree/bindings/…`).

### 2. Offsets **within** a block -> **kernel header / driver**
The register names and offsets live in the Linux driver. That is how `0x270`,
`0x600`, `0x610`, `0x618`, `0x700` (GENI) and `0x14`, `0x100`, `0x000` (GIC) were
found.

### 3. Meaning of individual **bits** -> spec or driver code
- ARM standard blocks (GIC, timer, MMU): the **ARM Architecture Reference Manual**
  and the *GIC Architecture Specification*.
- SoC-specific (GENI, clocks): the Linux driver is the best source — it *must* be
  correct, or Linux would not boot.

> **Practical order:** DTS -> base address. Header -> offsets. Driver `.c` -> the
> *order* of steps (which register first, what to wait on).

---

## Initialising a UART (general theory)

Almost every UART has the same **four kinds of register**:

| Kind | For | typical names |
|---|---|---|
| **Data** | byte in/out | `DR`, `THR`/`RBR`, `TX_FIFO` |
| **Status** | "may I?" | `FR`, `LSR`, `IRQ_STATUS` — bits like *TX empty*, *RX full* |
| **Control** | on/off, mode | `CR`, `LCR`, `M_CMD` |
| **Baud** | speed | `IBRD`/`FBRD`, `DLL`/`DLM`, `CLK_DIV` |

**The core loop is always the same:**
```
Send:    wait for "TX free" in status  ->  write byte to the data register
Receive: wait for "RX full" in status  ->  read byte from the data register
```
That is **polling**. The alternative is **interrupts** — the hardware signals you
instead of you asking (needs a vector table + interrupt controller).

### Why the GENI UART is different
A classic UART (PL011, 16550) is **direct**: byte into the data register, done.
The Qualcomm **GENI** is a *programmable serial engine* — the same hardware can be
UART, SPI or I2C — so it is driven with **commands**:
```
1. announce length   (TX_TRANS_LEN)
2. start command      (M_CMD0 = opcode << 27)
3. supply data        (TX_FIFO)
4. wait for "done"    (M_IRQ_STATUS bit 0)
5. clear              (M_IRQ_CLEAR)
```
The "command -> data -> wait -> clear" pattern recurs in almost every more complex
peripheral (SPI, I2C, DMA, MMC).

### Setup this code skips — and why
Baud rate, clock and pinmux (which chip pin is TX?) are **already done by U-Boot**.
A *cold* UART would additionally need: enable the clock -> mux the pins to the UART
function -> compute the baud divider -> enable TX/RX. That is why docking onto a
running peripheral is far less work than bringing one up from scratch.
