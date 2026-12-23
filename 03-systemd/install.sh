#!/usr/bin/env bash
# install.sh [target-root]
# Layer 3: install the systemd pipeline. Default root "/" (booted USB);
# pass a chroot path during image build.
set -euo pipefail

ROOT=${1:-/}
HERE=$(cd "$(dirname "$0")" && pwd)

[ "$(id -u)" -eq 0 ] || { echo "error: run as root" >&2; exit 1; }

install -d -m 755 "$ROOT/etc/audit" "$ROOT/etc/sift" \
	"$ROOT/etc/systemd/system" "$ROOT/etc/systemd/journald.conf.d" \
	"$ROOT/etc/systemd/network" "$ROOT/usr/local/lib" "$ROOT/usr/local/bin" \
	"$ROOT/opt/sift" "$ROOT/var/log/audit" "$ROOT/srv/audit-reports"

install -m 644 "$HERE/audit-env.conf" "$ROOT/etc/audit/audit-env.conf"
install -m 644 "$HERE/scope.conf.example" "$ROOT/etc/audit/scope.conf.example"
install -m 755 "$HERE/bin/audit-run" "$ROOT/usr/local/lib/audit-run"
install -m 755 "$HERE/bin/scope-check" "$ROOT/usr/local/lib/scope-check"
install -m 755 "$HERE/bin/nmap-discovery" "$ROOT/usr/local/bin/nmap-discovery"
install -m 755 "$HERE/bin/report-gen" "$ROOT/usr/local/bin/report-gen"
install -m 755 "$HERE/bin/audit-tui" "$ROOT/usr/local/bin/audit-tui"
install -m 755 "$HERE/sift.example" "$ROOT/opt/sift/sift.example"
install -m 644 "$HERE/scenario.example.yaml" "$ROOT/etc/sift/scenario.example.yaml"

for u in audit.target net-wait.service nmap-discovery.service \
	sift-exec.service report-gen.service; do
	install -m 644 "$HERE/$u" "$ROOT/etc/systemd/system/$u"
done

# RAM-only: volatile journal, never on the host disk
cat > "$ROOT/etc/systemd/journald.conf.d/audit.conf" <<'EOF'
[Journal]
Storage=volatile
RuntimeMaxUse=256M
EOF

# no swap, no hibernation resume
ln -sfn /dev/null "$ROOT/etc/systemd/system/swap.target"

# usbguard: keep installed but do NOT auto-start. An empty policy blocks
# USB keyboards / the boot stick itself. Enable on the target hardware after:
#   usbguard generate-policy > /etc/usbguard/rules.conf
rm -f "$ROOT/etc/systemd/system/basic.target.wants/usbguard.service" \
	"$ROOT/etc/systemd/system/multi-user.target.wants/usbguard-dbus.service" \
	"$ROOT/etc/systemd/system/dbus-org.usbguard.service"

# no background apt timers on a live system
for u in apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service; do
	ln -sfn /dev/null "$ROOT/etc/systemd/system/$u"
done

# trim setuid bits that a root operator does not need
for f in usr/bin/fusermount3 usr/bin/ntfs-3g usr/bin/mount usr/bin/umount \
	usr/lib/openssh/ssh-keysign; do
	if [ -e "$ROOT/$f" ]; then
		chmod u-s "$ROOT/$f"
	fi
done

# wired DHCP via systemd-networkd (network-online.target)
install -m 644 "$HERE/20-wired.network" "$ROOT/etc/systemd/network/20-wired.network"

# easier operation: auto-login on tty1 + operator TUI, and the setup wizard
install -d -m 755 "$ROOT/etc/systemd/system/getty@tty1.service.d"
install -m 644 "$HERE/autologin.conf" \
	"$ROOT/etc/systemd/system/getty@tty1.service.d/autologin.conf"
install -d -m 755 "$ROOT/etc/profile.d"
install -m 644 "$HERE/audit-tui-profile.sh" "$ROOT/etc/profile.d/audit-tui.sh"
if [ -e "$ROOT/lib/systemd/system/systemd-networkd.service" ]; then
	mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants" \
		"$ROOT/etc/systemd/system/sockets.target.wants"
	ln -sfn /lib/systemd/system/systemd-networkd.service \
		"$ROOT/etc/systemd/system/multi-user.target.wants/systemd-networkd.service"
	ln -sfn /lib/systemd/system/systemd-networkd.socket \
		"$ROOT/etc/systemd/system/sockets.target.wants/systemd-networkd.socket"
fi
if [ -e "$ROOT/lib/systemd/system/systemd-resolved.service" ]; then
	mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants"
	ln -sfn /lib/systemd/system/systemd-resolved.service \
		"$ROOT/etc/systemd/system/multi-user.target.wants/systemd-resolved.service"
fi

if [ "$ROOT" = "/" ]; then
	systemctl daemon-reload
	systemctl enable audit.target
else
	mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants"
	ln -sfn /etc/systemd/system/audit.target \
		"$ROOT/etc/systemd/system/multi-user.target.wants/audit.target"
fi

echo "layer 3 installed. fill $ROOT/etc/audit/scope.conf before starting audit.target"
