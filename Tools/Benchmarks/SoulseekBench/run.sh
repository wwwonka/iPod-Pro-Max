#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [ ! -x "Plugins/Soulseek/bin/macos/soulseek-plugin" ]; then
    swift build --product SoulseekPlugin
    mkdir -p Plugins/Soulseek/bin/macos
    cp "$(swift build --show-bin-path)/SoulseekPlugin" Plugins/Soulseek/bin/macos/soulseek-plugin
fi
python3 Tools/Benchmarks/SoulseekBench/bench.py "$@"
