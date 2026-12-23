#!/usr/bin/env bash
# build-usb-macos.sh [work-dir]
# macOS host: builds the USB artifacts inside an amd64 Debian container.
# Writing to the USB is a separate, confirmed step: write-usb-macos.sh.
set -euo pipefail

WORK=${1:-$HOME/usb-build}
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)

[ "$(uname -s)" = "Darwin" ] || { echo "error: macOS only (use build-live.sh on Linux)" >&2; exit 1; }
command -v docker >/dev/null || { echo "error: docker not installed" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "error: start Docker Desktop first" >&2; exit 1; }

mkdir -p "$WORK/out"
docker run --rm --privileged --platform linux/amd64 \
	-v "$REPO:/repo" -v "$WORK/out:/work/out" \
	-e OUT=/work/out \
	debian:bookworm bash /repo/01-image/build-artifacts.sh

echo
echo "Artifacts: $WORK/out"
echo "Next (erases the USB): sudo bash $HERE/write-usb-macos.sh /dev/diskX $WORK/out"
