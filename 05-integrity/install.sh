#!/usr/bin/env bash
# install.sh [target-root]
# Layer 5: install integrity hashing/verification and its units.
set -euo pipefail

ROOT=${1:-/}
HERE=$(cd "$(dirname "$0")" && pwd)

[ "$(id -u)" -eq 0 ] || { echo "error: run as root" >&2; exit 1; }

install -d -m 755 "$ROOT/usr/local/sbin" "$ROOT/etc/audit" "$ROOT/etc/systemd/system"
install -d -m 700 "$ROOT/srv/audit-reports/integrity/hashlog"

install -m 755 "$HERE/boot-hash.sh" "$ROOT/usr/local/sbin/boot-hash"
install -m 755 "$HERE/verify.sh" "$ROOT/usr/local/sbin/verify-integrity"
install -m 644 "$HERE/keyfiles.conf" "$ROOT/etc/audit/keyfiles.conf"
install -m 644 "$HERE/integrity.service" "$ROOT/etc/systemd/system/integrity.service"
install -m 644 "$HERE/integrity.timer" "$ROOT/etc/systemd/system/integrity.timer"

if [ "$ROOT" = "/" ]; then
	systemctl daemon-reload
	systemctl enable integrity.service integrity.timer
else
	mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants" \
		"$ROOT/etc/systemd/system/timers.target.wants"
	ln -sfn /etc/systemd/system/integrity.service \
		"$ROOT/etc/systemd/system/multi-user.target.wants/integrity.service"
	ln -sfn /etc/systemd/system/integrity.timer \
		"$ROOT/etc/systemd/system/timers.target.wants/integrity.timer"
fi

echo "layer 5 installed. After first boot + review: boot-hash --create-baseline"
