# Running on the board

Two ways to get the OS onto the UNO Q. The dev loop touches nothing on flash;
the persistent install rewrites the EFI partition but is fully reversible.

## 1. Dev loop — load into RAM (non-destructive)

Nothing is written to flash. The image runs from RAM and the board is back to
normal after a reboot. This is the fast inner loop (~20 s per iteration).

```
make send                       # builds and stages /tmp/b.efi
```

On the serial console (SE4, 115200 8N1), at the U-Boot prompt:

```
=> loady                        # start a YMODEM receive
```
Then send the file from your terminal. In `screen`:
`Ctrl-A :` then `exec !! lsb -vv /tmp/b.efi` (lrzsz's `lsb` is the YMODEM sender;
`brew install lrzsz`). Finally:
```
=> bootefi $loadaddr
```

## 2. Persistent install — flash the ESP (reversible)

This overwrites the Debian EFI system partition with the OS so it boots on power
up, with no host attached. It is **reversible**: `restore-esp.sh` writes the
stock ESP back. It is destructive only to the current ESP contents, which are
recreated from the factory image, and it needs the board in **EDL mode**.

### One-time setup

The flash tooling is not in this repo (proprietary / large). Copy the config
template and point it at the three files:

```
cp board/config.sh.example board/config.sh
$EDITOR board/config.sh
```

| variable | what | where to get it |
|---|---|---|
| `QDL` | EDL flashing tool | build from [linux-msm/qdl](https://github.com/linux-msm/qdl) |
| `FIREHOSE` | `prog_firehose_ddr.elf`, Qualcomm's signed programmer | Arduino UNO Q Debian image, under `flash/` |
| `DEBIAN_ESP` | `disk-sdcard.img.esp`, the stock ESP (restore only) | same Debian image |

`config.sh` is git-ignored. The Firehose programmer is proprietary — do not
commit or redistribute it.

### Enter EDL mode

Put the SoC into Emergency Download mode (USB `05C6:9008`). EDL lives in the SoC
ROM, so it is an unbrickable recovery path even if flash is wiped. Confirm with
`lsusb` (Linux) or System Information (macOS).

### Flash and restore

```
./board/flash-efi.sh            # build myesp.img, write it to the ESP
./board/restore-esp.sh          # roll back to the stock Debian ESP
```

`flash-efi.sh` rebuilds `myesp.img` (a 64 MiB FAT ESP holding the built `.efi`)
whenever the `.efi` is newer, via `mkesp.sh`. After flashing, reboot out of EDL
and ABL/U-Boot starts the installed `.efi`.
