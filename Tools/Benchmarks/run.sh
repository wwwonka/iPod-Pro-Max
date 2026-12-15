#!/bin/bash
# Reproducible macOS baseline benchmarks for iPod Pro Max:
#   1. Build time (cold build + incremental build after a 1-line Swift edit, reverted cleanly)
#   2. Mac app bundle size by component (+ companion macOS CLI and plug-ins in Build/)
#   3. App startup time (with launch transition and with IPPM_NO_LAUNCH_PANEL=1)
#
# Calls Tools/Build/build.sh mac without modifying it, writes only inside this worktree's
# Build/ and .build-work/, and never modifies source files permanently.
set -euo pipefail

cd "$(dirname "$0")/../.."
ROOT=$(pwd -P)

SKIP_COLD=0
KEEP_DOWNLOADS=0
LAUNCH_RUNS=4
JSON_OUT=""

while [ $# -gt 0 ]; do
    case "$1" in
        --skip-cold) SKIP_COLD=1 ;;
        --keep-downloads) KEEP_DOWNLOADS=1 ;;
        --runs)
            shift
            [ $# -gt 0 ] || { echo "error: --runs requires a number" >&2; exit 2; }
            LAUNCH_RUNS="$1"
            ;;
        --json-out)
            shift
            [ $# -gt 0 ] || { echo "error: --json-out requires a path" >&2; exit 2; }
            JSON_OUT="$1"
            ;;
        -h|--help)
            cat <<'EOF'
Usage: Tools/Benchmarks/run.sh [options]
  --skip-cold        Skip wiping caches and running the cold build
  --keep-downloads   Keep downloaded tarballs/vendor archives during cold clean
  --runs N           Number of launch runs per startup mode (default: 4)
  --json-out PATH    Write combined benchmark JSON summary to PATH
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
    shift
done

BENCH_DIR="$ROOT/.build-work/benchmarks"
mkdir -p "$BENCH_DIR"

TOUCH_FILE="iPod Pro Max/App/LaunchReadiness.swift"
if [ ! -f "$TOUCH_FILE" ]; then
    echo "error: expected source file not found: $TOUCH_FILE" >&2
    exit 1
fi
if ! git diff --quiet -- "$TOUCH_FILE"; then
    echo "error: $TOUCH_FILE has uncommitted changes; commit or stash before running benchmarks" >&2
    exit 1
fi

BACKUP_FILE=$(mktemp "$BENCH_DIR/orig-touch.XXXXXX")
cp "$TOUCH_FILE" "$BACKUP_FILE"
TOUCH_MODIFIED=0

restore_touch_file() {
    if [ "$TOUCH_MODIFIED" -eq 1 ] && [ -f "$BACKUP_FILE" ]; then
        cp "$BACKUP_FILE" "$TOUCH_FILE"
        TOUCH_MODIFIED=0
    fi
    rm -f "$BACKUP_FILE"
}
trap restore_touch_file EXIT INT TERM

echo "=== Environnement ==="
echo "Worktree : $ROOT"
echo "Commit   : $(git rev-parse --short HEAD) ($(git rev-parse HEAD))"
echo "macOS    : $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "CPU      : $(sysctl -n machdep.cpu.brand_string) ($(sysctl -n hw.ncpu) threads)"
echo "RAM      : $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 )) Gio"
echo "Swift    : $(swift --version 2>&1 | head -n 1)"
echo "Xcode    : $(xcodebuild -version 2>&1 | tr '\n' ' ')"
echo ""

# 1. Cold build
if [ "$SKIP_COLD" -eq 0 ]; then
    echo "=== 1/4 Build à froid (Tools/Build/build.sh mac) ==="
    if [ "$KEEP_DOWNLOADS" -eq 1 ]; then
        rm -rf .build .build-x86_64 .build-work/FFmpeg .build-work/mac .build-work/icons .build-work/plugins .build-work/benchmarks Build Plug-ins/*/bin Plug-ins/yt-dlp/vendor
    else
        rm -rf .build .build-x86_64 .build-work Build Plug-ins/*/bin Plug-ins/yt-dlp/vendor Tools/FFmpeg/.cache
    fi
    mkdir -p "$BENCH_DIR"
    cp "$TOUCH_FILE" "$BACKUP_FILE"
    python3 Tools/Benchmarks/bench.py time-build \
        --log "$BENCH_DIR/build-cold.log" \
        --json "$BENCH_DIR/build-cold.json" \
        -- Tools/Build/build.sh mac
    echo ""
