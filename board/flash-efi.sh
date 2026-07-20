#!/bin/sh
# Flash the built .efi to the board's EFI partition over EDL (Firehose).
# The board MUST be in EDL mode (USB 05C6:9008). Reversible with restore-esp.sh.
# See ../docs/board-flashing.md for setup and the paths in config.sh.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$DIR/config.sh" ] && . "$DIR/config.sh"

: "${QDL:?set QDL in board/config.sh (see docs/board-flashing.md)}"
: "${FIREHOSE:?set FIREHOSE in board/config.sh (prog_firehose_ddr.elf)}"
[ -x "$QDL" ]      || { echo "error: qdl not found at $QDL" >&2; exit 1; }
[ -f "$FIREHOSE" ] || { echo "error: firehose not found at $FIREHOSE" >&2; exit 1; }

# Rebuild the ESP image if it is missing or older than the current .efi.
EFI="$DIR/../build/esp/EFI/BOOT/BOOTAA64.EFI"
if [ ! -f "$DIR/myesp.img" ] || [ "$EFI" -nt "$DIR/myesp.img" ]; then
    sh "$DIR/mkesp.sh"
fi

W="$DIR/_flash"; mkdir -p "$W"
cp "$FIREHOSE" "$DIR/myesp.img" "$DIR/write_efi.xml" "$W/"
echo ">> Writing the EFI partition with your .efi ..."
( cd "$W" && "$QDL" --storage emmc "$(basename "$FIREHOSE")" write_efi.xml )
echo ">> Done. Reboot out of EDL; ABL/U-Boot will start your .efi."
