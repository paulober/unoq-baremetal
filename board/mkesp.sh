#!/bin/sh
# Build myesp.img: a 64 MiB FAT32 EFI system partition holding the built .efi at
# EFI/BOOT/BOOTAA64.EFI, ready for flash-efi.sh. macOS (newfs_msdos + hdiutil).
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
EFI="$DIR/../build/esp/EFI/BOOT/BOOTAA64.EFI"
IMG="$DIR/myesp.img"

[ -f "$EFI" ] || { echo "error: $EFI not found; run 'make' first" >&2; exit 1; }

dd if=/dev/zero of="$IMG" bs=1m count=64 2>/dev/null

# newfs_msdos needs a device node, so attach the raw file first, format, detach.
DEV="$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$IMG" | head -1 | awk '{print $1}')"
newfs_msdos -F 32 -v EFI "$DEV" >/dev/null 2>&1
hdiutil detach "$DEV" >/dev/null

# Reattach with a mount point and drop the .efi into place.
MNT="$(mktemp -d)"
hdiutil attach -imagekey diskimage-class=CRawDiskImage -mountpoint "$MNT" "$IMG" >/dev/null
mkdir -p "$MNT/EFI/BOOT"
cp "$EFI" "$MNT/EFI/BOOT/BOOTAA64.EFI"
hdiutil detach "$MNT" >/dev/null
rmdir "$MNT" 2>/dev/null || true
echo ">> myesp.img built ($(du -h "$IMG" | cut -f1))"