else
    echo "=== 1/4 Build à froid ignoré (--skip-cold) ==="
    [ -d "$ROOT/Build/iPod Pro Max/Applications/macOS/iPod Pro Max.app" ] || {
        echo "error: --skip-cold used but Build/ has no Mac app yet" >&2
        exit 1
    }
fi

# 2. Incremental build after a small source modification
echo "=== 2/4 Build après une petite modification ($TOUCH_FILE) ==="
STAMP=$(date +%s)
TOUCH_MODIFIED=1
printf '\nprivate let _ippmBenchmarkIncrementalMarker = "%s"\n' "$STAMP" >> "$TOUCH_FILE"

python3 Tools/Benchmarks/bench.py time-build \
    --log "$BENCH_DIR/build-incremental.log" \
    --json "$BENCH_DIR/build-incremental.json" \
    -- Tools/Build/build.sh mac

# Restore source file immediately and rebuild once so Build/ matches pristine HEAD.
restore_touch_file
if ! git diff --quiet -- "$TOUCH_FILE"; then
    echo "error: failed to restore $TOUCH_FILE cleanly" >&2
    exit 1
fi

echo ""
echo "=== 2b/4 Build après remise à l'état initial ==="
python3 Tools/Benchmarks/bench.py time-build \
    --log "$BENCH_DIR/build-restore.log" \
    --json "$BENCH_DIR/build-restore.json" \
    -- Tools/Build/build.sh mac
echo ""

# 3. Size by component
echo "=== 3/4 Taille de l'app Mac par composant ==="
python3 Tools/Benchmarks/bench.py sizes \
    --build-root "$ROOT/Build" \
    --json "$BENCH_DIR/sizes.json"
echo ""

# 4. Startup time
echo "=== 4/4 Temps de démarrage ==="
PROBE_BIN="$BENCH_DIR/launch-probe"
swiftc -O Tools/Benchmarks/launch_probe.swift -o "$PROBE_BIN"

APP_EXE="$ROOT/Build/iPod Pro Max/Applications/macOS/iPod Pro Max.app/Contents/MacOS/iPodProMaxApp"
if [ ! -x "$APP_EXE" ]; then
    echo "error: Mac app executable not found: $APP_EXE" >&2
    exit 1
fi

"$PROBE_BIN" "$APP_EXE" "$ROOT/Build" --runs "$LAUNCH_RUNS" > "$BENCH_DIR/launch-normal.json"
python3 Tools/Benchmarks/bench.py summarize-launch --json "$BENCH_DIR/launch-normal.json"

"$PROBE_BIN" "$APP_EXE" "$ROOT/Build" --no-launch-panel --runs "$LAUNCH_RUNS" > "$BENCH_DIR/launch-nopanel.json"
python3 Tools/Benchmarks/bench.py summarize-launch --json "$BENCH_DIR/launch-nopanel.json"

python3 - "$BENCH_DIR" "$JSON_OUT" <<'PY'
import json
import sys
from pathlib import Path

bench_dir = Path(sys.argv[1])
out_arg = sys.argv[2]

combined = {}
for key, fname in [
    ("build_cold", "build-cold.json"),
    ("build_incremental", "build-incremental.json"),
    ("build_restore", "build-restore.json"),
    ("sizes", "sizes.json"),
    ("launch_normal", "launch-normal.json"),
    ("launch_no_panel", "launch-nopanel.json"),
]:
    p = bench_dir / fname
    if p.exists():
        combined[key] = json.loads(p.read_text(encoding="utf-8"))

summary_path = bench_dir / "summary.json"
summary_path.write_text(json.dumps(combined, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
if out_arg:
    Path(out_arg).parent.mkdir(parents=True, exist_ok=True)
    Path(out_arg).write_text(json.dumps(combined, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"\nOK: résultats enregistrés dans {summary_path}")
PY

echo ""
echo "Vérification sources : git diff --quiet -> $(git diff --quiet && echo 'propre' || echo 'MODIFIÉ !')"
