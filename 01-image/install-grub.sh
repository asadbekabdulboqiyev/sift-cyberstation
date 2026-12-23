#!/usr/bin/env bash
# install-grub.sh <usb-device> <build-dir>
# Layer 1: GRUB for UEFI (incl. Apple/Mac EFI fallback path) and legacy BIOS.
# Apple/Mac: the ESP is FAT32 and GRUB is installed to /EFI/BOOT/BOOTX64.EFI
# (--removable) because Macs only boot that fallback path from USB.
set -euo pipefail

USB=${1:?usage: $0 <usb-device> <build-dir>}
BUILD=${2:?usage: $0 <usb-device> <build-dir>}

part() { local dev=$1 n=$2; if [[ $dev =~ [0-9]$ ]]; then printf '%sp%s' "$dev" "$n"; else printf '%s%s' "$dev" "$n"; fi; }

[ "$(id -u)" -eq 0 ] || { echo "error: run as root" >&2; exit 1; }
[ -b "$USB" ] || { echo "error: $USB is not a block device" >&2; exit 1; }

LIVE_MNT=$BUILD/mnt-live
EFI_MNT=$BUILD/mnt-efi
mkdir -p "$LIVE_MNT" "$EFI_MNT"
mount "$(part "$USB" 2)" "$LIVE_MNT"
mount "$(part "$USB" 1)" "$EFI_MNT"
cleanup() {
	umount "$EFI_MNT" 2>/dev/null || true
	umount "$LIVE_MNT" 2>/dev/null || true
}
trap cleanup EXIT

[ -d "$LIVE_MNT/live" ] || { echo "error: live image missing, run build-live.sh first" >&2; exit 1; }

# legacy BIOS: core.img goes into the post-MBR gap (1MiB alignment from build-live.sh)
grub-install --target=i386-pc --recheck --boot-directory="$LIVE_MNT/boot" "$USB"

# UEFI incl. Apple EFI: --removable writes /EFI/BOOT/BOOTX64.EFI, no NVRAM writes
grub-install --target=x86_64-efi --efi-directory="$EFI_MNT" \
	--boot-directory="$LIVE_MNT/boot" --removable --recheck

cat > "$LIVE_MNT/boot/grub/grub.cfg" <<'EOF'
set default=0
set timeout=10
set gfxpayload=keep

menuentry "Sift CyberStation - persistent (LUKS)" {
    search --no-floppy --label --set=root LIVE
    linux /live/vmlinuz root=LABEL=LIVE rootfstype=ext4 ro rootwait \
        tc_luks=1 tc_luks_label=PERSISTENCE tc_luks_optional=0 tc_overlay=1 \
        noresume quiet
    initrd /live/initrd.img
}

menuentry "Sift CyberStation - RAM only (no persistence)" {
    search --no-floppy --label --set=root LIVE
    linux /live/vmlinuz root=LABEL=LIVE rootfstype=ext4 ro rootwait \
        tc_luks=0 tc_overlay=1 noresume quiet
    initrd /live/initrd.img
}

menuentry "Sift CyberStation - persistent (verbose)" {
    search --no-floppy --label --set=root LIVE
    linux /live/vmlinuz root=LABEL=LIVE rootfstype=ext4 ro rootwait \
        tc_luks=1 tc_luks_label=PERSISTENCE tc_luks_optional=0 tc_overlay=1 \
        noresume
    initrd /live/initrd.img
}
EOF

sync
echo "GRUB installed (BIOS + UEFI). Mac: hold Option at power-on, choose \"EFI Boot\"."
