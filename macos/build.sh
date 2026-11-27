#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-12.0}
OUTPUT="$ROOT/DynamicWallpaper"
ARCHS=${ARCHS:-$(uname -m)}
case " $ARCHS " in
    *" universal2 "*) ARCH_FLAGS="-arch arm64 -arch x86_64" ;;
    *" arm64 "*) ARCH_FLAGS="-arch arm64" ;;
    *" x86_64 "*) ARCH_FLAGS="-arch x86_64" ;;
    *) printf 'unsupported ARCHS: %s\n' "$ARCHS" >&2; exit 2 ;;
esac
TMP="$ROOT/.DynamicWallpaper.tmp.$$"
trap 'rm -f "$TMP"' EXIT HUP INT TERM

MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" xcrun clang \
    -x objective-c -O2 -DNDEBUG -fobjc-arc -fmodules \
    -Wall -Wextra -mmacosx-version-min="$DEPLOYMENT_TARGET" \
    $ARCH_FLAGS \
    "$ROOT"/Sources/*.m \
    -framework AppKit \
    -framework AVFoundation \
    -framework CoreGraphics \
    -framework ImageIO \
    -framework QuartzCore \
    -Wl,-dead_strip \
    -o "$TMP"

mv "$TMP" "$OUTPUT"
trap - EXIT HUP INT TERM
printf 'built %s (%s, macOS %s+)\n' "$OUTPUT" "$ARCHS" "$DEPLOYMENT_TARGET"
