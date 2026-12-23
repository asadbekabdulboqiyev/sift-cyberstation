#!/usr/bin/env bash
# build-live.sh <usb-device> <build-dir>
# Layer 1: minimal Debian live image (squashfs) written to USB partition 2.
# Also wires layers 2-5 into the image before it is squashed.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

USB=${1:?usage: $0 <usb-device e.g. /dev/sdX> <build-dir>}
BUILD=${2:?usage: $0 <usb-device> <build-dir>}
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHROOT=$BUILD/chroot
LIVE=$BUILD/live
MIRROR=${MIRROR:-http://deb.debian.org/debian}
RELEASE=${RELEASE:-bookworm}
ARCH=amd64

part() { local dev=$1 n=$2; if [[ $dev =~ [0-9]$ ]]; then printf '%sp%s' "$dev" "$n"; else printf '%s%s' "$dev" "$n"; fi; }

[ "$(id -u)" -eq 0 ] || { echo "error: run as root" >&2; exit 1; }
[ -b "$USB" ] || { echo "error: $USB is not a block device" >&2; exit 1; }

# never touch the disk that hosts the running system
for m in / /boot /boot/efi; do
	src=$(findmnt -no SOURCE --target "$m" 2>/dev/null || true)
	[ -n "$src" ] || continue
	if lsblk -no PKNAME "$src" 2>/dev/null | grep -qx "$(basename "$USB")"; then
		echo "error: refusing to write to $USB: it hosts $m" >&2
		exit 1
	fi
done

read -r -p "This ERASES $USB. Type ERASE to continue: " ans
[ "$ans" = "ERASE" ] || { echo "aborted"; exit 1; }

apt-get update
apt-get install -y --no-install-recommends debootstrap squashfs-tools parted \
	dosfstools mtools rsync grub-pc-bin grub-efi-amd64-bin grub-common \
	cryptsetup-bin udev

mkdir -p "$BUILD" "$LIVE"
INCLUDE=$(grep -Ev '^[[:space:]]*(#|$)' "$HERE/packages.txt" | paste -sd, -)

if [ ! -d "$CHROOT/etc" ]; then
	debootstrap --arch="$ARCH" --variant=minbase --include="$INCLUDE" \
		"$RELEASE" "$CHROOT" "$MIRROR"
fi

# keep services from starting inside the build chroot
printf '#!/bin/sh\nexit 101\n' > "$CHROOT/usr/sbin/policy-rc.d"
chmod +x "$CHROOT/usr/sbin/policy-rc.d"

mount --bind /dev "$CHROOT/dev"
mount -t devpts devpts "$CHROOT/dev/pts" 2>/dev/null || true
mount -t proc proc "$CHROOT/proc"
mount -t sysfs sysfs "$CHROOT/sys"
cleanup() {
	for m in dev/pts dev proc sys; do umount -lf "$CHROOT/$m" 2>/dev/null || true; done
}
trap cleanup EXIT

# resolv.conf may be a dangling symlink after debootstrap configured
# systemd-resolved - replace it with the build host's working copy
rm -f "$CHROOT/etc/resolv.conf"
cp /etc/resolv.conf "$CHROOT/etc/resolv.conf"

# keep an existing chroot in sync with packages.txt (no-op if all installed)
PKGS=$(grep -Ev '^[[:space:]]*(#|$)' "$HERE/packages.txt" | tr '\n' ' ')
chroot "$CHROOT" apt-get update
# shellcheck disable=SC2086
chroot "$CHROOT" apt-get -y --no-install-recommends install $PKGS

# no hibernation resume; overlay/loop/squashfs must exist in the initramfs
echo overlay >> "$CHROOT/etc/initramfs-tools/modules"
echo loop >> "$CHROOT/etc/initramfs-tools/modules"
echo squashfs >> "$CHROOT/etc/initramfs-tools/modules"
cat > "$CHROOT/etc/initramfs-tools/conf.d/audit.conf" <<'EOF'
MODULES=most
RESUME=none
EOF

# layer 2 (LUKS persistence) + layer 4 (overlay root) initramfs scripts
install -D -m 755 "$REPO/02-persistence/initramfs/hooks/luks-persist" \
	"$CHROOT/etc/initramfs-tools/hooks/luks-persist"
install -D -m 755 "$REPO/02-persistence/initramfs/scripts/local-top/luks-persist" \
	"$CHROOT/etc/initramfs-tools/scripts/local-top/luks-persist"
install -D -m 755 "$REPO/04-ram/overlay-setup.sh" \
	"$CHROOT/etc/initramfs-tools/scripts/init-bottom/overlay-persist"
# first-boot persistence creation (run from the RAM-only entry)
install -D -m 755 "$REPO/02-persistence/setup-luks.sh" \
	"$CHROOT/usr/local/share/sift-cyberstation/setup-persistence"
install -D -m 644 "$REPO/02-persistence/persistence.conf" \
	"$CHROOT/usr/local/share/sift-cyberstation/persistence.conf"

# layers 3 + 5 (systemd pipeline, integrity) into the image
"$REPO/03-systemd/install.sh" "$CHROOT"
"$REPO/05-integrity/install.sh" "$CHROOT"

# Sift (operator tool), if prebuilt binaries are in sift/bin
if [ -d "$REPO/sift/bin" ]; then
	install -d -m 750 "$CHROOT/opt/sift"
	for f in "$REPO"/sift/bin/Sift "$REPO"/sift/bin/Sift-*; do
		[ -f "$f" ] && install -m 755 "$f" "$CHROOT/opt/sift/$(basename "$f")"
	done
	[ -e "$CHROOT/opt/sift/Sift" ] && ln -sfn Sift "$CHROOT/opt/sift/sift"
	for n in scan master replay worker dashboard; do
		[ -e "$CHROOT/opt/sift/Sift-$n" ] && ln -sfn "Sift-$n" "$CHROOT/opt/sift/sift-$n"
	done
fi

chroot "$CHROOT" apt-get update
chroot "$CHROOT" apt-get -y --no-install-recommends install linux-image-amd64
chroot "$CHROOT" update-initramfs -u -k all
chroot "$CHROOT" apt-get clean
rm -rf "$CHROOT"/var/lib/apt/lists/* "$CHROOT"/var/cache/apt/*.deb

# DNS at runtime comes from systemd-resolved (never bake the build host's DNS)
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$CHROOT/etc/resolv.conf"

# unmount chroot pseudo-filesystems BEFORE squashing (never archive /proc /sys /dev)
cleanup

# squashfs + kernel/initrd
mksquashfs "$CHROOT" "$LIVE/filesystem.squashfs" -comp zstd -noappend
kern=$(ls "$CHROOT"/boot/vmlinuz-* | sort -V | tail -1)
init=$(ls "$CHROOT"/boot/initrd.img-* | sort -V | tail -1)
cp "$kern" "$LIVE/vmlinuz"
cp "$init" "$LIVE/initrd.img"

# USB layout: p1 ESP (UEFI/Mac), p2 LIVE, p3 LUKS persistence
umount "$(part "$USB" 1)" 2>/dev/null || true
umount "$(part "$USB" 2)" 2>/dev/null || true
parted -s "$USB" mklabel msdos
parted -s "$USB" mkpart primary fat32 1MiB 513MiB
parted -s "$USB" set 1 boot on
parted -s "$USB" mkpart primary ext4 513MiB 4609MiB
parted -s "$USB" mkpart primary 4609MiB 100%
partprobe "$USB" || true
udevadm settle
mkfs.vfat -F32 -n EFI "$(part "$USB" 1)"
mkfs.ext4 -F -L LIVE "$(part "$USB" 2)"

mkdir -p "$BUILD/mnt-live"
mount "$(part "$USB" 2)" "$BUILD/mnt-live"
rsync -a "$LIVE/" "$BUILD/mnt-live/live/"
umount "$BUILD/mnt-live"

echo "image built. next: 02-persistence/setup-luks.sh $(part "$USB" 3)"
echo "then: 01-image/install-grub.sh $USB $BUILD"
