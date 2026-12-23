#!/usr/bin/env bash
# setup-luks.sh <persistence-partition e.g. /dev/sdX3>
# Layer 2: LUKS2-encrypted persistence partition (label PERSISTENCE) + ext4.
set -euo pipefail

DEV=${1:-}
detect_persistence() {
	local live disk p
	live=$(findmnt -no SOURCE /run/initramfs/live 2>/dev/null || true)
	[ -n "$live" ] || return 1
	disk=$(lsblk -no PKNAME "$live" 2>/dev/null | head -1)
	[ -n "$disk" ] || return 1
	for p in "/dev/${disk}3" "/dev/${disk}p3"; do
		[ -b "$p" ] && { printf '%s\n' "$p"; return 0; }
	done
	return 1
}
if [ -z "$DEV" ]; then
	DEV=$(detect_persistence) || {
		echo "error: cannot auto-detect the USB persistence partition;" >&2
		echo "       pass it explicitly, e.g. /dev/sdX3" >&2
		exit 1
	}
	echo "auto-detected persistence partition: $DEV"
fi
HERE=$(cd "$(dirname "$0")" && pwd)
MAPPER=persistence
MNT=/mnt/persistence

[ "$(id -u)" -eq 0 ] || { echo "error: run as root" >&2; exit 1; }
[ -b "$DEV" ] || { echo "error: $DEV is not a block device" >&2; exit 1; }

if [ "$(blkid -o value -s TYPE "$DEV" 2>/dev/null || true)" != "crypto_LUKS" ]; then
	echo "Formatting $DEV as LUKS2 (you will be asked for a passphrase twice)"
	cryptsetup luksFormat --type luks2 --label PERSISTENCE \
		--cipher aes-xts-plain64 --key-size 512 --hash sha256 "$DEV"
else
	echo "$DEV is already LUKS - keeping existing header"
fi

if [ -e "/dev/mapper/$MAPPER" ]; then
	echo "/dev/mapper/$MAPPER already open"
else
	cryptsetup open "$DEV" "$MAPPER"
fi
mkfs.ext4 -F -L persistence "/dev/mapper/$MAPPER"

mkdir -p "$MNT"
mountpoint -q "$MNT" || mount "/dev/mapper/$MAPPER" "$MNT"
mkdir -p "$MNT"/overlay/{upper,work} "$MNT"/data/{audit-logs,sift,reports,root}
chmod 700 "$MNT/overlay/upper" "$MNT/overlay/work" "$MNT/data/reports" "$MNT/data/root"
chmod 750 "$MNT/data/audit-logs" "$MNT/data/sift"
install -m 644 "$HERE/persistence.conf" "$MNT/persistence.conf"

umount "$MNT"
cryptsetup close "$MAPPER"
echo "persistence ready on $DEV (label PERSISTENCE)"
