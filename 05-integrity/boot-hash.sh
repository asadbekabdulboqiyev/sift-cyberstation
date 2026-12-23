#!/usr/bin/env bash
# boot-hash [--create-baseline]
# Hashes keyfiles.conf entries into the encrypted persistence partition.
# The baseline is "last known good" and is never created silently.
set -euo pipefail

KEYFILES=${KEYFILES:-/etc/audit/keyfiles.conf}
BASE=${INTEGRITY_DIR:-/srv/audit-reports/integrity}
LOG_DIR=$BASE/hashlog
BASELINE=$BASE/baseline.sha256
MODE=${1:-hash}

mountpoint -q /srv/audit-reports || {
	echo "boot-hash: persistence not mounted at /srv/audit-reports" >&2
	exit 1
}
[ -r "$KEYFILES" ] || { echo "boot-hash: $KEYFILES missing" >&2; exit 1; }

install -d -m 700 "$BASE" "$LOG_DIR"
exec 9> "$BASE/.lock"
flock -n 9 || { echo "boot-hash: another integrity run is active" >&2; exit 75; }

ts=$(date -u +%Y%m%dT%H%M%SZ)
out=$LOG_DIR/manifest-$ts.sha256

hash_paths() {
	local p
	while IFS= read -r p; do
		case "$p" in ''|\#*) continue ;; esac
		if [ -d "$p" ]; then
			find "$p" -xdev -type f -print0 | sort -z | xargs -0 -r sha256sum
		elif [ -f "$p" ]; then
			sha256sum "$p"
		else
			printf 'MISSING %s\n' "$p"
		fi
	done < "$KEYFILES"
}

hash_paths > "$out.tmp"
mv "$out.tmp" "$out"
chmod 400 "$out"
ln -sfn "$(basename "$out")" "$LOG_DIR/manifest-latest.sha256"

# keep the log bounded
ls -1t "$LOG_DIR"/manifest-*.sha256 2>/dev/null | tail -n +51 | xargs -r rm -f

case "$MODE" in
--create-baseline)
	cp -f "$out" "$BASELINE"
	chmod 400 "$BASELINE"
	echo "baseline created: $BASELINE"
	;;
hash)
	if [ ! -e "$BASELINE" ]; then
		echo "boot-hash: WARNING no baseline yet; run: boot-hash --create-baseline (after review)" >&2
		exit 8
	fi
	;;
*)
	echo "usage: $0 [--create-baseline]" >&2
	exit 64
	;;
esac
