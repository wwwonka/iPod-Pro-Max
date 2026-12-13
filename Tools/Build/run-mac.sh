#!/bin/sh
# ./run-mac.sh       -> AppKit (native)
# ./run-mac.sh gtk   -> GTK 4 via Homebrew, to preview the Linux look on the Mac
set -e
cd "$(dirname "$0")/../.."
if [ "${1:-}" = "gtk" ]; then
    export IPPM_PORTABLE_ROOT="$PWD/Build"
    export SCUI_DEFAULT_BACKEND=GtkBackend
    export PKG_CONFIG_PATH="$(brew --prefix)/lib/pkgconfig"
    swift package resolve --scratch-path .build-gtk
    Tools/Build/patch-dependencies.sh .build-gtk
    swift run --scratch-path .build-gtk iPodProMaxApp
else
    if [ -n "${IPPM_PORTABLE_ROOT:-}" ]; then
        if [ ! -d "$IPPM_PORTABLE_ROOT" ]; then
            printf 'error: portable root is not a directory: %s\n' "$IPPM_PORTABLE_ROOT" >&2
            exit 1
        fi
        if [ ! -d "$IPPM_PORTABLE_ROOT/iPod_Control" ]; then
            printf 'error: portable root has no iPod_Control directory: %s\n' "$IPPM_PORTABLE_ROOT" >&2
            exit 1
        fi
    else
        IPPM_PORTABLE_ROOT="$PWD/Build"
    fi
    export IPPM_PORTABLE_ROOT
    swift package resolve
    Tools/Build/patch-dependencies.sh .build
    swift run iPodProMaxApp
fi
