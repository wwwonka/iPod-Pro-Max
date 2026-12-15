#!/bin/bash
# Double-click in Finder: builds iPod Pro Max for macOS, lays Build/ out as the
# root of an iPod, then shows it. Same as: Tools/Build/build.sh mac (see it for options).
cd "$(dirname "$0")/../.."
if Tools/Build/build.sh mac "$@"; then
    open Build
    echo; echo "Done: Build/ is the iPod. Run sh Build/LAUNCHER.bat to launch the app."
else
    echo; echo "Build failed (see above)."
    read -r -n 1 -p "Press a key to close…"
fi
