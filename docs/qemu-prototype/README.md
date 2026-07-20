# QEMU prototype

The bring-up worked out under QEMU `virt` before the board port. Same ideas as
the board OS (`../../src`), but with the parts QEMU emulates: a PL011 UART
instead of the GENI serial engine, and GICv2 (MMIO) instead of GICv3.

| file | what |
|---|---|
| `boot.S` | UART I/O, `print_hex`, `str_to_uint`, exception vectors, timer IRQ, a shell with `help` / `el` / `uptime` |
| `sched.S` | cooperative context switch between two tasks (`ABAB…`) |
| `sched_preempt.S` | preemptive scheduler: the timer forces the switch |

```bash
make run             # the bring-up sketch
make run-sched       # cooperative scheduler
make run-sched-pre   # preemptive scheduler
```

Quit QEMU with `Ctrl-A` then `x`. Needs `clang`, `lld` and
`qemu-system-aarch64`.
