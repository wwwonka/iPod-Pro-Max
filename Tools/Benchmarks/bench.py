#!/usr/bin/env python3
import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path


def fmt_bytes(n: int) -> str:
    if n < 1024:
        return f"{n} o"
    if n < 1024 * 1024:
        return f"{n / 1024:.1f} Kio ({n:,} o)".replace(",", " ")
    return f"{n / (1024 * 1024):.2f} Mio ({n / 1_000_000:.2f} Mo, {n:,} o)".replace(",", " ")


def lipo_slices(path: Path) -> dict[str, int]:
    if not path.is_file():
        return {}
    try:
        proc = subprocess.run(
            ["lipo", "-detailed_info", str(path)],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return {}
    if proc.returncode != 0:
        return {}
    slices: dict[str, int] = {}
    current_arch = None
    for line in proc.stdout.splitlines():
        m_arch = re.match(r"^architecture\s+(\S+)", line.strip())
        if m_arch:
            current_arch = m_arch.group(1)
            continue
        m_size = re.match(r"^size\s+(\d+)", line.strip())
        if m_size and current_arch:
            slices[current_arch] = int(m_size.group(1))
            current_arch = None
    return slices


def dir_stats(path: Path) -> tuple[int, int]:
    """Return (total_bytes, file_count) for regular files under path (or path itself)."""
    if path.is_symlink():
        return 0, 0
    if path.is_file():
        return path.lstat().st_size, 1
    if not path.is_dir():
        return 0, 0
    total = 0
    count = 0
    for root, dirs, files in os.walk(path, followlinks=False):
        dirs[:] = [d for d in dirs if not (Path(root) / d).is_symlink()]
        for name in files:
            fp = Path(root) / name
            if fp.is_symlink():
                continue
            try:
                st = fp.lstat()
            except OSError:
                continue
            total += st.st_size
            count += 1
    return total, count


def du_kib(path: Path) -> int | None:
    if not path.exists():
        return None
    proc = subprocess.run(["du", "-sk", str(path)], capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        return None
    parts = proc.stdout.strip().split()
    return int(parts[0]) if parts and parts[0].isdigit() else None


def cmd_time_build(args: argparse.Namespace) -> int:
    cmd = args.command
    if cmd and cmd[0] == "--":
        cmd = cmd[1:]
    if not cmd:
        print("No command provided", file=sys.stderr)
        return 2

    log_path = Path(args.log)
    log_path.parent.mkdir(parents=True, exist_ok=True)

    t0 = time.monotonic()
    milestones: dict[str, float] = {}
    arm64_done = False
    x86_done = False

    with log_path.open("w", encoding="utf-8") as lf:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            errors="replace",
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            elapsed = time.monotonic() - t0
            sys.stdout.write(line)
            sys.stdout.flush()
            lf.write(f"[{elapsed:7.2f}s] {line}")
            lf.flush()

            stripped = line.strip()
            if "ytdlp_vendor_done" not in milestones and "OK: yt-dlp + deno for macOS" in stripped:
                milestones["ytdlp_vendor_done"] = elapsed
            if "icons_done" not in milestones and "make-icons:" in stripped:
                milestones["icons_done"] = elapsed
            if "mac_start" not in milestones and stripped.startswith("[mac]"):
                milestones["mac_start"] = elapsed
            if "swift_build_start" not in milestones and ("Building for production..." in stripped or "[mac arm64]" in stripped or "[mac x86_64]" in stripped):
                milestones["swift_build_start"] = elapsed
            if "[mac arm64] Build complete!" in stripped:
                arm64_done = True
            if "[mac x86_64] Build complete!" in stripped:
                x86_done = True
            if "swift_compile_done" not in milestones and arm64_done and x86_done:
                milestones["swift_compile_done"] = elapsed
            if "ffmpeg_done" not in milestones and "[mac] OK:" in stripped and "/FFmpeg/" in stripped:
                milestones["ffmpeg_done"] = elapsed
            if "mac_bundle_done" not in milestones and "[mac] OK:" in stripped and "iPod Pro Max.app" in stripped:
                milestones["mac_bundle_done"] = elapsed
            if "assemble_done" not in milestones and stripped.startswith("OK:") and stripped.endswith("/Build"):
                milestones["assemble_done"] = elapsed

        rc = proc.wait()

    total_s = time.monotonic() - t0
    result = {
        "command": cmd,
        "exit_code": rc,
        "total_seconds": round(total_s, 3),
        "milestones_seconds": {k: round(v, 3) for k, v in milestones.items()},
        "log_file": str(log_path),
    }
    if args.json:
        out = Path(args.json)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print(f"\n[bench] build exit={rc}, total={total_s:.2f}s")
    return rc


def cmd_sizes(args: argparse.Namespace) -> int:
    build_root = Path(args.build_root)
    ippm_root = build_root / "iPod Pro Max"
    app_dir = ippm_root / "Applications/macOS/iPod Pro Max.app"
    if not app_dir.is_dir():
        print(f"App bundle not found: {app_dir}", file=sys.stderr)
        return 1

    contents = app_dir / "Contents"
    known_components = [
        ("iPodProMaxApp (binaire principal)", contents / "MacOS/iPodProMaxApp", True),
        ("ffmpeg (embarqué)", contents / "MacOS/ffmpeg", True),
        ("libswift_Concurrency.dylib", contents / "MacOS/libswift_Concurrency.dylib", True),
        ("FAT32LabelHelper", contents / "MacOS/FAT32LabelHelper", True),
        ("AppIcon.icns", contents / "Resources/AppIcon.icns", False),
        ("DeviceIcons (ressources)", contents / "Resources/DeviceIcons", False),
        ("LaunchDaemons (plist helper)", contents / "Library/LaunchDaemons", False),
        ("Info.plist", contents / "Info.plist", False),
        ("_CodeSignature", contents / "_CodeSignature", False),
    ]

    app_total_bytes, app_total_files = dir_stats(app_dir)
    app_du_kib = du_kib(app_dir)

    accounted_bytes = 0
    app_components = []
    for label, path, check_lipo in known_components:
        b, c = dir_stats(path)
        accounted_bytes += b
        entry = {
            "name": label,
            "path": str(path.relative_to(app_dir)),
            "bytes": b,
            "files": c,
            "percent": round((b / app_total_bytes * 100.0), 2) if app_total_bytes else 0.0,
        }
        if check_lipo and path.is_file():
            slices = lipo_slices(path)
            if slices:
                entry["slices"] = slices
        app_components.append(entry)

    other_bytes = max(0, app_total_bytes - accounted_bytes)
    if other_bytes > 0:
        app_components.append({
            "name": "Autres fichiers du bundle",
            "path": "(reste)",
            "bytes": other_bytes,
            "files": 0,
            "percent": round((other_bytes / app_total_bytes * 100.0), 2) if app_total_bytes else 0.0,
        })

    # Companion deliverables in Build/iPod Pro Max/
    cli_dir = ippm_root / "Command Line/macOS"
    cli_total, cli_files = dir_stats(cli_dir)
    cli_items = []
    if cli_dir.is_dir():
        for child in sorted(cli_dir.iterdir()):
            cb, cf = dir_stats(child)
            item = {"name": child.name, "bytes": cb, "files": cf}
            slices = lipo_slices(child)
            if slices:
                item["slices"] = slices
            cli_items.append(item)

    plugins_dir = ippm_root / "Plug-ins"
    plugins_total, plugins_files = dir_stats(plugins_dir)
    plugin_items = []
    if plugins_dir.is_dir():
        for pdir in sorted(plugins_dir.iterdir()):
            if not pdir.is_dir():
                continue
            pb, pf = dir_stats(pdir)
            vendor_b, vendor_f = dir_stats(pdir / "vendor")
            bin_b, bin_f = dir_stats(pdir / "bin")
            entry = {
                "name": pdir.name,
                "bytes": pb,
                "files": pf,
                "bin_bytes": bin_b,
                "vendor_bytes": vendor_b,
                "assets_bytes": max(0, pb - bin_b - vendor_b),
                "vendor_items": [],
            }
            if (pdir / "vendor").is_dir():
                for vp in sorted((pdir / "vendor").rglob("*")):
                    if vp.is_file() and not vp.is_symlink():
                        v_entry = {
                            "path": str(vp.relative_to(pdir)),
                            "bytes": vp.lstat().st_size,
                        }
                        vs = lipo_slices(vp)
                        if vs:
                            v_entry["slices"] = vs
                        entry["vendor_items"].append(v_entry)
            plugin_items.append(entry)

    result = {
        "app_bundle": {
            "path": str(app_dir),
            "total_bytes": app_total_bytes,
            "total_files": app_total_files,
            "disk_kib": app_du_kib,
            "components": app_components,
        },
        "cli_macos": {
            "total_bytes": cli_total,
            "total_files": cli_files,
            "items": cli_items,
        },
        "plugins": {
            "total_bytes": plugins_total,
            "total_files": plugins_files,
            "items": plugin_items,
        },
    }

    if args.json:
        out = Path(args.json)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print("\n=== Taille de iPod Pro Max.app ===")
    print(f"Total bundle : {fmt_bytes(app_total_bytes)} ({app_total_files} fichiers)" + (f" [du: {app_du_kib} Kio]" if app_du_kib else ""))
    for comp in app_components:
        line = f"  - {comp['name']}: {fmt_bytes(comp['bytes'])} ({comp['percent']:.1f}%)"
        if "slices" in comp:
            sl = ", ".join(f"{k}: {fmt_bytes(v)}" for k, v in comp["slices"].items())
            line += f" [{sl}]"
        print(line)

    print(f"\n=== CLI macOS (Build/iPod Pro Max/Command Line/macOS) : {fmt_bytes(cli_total)} ===")
    for it in cli_items:
        print(f"  - {it['name']}: {fmt_bytes(it['bytes'])}")

    print(f"\n=== Plug-ins (Build/iPod Pro Max/Plug-ins) : {fmt_bytes(plugins_total)} ===")
    for p in plugin_items:
        print(f"  - {p['name']}: {fmt_bytes(p['bytes'])} (bin: {fmt_bytes(p['bin_bytes'])}, vendor: {fmt_bytes(p['vendor_bytes'])})")

    return 0


def median(values: list[float]) -> float | None:
    if not values:
        return None
    s = sorted(values)
    mid = len(s) // 2
    if len(s) % 2 == 1:
        return s[mid]
    return (s[mid - 1] + s[mid]) / 2.0


def cmd_summarize_launch(args: argparse.Namespace) -> int:
    data = json.loads(Path(args.json).read_text(encoding="utf-8"))
    runs = data.get("runs", [])
    print(f"\n=== Démarrage ({data.get('mode')}) : {len(runs)} essai(s) ===")
    for r in runs:
        print(
            f"  Run {r['runIndex']}: firstWin={r.get('firstWindowAnyMs')}ms, "
            f"visible={r.get('firstWindowVisibleMs')}ms, "
            f"growStart={r.get('growStartMs')}ms, "
            f"fullWin={r.get('fullWindowMs')}ms ({r.get('finalWidth')}x{r.get('finalHeight')}), "
            f"ipodsLog={r.get('ipodsLogMs')}ms, "
            f"finishedLaunching={r.get('finishedLaunchingMs')}ms, "
            f"earlyExit={r.get('exitEarly')}, timedOut={r.get('timedOut')}"
        )

    valid = [r for r in runs if not r.get("exitEarly") and not r.get("timedOut")]
    if valid:
        for key, label in [
            ("firstWindowVisibleMs", "1re fenêtre visible"),
            ("ipodsLogMs", "Détection iPod initiale"),
            ("growStartMs", "Début d'agrandissement"),
            ("fullWindowMs", "Fenêtre complète"),
        ]:
            vals = [r[key] for r in valid if r.get(key) is not None]
            if vals:
                med = median(vals)
                print(f"  -> {label}: min={min(vals):.1f} ms | médiane={med:.1f} ms | max={max(vals):.1f} ms (1er={vals[0]:.1f} ms)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Benchmark helpers for iPod Pro Max (macOS).")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_tb = sub.add_parser("time-build")
    p_tb.add_argument("--log", required=True)
    p_tb.add_argument("--json")
    p_tb.add_argument("command", nargs=argparse.REMAINDER)

    p_sz = sub.add_parser("sizes")
    p_sz.add_argument("--build-root", required=True)
    p_sz.add_argument("--json")

    p_sl = sub.add_parser("summarize-launch")
    p_sl.add_argument("--json", required=True)

    args = parser.parse_args()
    if args.cmd == "time-build":
        return cmd_time_build(args)
    if args.cmd == "sizes":
        return cmd_sizes(args)
    if args.cmd == "summarize-launch":
        return cmd_summarize_launch(args)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
