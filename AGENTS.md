# iPod Pro Max — working notes

See README.md for what the app does, the repo layout and how it's built.

## Platform strategy (since 2026-11-26, until the owner says otherwise)

- **macOS only for now.** Every change is made, built (`Tools/Build/build.sh mac --run`) and checked on macOS only. Do not touch, build or test the Windows (WinUI) or Linux (GTK) sides; don't run the full three-OS build. The goal is a Mac user experience worthy of V1 first, then a port to Windows and Linux.
- **Cross-platform is still the goal, so design for the port.** Put logic, state and text in shared code (`Sources/`, platform-neutral files in `Logic/` and `UI/`) and keep the `*Mac.swift` files a thin presentation layer. Avoid Mac-only shortcuts that would have to be rewritten three times; once V1 exists, a change should not require triple code.
- **User messages go on the player.** Progress, tips and status messages are shown through the player LCD (`PlayerActivityController`), not in banners or bars scattered across views.

## Target architecture

The owner’s decisions are recorded in [ADR 0015](Docs/Décisions/0015-Architecture%20cible.md). V1 is macOS only and includes complete sync. Build and test only macOS; Windows and Linux are future ports. The intended appearance is strictly identical across OSes, including windows, menus and dialogs: the app looks like a Mac app everywhere, using AppKit/Core Animation, WinUI and GTK 4 respectively for native rendering. SwiftCrossUI is a transitional dependency, not part of the long-term target.

Write decisions, state and text once in `Sources/Logic/`, visual values in `Sources/UI/MacTheme/`, and each part’s appearance once in `Sources/UI/`. `Sources/UI/Rendering/` defines the drawing contract; each `Sources/Platforms/<OS>/Rendering/` supplies native drawing and `System/` connects to the OS. Mac views may temporarily use AppKit directly in UI or the Mac platform as long as decisions and visual values belong in Logic and MacTheme. Kits remain independent shared capabilities. Use unique Swift module names and explicit `path:` entries; create directories only when they contain files.

The folder moves are done; the README describes the current layout and what is still in transition. For any further move, take one zone at a time with `git mv` and path updates only; keep behavior changes and Logic extractions in separate commits after the move. After each move run `swift build`, `swift test`, then `Tools/Build/build.sh mac --run` and verify the test library and simulated iPod in the main checkout’s `Build/`. Preserve that data, never delete `Build/`, and ensure Mac builds write only to their designated directories. Do not stop other app instances. All of `Sources/Logic/` is the `AppLogic` module: no UI framework, a small public interface, dependencies passed in instead of reaching for singletons, tests in `Tests/LogicTests/`. Controllers announce changes with `ChangeSignal`; what only the OS can do is connected in `startInterface()` (`Sources/Platforms/Startup.swift`). `Docs/` documents the app; the Journal lives outside this repository.

## Performance principles (always apply)

The app must stay **ultra-lightweight, ultra-responsive and ultra-snappy**, and must never drain the battery for nothing. These are requirements for every feature, not polish.

- **Use every core for heavy work.** Batch work over files or tracks (import, scan, tags, artwork, transcoding, sync prep) is parallel from the start, sized with `ProcessInfo.processInfo.activeProcessorCount`, never a hard-coded number. Use a `withTaskGroup` sliding window with one in-flight task per core (reference implementation: `LibraryStore.importFiles` in the old SwiftUI app, `git show 9461a18:Refs/SwiftUI/iPod\ Pro\ Max/Library/LibraryStore.swift`). Use fewer workers for disk-bound or already multi-threaded work (ffmpeg). Shared state between workers goes behind a lock (`OSAllocatedUnfairLock`) or an actor, never the main actor. Deduplicate expensive work (an album's tracks share one cover, re-encoded once per import).
- **Keep the main thread free.** The main actor only does UI and cheap bookkeeping; disk I/O, AVFoundation, image coding, hashing and large JSON encoding run off it. Batch updates to observed state (append results about every 500 ms, progress text at the same cadence), because each mutation re-renders and regroups views. Views cache derived data and recompute only when inputs change; no disk access per row per render.
- **Zero work when idle.** No timers, polling loops or periodic refreshes; react to events (IOKit/disk notifications, user actions, launch). Any unavoidable wait loop is short-lived and tied to one operation. Background work uses the lowest suitable QoS (`.utility`/`.background`; `.userInitiated` only when the user is waiting).
- **Measure, don't guess.** Benchmark hot paths before and after: `swift run -c release ImportBench <music folder> <new scratch folder>` times a full import into a throwaway library, opening it again and reading the folders again.

## How we track work
- **Tasks**: private GitHub Project "iPod Pro Max" (https://github.com/users/wwwonka/projects/5); cards are draft items with `Status` (Todo / In Progress / Done) and `Phase`. Manage with `gh project item-list|item-create|item-edit 5 --owner wwwonka`. New work gets a card first; set In Progress when starting, Done (with commit hashes in the body) when finished.
- **Decisions, architecture, measurements**: `Docs/` (Obsidian vault opened on `Docs/`, never the repo root). Don't duplicate task status there.
- **Conventions**: initial capitals for project folders; keep established module names and tool-managed hidden folders; no empty placeholder folders. The old SwiftUI app was removed from the repo; its last version is in commit `9461a18` (`Refs/SwiftUI/`).
- The final feature roadmap is not defined yet; discuss it with the owner before creating the next GitHub Project.

## Multi-agent team & workflows

- **Team roles & dispatch**: `.agents/team/README.md`
- **Workflows**: `.agents/workflows/README.md`
- **Session wrap-up**: `.agents/skills/wrap-up/SKILL.md` (run before finishing significant work)
