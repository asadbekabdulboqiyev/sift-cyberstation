#!/usr/bin/env bash
# write-usb-macos.sh <usb-device e.g. /dev/disk4> <artifacts-dir>
# Writes the prebuilt artifacts to the USB. ERASES the target.
# If not run as root, it asks for confirmation, then re-runs itself through
# the macOS administrator prompt (osascript "with administrator privileges").
set -euo pipefail

USB=${1:?usage: $0 <usb-device e.g. /dev/disk4> <artifacts-dir>}
OUT=${2:?usage: $0 <usb-device> <artifacts-dir>}
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

[ "$(uname -s)" = "Darwin" ] || { echo "error: macOS only" >&2; exit 1; }
diskutil info "$USB" >/dev/null 2>&1 || { echo "error: $USB not found" >&2; exit 1; }

for f in mbr.bin grub-core.img esp.img live.img layout.env; do
	[ -r "$OUT/$f" ] || { echo "error: missing $OUT/$f (run build-usb-macos.sh)" >&2; exit 1; }
done

if [ "$(id -u)" -ne 0 ]; then
	if [ "${CONFIRMED:-0}" != "1" ]; then
		diskutil info "$USB" | grep -E 'Device / Media Name|Disk Size|Removable Media'
		read -r -p "This ERASES $USB. Type ERASE to continue: " ans
		[ "$ans" = "ERASE" ] || { echo "aborted"; exit 1; }
	fi
	# paths are project-controlled (no quotes/spaces expected)
	osascript -e "do shell script \"CONFIRMED=1 '$SELF' '$USB' '$OUT'\" with administrator privileges"
	exit $?
fi

if [ "${CONFIRMED:-0}" != "1" ] && [ -t 0 ]; then
	read -r -p "This ERASES $USB. Type ERASE to continue: " ans
	[ "$ans" = "ERASE" ] || { echo "aborted"; exit 1; }
fi

# shellcheck source=/dev/null
. "$OUT/layout.env"

diskutil unmountDisk "$USB"
RAW=/dev/r$(basename "$USB")

echo "[1/4] MBR (boot.img + partition table) -> $RAW"
dd if="$OUT/mbr.bin"       of="$RAW" bs=512 count=1 conv=notrunc
echo "[2/4] grub core.img -> sector 1"
# conv=sync: pad the last partial block (core.img is not 512-byte aligned)
dd if="$OUT/grub-core.img" of="$RAW" bs=512 seek=1 conv=notrunc,sync
echo "[3/4] EFI system partition ($OUT/esp.img) -> sector $P1_START"
# bs=1m: 512-byte writes to USB flash are pathologically slow
dd if="$OUT/esp.img"       of="$RAW" bs=1m seek="$((P1_START / 2048))" conv=notrunc
echo "[4/4] LIVE partition ($OUT/live.img) -> sector $P2_START"
dd if="$OUT/live.img"      of="$RAW" bs=1m seek="$((P2_START / 2048))" conv=notrunc
sync
echo "all four writes finished"

echo "written."
echo "Boot it on an x86_64 machine: the operator TUI starts automatically on tty1."
echo "Menu 8 creates the encrypted persistence (or run, inside the live system):"
echo "  sudo /usr/local/share/sift-cyberstation/setup-persistence    # auto-detects the USB"
echo "Then reboot into the persistent entry and use menu 9: boot-hash --create-baseline"
