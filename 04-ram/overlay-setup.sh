#!/bin/sh
# init-bottom: build the overlay root.
#   lower  = squashfs live image (mounted from the LIVE partition)
#   upper  = encrypted persistence (or tmpfs in RAM-only mode)
# Mounts under /run/initramfs are moved into the new root by run-init, so the
# overlay lower/upper stay alive after switch_root.
# Kernel params: tc_overlay=1|0 tc_ram=0|1 tc_ram_size=... tc_tmpfs_size=...
PREREQ=""
prereqs() { echo "$PREREQ"; }
case "$1" in
prereqs) prereqs; exit 0 ;;
esac

. /scripts/functions

[ "${tc_overlay:-1}" = "1" ] || exit 0

ROOTMNT=${rootmnt:-/root}
IR=/run/initramfs
MEDIA=$IR/live
LOWER=$IR/lower
PERSIST=$IR/persistence

mkdir -p "$MEDIA" "$LOWER"

# move the mounted live media (ext4, ro) out of the way
mount --move "$ROOTMNT" "$MEDIA" || panic "cannot move live media"

# squashfs read-only lower (explicit loop device: no reliance on mount -o loop)
LOOP=$(losetup -f) || panic "no free loop device"
losetup -r "$LOOP" "$MEDIA/live/filesystem.squashfs" || panic "losetup failed"
mount -t squashfs -o ro "$LOOP" "$LOWER" || panic "cannot mount filesystem.squashfs"

# optional full RAM copy of the lower layer
if [ "${tc_ram:-0}" = "1" ]; then
	mkdir -p "$IR/ram-lower"
	mount -t tmpfs -o "size=${tc_ram_size:-2G}" tmpfs "$IR/ram-lower" || \
		panic "cannot mount ram-lower tmpfs"
	cp -a "$LOWER/." "$IR/ram-lower/"
	umount "$LOWER"
	mount --bind "$IR/ram-lower" "$LOWER" || panic "cannot bind ram-lower"
	log_begin_msg "RAM copy of live image ready"
	log_end_msg
fi

# upper/work: encrypted persistence if unlocked, otherwise tmpfs (RAM only)
if [ -d "$PERSIST/overlay" ]; then
	UPPER=$PERSIST/overlay/upper
	WORK=$PERSIST/overlay/work
else
	mkdir -p "$IR/overlay-ram"
	mount -t tmpfs -o "size=${tc_tmpfs_size:-2G}" tmpfs "$IR/overlay-ram" || \
		panic "cannot mount RAM overlay"
	UPPER=$IR/overlay-ram/upper
	WORK=$IR/overlay-ram/work
	log_warning_msg "No persistence: RAM-only session, data is lost on reboot"
fi
mkdir -p "$UPPER" "$WORK"

mount -t overlay overlay \
	-o "lowerdir=$LOWER,upperdir=$UPPER,workdir=$WORK" "$ROOTMNT" || \
	panic "cannot mount overlay root"

# volatile dirs stay in RAM
mount -t tmpfs -o mode=1777,nosuid,nodev,size="${tc_tmpfs_size:-2G}" tmpfs "$ROOTMNT/tmp" || \
	log_warning_msg "/tmp tmpfs failed"
mount -t tmpfs -o mode=1777,nosuid,nodev,size=1G tmpfs "$ROOTMNT/var/tmp" || \
	log_warning_msg "/var/tmp tmpfs failed"

# bind persistent data dirs listed in persistence.conf
if [ -f "$PERSIST/persistence.conf" ]; then
	while read -r target source mode; do
		case "$target" in ''|\#*) continue ;; esac
		mkdir -p "$ROOTMNT$target" "$PERSIST/$source"
		# /opt/sift: an empty persistence dir must not hide the image binaries
		if [ "$target" = "/opt/sift" ] && [ -z "$(ls -A "$PERSIST/$source" 2>/dev/null)" ]; then
			continue
		fi
		mount --bind "$PERSIST/$source" "$ROOTMNT$target" || \
			log_warning_msg "bind mount $target failed"
	done < "$PERSIST/persistence.conf"
fi
