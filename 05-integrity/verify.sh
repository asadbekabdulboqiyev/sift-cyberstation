#!/usr/bin/env bash
# verify.sh [--update-baseline]
# Compares the current hash manifest with the last known-good baseline.
# Exit codes are a bitmask: 0 ok, 1 changed, 2 missing, 4 new, 8 no baseline.
set -euo pipefail

BASE=${INTEGRITY_DIR:-/srv/audit-reports/integrity}
BASELINE=$BASE/baseline.sha256
LOG_DIR=$BASE/hashlog
UPDATE=0
[ "${1:-}" = "--update-baseline" ] && UPDATE=1

mountpoint -q /srv/audit-reports || {
	echo "verify: persistence not mounted at /srv/audit-reports" >&2
	exit 1
}
[ -r "$BASELINE" ] || { echo "verify: no baseline; run boot-hash --create-baseline" >&2; exit 8; }

/usr/local/sbin/boot-hash
LATEST=$LOG_DIR/manifest-latest.sha256

ts=$(date -u +%Y%m%dT%H%M%SZ)
REPORT=$LOG_DIR/verify-$ts.txt
rc=0
tmpd=$(mktemp -d)
trap 'rm -rf "$tmpd"' EXIT

hash_of() {
	awk -v want="$2" '{ h=$1; sub(/^[0-9a-f]+  /,""); if ($0==want) { print h; exit } }' "$1"
}

sed -n 's/^[0-9a-f]\{64\}  //p' "$BASELINE" | sort > "$tmpd/base.paths"
sed -n 's/^[0-9a-f]\{64\}  //p' "$LATEST" | sort > "$tmpd/cur.paths"

{
	echo "integrity verify $ts"
	echo "baseline: $BASELINE"
	echo "current : $LATEST"
	echo
} > "$REPORT"

while IFS= read -r p; do
	b=$(hash_of "$BASELINE" "$p")
	c=$(hash_of "$LATEST" "$p")
	if [ "$b" != "$c" ]; then
		echo "CHANGED $p" >> "$REPORT"
		rc=$((rc | 1))
	fi
done < "$tmpd/base.paths"

while IFS= read -r p; do
	echo "MISSING $p" >> "$REPORT"
	rc=$((rc | 2))
done < <(comm -23 "$tmpd/base.paths" "$tmpd/cur.paths")

while IFS= read -r p; do
	echo "NEW     $p" >> "$REPORT"
	rc=$((rc | 4))
done < <(comm -13 "$tmpd/base.paths" "$tmpd/cur.paths")

if [ "$rc" -eq 0 ]; then
	echo "OK: all key files match baseline" >> "$REPORT"
fi
chmod 400 "$REPORT"
cat "$REPORT"

if [ "$UPDATE" -eq 1 ]; then
	cp -f "$LATEST" "$BASELINE"
	chmod 400 "$BASELINE"
	echo "baseline updated (reviewed)" >&2
fi
exit "$rc"
