#!/bin/sh
# Restore the stock Debian ESP, undoing flash-efi.sh. The board MUST be in EDL
# mode. See ../docs/board-flashing.md for setup and the paths in config.sh.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$DIR/config.sh" ] && . "$DIR/config.sh"

: "${QDL:?set QDL in board/config.sh (see docs/board-flashing.md)}"
: "${FIREHOSE:?set FIREHOSE in board/config.sh (prog_firehose_ddr.elf)}"
: "${DEBIAN_ESP:?set DEBIAN_ESP in board/config.sh (disk-sdcard.img.esp)}"
[ -x "$QDL" ]        || { echo "error: qdl not found at $QDL" >&2; exit 1; }
[ -f "$FIREHOSE" ]   || { echo "error: firehose not found at $FIREHOSE" >&2; exit 1; }
[ -f "$DEBIAN_ESP" ] || { echo "error: stock ESP not found at $DEBIAN_ESP" >&2; exit 1; }

W="$DIR/_flash"; mkdir -p "$W"
cp "$FIREHOSE" "$DIR/restore_esp.xml" "$W/"
cp "$DEBIAN_ESP" "$W/disk-sdcard.img.esp"
echo ">> Restoring the stock Debian ESP ..."
( cd "$W" && "$QDL" --storage emmc "$(basename "$FIREHOSE")" restore_esp.xml )
echo ">> Done. The board boots stock Debian again."
