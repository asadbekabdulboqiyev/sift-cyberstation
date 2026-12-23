#!/usr/bin/env bash
# build-artifacts.sh - runs INSIDE an amd64 Debian container, invoked by
# build-usb-macos.sh. Produces ready-to-write pieces (no loop devices needed):
#   live.img      ext4 (LIVE)  : squashfs + kernel + initrd + GRUB modules
#   esp.img       FAT32 (EFI)  : /EFI/BOOT/BOOTX64.EFI (Mac/UEFI fallback)
#   mbr.bin       first 512B   : BIOS boot.img + MBR partition table
#   grub-core.img core.img for the post-MBR gap (sector 1)
#   layout.env    partition start sectors
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export DEBIAN_FRONTEND=noninteractive

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
OUT=${OUT:-/work/out}
BUILD=${BUILD:-/build}
CHROOT=$BUILD/chroot
LIVE_ROOT=$BUILD/live-root
MIRROR=${MIRROR:-http://deb.debian.org/debian}
RELEASE=${RELEASE:-bookworm}
ARCH=amd64
LIVE_MB=${LIVE_MB:-2048}
DISK_SIZE=${DISK_SIZE:-7360M}

[ "$(id -u)" -eq 0 ] || { echo "error: container must run as root" >&2; exit 1; }
[ "$(uname -m)" = "x86_64" ] || { echo "error: need amd64 container (got $(uname -m))" >&2; exit 1; }

# only install what is missing (fast retries on the preserved /build volume)
need=()
for p in debootstrap wget ca-certificates squashfs-tools mtools dosfstools \
	e2fsprogs grub-pc-bin grub-efi-amd64-bin grub-common parted kmod; do
	dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
done
if [ "${#need[@]}" -gt 0 ]; then
	apt-get update
	apt-get install -y --no-install-recommends "${need[@]}"
fi

mkdir -p "$BUILD" "$OUT" "$LIVE_ROOT/live" "$LIVE_ROOT/boot/grub"
INCLUDE=$(grep -Ev '^[[:space:]]*(#|$)' "$HERE/packages.txt" | paste -sd, -)

if [ ! -d "$CHROOT/etc" ]; then
	debootstrap --arch="$ARCH" --variant=minbase --include="$INCLUDE" \
		"$RELEASE" "$CHROOT" "$MIRROR"
fi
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
echo overlay >> "$CHROOT/etc/initramfs-tools/modules"
echo loop >> "$CHROOT/etc/initramfs-tools/modules"
echo squashfs >> "$CHROOT/etc/initramfs-tools/modules"
cat > "$CHROOT/etc/initramfs-tools/conf.d/audit.conf" <<'EOF'
MODULES=most
RESUME=none
EOF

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

# kernel + initramfs: skip when already built (retry speed).
# FORCE_INITRAMFS=1 regenerates (needed after changing initramfs scripts).
if ! chroot "$CHROOT" dpkg -s linux-image-amd64 >/dev/null 2>&1; then
	chroot "$CHROOT" apt-get update
	chroot "$CHROOT" apt-get -y --no-install-recommends install linux-image-amd64
fi
if [ "${FORCE_INITRAMFS:-0}" = "1" ] || ! ls "$CHROOT"/boot/initrd.img-* >/dev/null 2>&1; then
	chroot "$CHROOT" update-initramfs -u -k all
fi
chroot "$CHROOT" apt-get clean
rm -rf "$CHROOT"/var/lib/apt/lists/* "$CHROOT"/var/cache/apt/*.deb

# DNS at runtime comes from systemd-resolved (never bake the build host's DNS)
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$CHROOT/etc/resolv.conf"

cleanup

# squashfs
mksquashfs "$CHROOT" "$LIVE_ROOT/live/filesystem.squashfs" -comp zstd -noappend
kern=$(ls "$CHROOT"/boot/vmlinuz-* | sort -V | tail -1)
init=$(ls "$CHROOT"/boot/initrd.img-* | sort -V | tail -1)
cp "$kern" "$LIVE_ROOT/live/vmlinuz"
cp "$init" "$LIVE_ROOT/live/initrd.img"

# GRUB modules + grub.cfg for the LIVE partition
cp -a /usr/lib/grub/i386-pc "$LIVE_ROOT/boot/grub/"
cp -a /usr/lib/grub/x86_64-efi "$LIVE_ROOT/boot/grub/"
cat > "$LIVE_ROOT/boot/grub/grub.cfg" <<'EOF'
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
EOF

# BIOS: core.img (boot.img loads it from sector 1)
cat > "$BUILD/embedded.cfg" <<'EOF'
search --no-floppy --label --set=root LIVE
set prefix=($root)/boot/grub
EOF
grub-mkimage -O i386-pc -d /usr/lib/grub/i386-pc -p /boot/grub \
	-c "$BUILD/embedded.cfg" -o "$OUT/grub-core.img" \
	biosdisk part_msdos ext2 normal linux search search_label configfile echo
cp /usr/lib/grub/i386-pc/boot.img "$OUT/grub-boot.img"

# UEFI / Mac EFI: standalone BOOTX64.EFI with the same embedded search stub
mkdir -p "$BUILD/espdir/EFI/BOOT"
grub-mkimage -O x86_64-efi -d /usr/lib/grub/x86_64-efi -p /boot/grub \
	-c "$BUILD/embedded.cfg" -o "$BUILD/espdir/EFI/BOOT/BOOTX64.EFI" \
	fat part_msdos ext2 normal linux search search_label configfile echo

# ESP image (FAT32, smaller than the 128MiB partition)
rm -f "$OUT/esp.img"
mkfs.vfat -F 32 -n EFI -C "$OUT/esp.img" 128000
(cd "$BUILD/espdir" && mcopy -i "$OUT/esp.img" -s EFI ::/)

# LIVE ext4 image, populated without mounting (-d)
rm -f "$OUT/live.img"
mkfs.ext4 -q -F -L LIVE -d "$LIVE_ROOT" "$OUT/live.img" "${LIVE_MB}M"

# MBR layout: p1 ESP 128MiB, p2 LIVE, p3 persistence
LAYOUT=$BUILD/layout.img
truncate -s "$DISK_SIZE" "$LAYOUT"
parted -s "$LAYOUT" mklabel msdos
parted -s "$LAYOUT" mkpart primary fat32 1MiB 129MiB
parted -s "$LAYOUT" set 1 boot on
parted -s "$LAYOUT" mkpart primary ext4 129MiB $((129 + LIVE_MB))MiB
parted -s "$LAYOUT" mkpart primary $((129 + LIVE_MB))MiB 100%
dd if="$OUT/grub-boot.img" of="$LAYOUT" bs=1 count=446 conv=notrunc status=none
dd if="$LAYOUT" of="$OUT/mbr.bin" bs=512 count=1 status=none

P1=$(parted -sm "$LAYOUT" unit s print | awk -F: '$1==1 {gsub(/s$/,"",$2); print $2}')
P2=$(parted -sm "$LAYOUT" unit s print | awk -F: '$1==2 {gsub(/s$/,"",$2); print $2}')
P3=$(parted -sm "$LAYOUT" unit s print | awk -F: '$1==3 {gsub(/s$/,"",$2); print $2}')
rm -f "$LAYOUT"
printf 'P1_START=%s\nP2_START=%s\nP3_START=%s\n' "$P1" "$P2" "$P3" > "$OUT/layout.env"

( cd "$OUT" && sha256sum mbr.bin grub-core.img esp.img live.img > sha256sums.txt )
echo "artifacts ready in $OUT:"
cat "$OUT/layout.env"
cat "$OUT/sha256sums.txt"
