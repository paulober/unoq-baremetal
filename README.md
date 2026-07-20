# A bare-metal AArch64 OS for the Arduino UNO Q

A small operating system written in **pure AArch64 assembly**, with no
third-party runtime code. Prototyped in QEMU, then brought up on the **Qualcomm
QRB2210** of the Arduino UNO Q: it takes the machine from the firmware at
`ExitBootServices` and runs its own UART, interrupt controller, timer, GPIO and
shell.

Every source file under `src/` is hand-written assembly. Hardware register
layouts were taken from public documentation and the board's own device tree, and
verified by measurement — see [`NOTICE`](NOTICE) and [docs/boot-chain.md](docs/boot-chain.md).

## What runs on the board

After UEFI hands off, the OS drives the hardware directly:

- **GENI UART** — own transmit and receive driver for the SE4 console.
- **GICv3 + EL1 virtual timer** — 1 Hz interrupt. The init ordering was worked out
  against the running kernel; the timer is INTID 19.
- **APSS watchdog** — fed from the timer IRQ, so a hang still triggers the reset.
- **TLMM GPIO** — drives the RGB user LED.
- **Interactive shell** — a table-driven command dispatcher over the UART:

  | command | effect |
  |---|---|
  | `help` | list commands |
  | `el` | current exception level |
  | `uptime` | timer ticks since boot |
  | `led <colour>` | off / red / green / blue / yellow / cyan / magenta / white |
  | `rainbow` | cycle colours at 1 Hz off the timer, until a key is pressed |
  | `wdt` | watchdog enable state and bite timeout |

  Adding a command is one table row plus a function; the dispatcher never changes.

## Build and run

QEMU (real UEFI firmware, the same EFI handoff as on-board):
```bash
make run
```

On the board, no EDL needed for the dev loop:
```bash
make send            # builds and stages /tmp/b.efi
```
Then, at the U-Boot prompt, `loady`, YMODEM-send the `.efi`, and `bootefi
$loadaddr`. Full details, plus the reversible persistent install, are in
[docs/board-flashing.md](docs/board-flashing.md).

## Layout

| path | contents |
|---|---|
| `src/` | the OS: entry, UEFI wrappers, GENI UART, GICv3, timer IRQ, watchdog, GPIO, shell |
| `board/` | flash the `.efi` to the ESP over Firehose, and restore the stock ESP |
| `docs/` | [boot chain & flash reference](docs/boot-chain.md), [board flashing](docs/board-flashing.md), [AArch64 cheat sheet](docs/aarch64-cheatsheet.md), [read-only board analysis](docs/backup-analysis.md), [QEMU prototype](docs/qemu-prototype/) |

## Good to know

- **Secure Boot is off** on this board, so unsigned code runs.
- **Boot chain:** PBL → XBL → ABL → `boot_a` = U-Boot → U-Boot's UEFI → ESP.
- The A/B **retry counter** decrements on every load; after ~7 boots ABL drops to
  fastboot. Reset with `fastboot --set-active=a`.
- **SE4 serial is 1.8 V** — a level shifter is needed on the adapter's TX.

See [docs/boot-chain.md](docs/boot-chain.md) for the reverse-engineering behind
all of the above.

## Licence

Apache 2.0. See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).
