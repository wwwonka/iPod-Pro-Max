# Template Plug-in

ID: `template`
Roles: `playlistSource`, `resolver`

Smallest complete plug-in for iPod Pro Max. It runs offline against a bundled sample catalog (no network, no account) and demonstrates `PluginMain`, `PlaylistSource`, `Resolver`, `PluginConfigurable`, cancellation, errors, `badge.svg`, and `Tests/fixtures.json`.

`Plugins/Template/` is excluded from app builds (`Tools/Build/`) so it never ships with iPod Pro Max. Copy it to start a new plug-in.

## 1. Copy

```sh
cp -R Plugins/Template Plugins/MyService
```

(Alternatively, `swift run ipodpromax plugin new MyService --role playlistSource` generates a fresh skeleton from `PluginCLI`.)

## 2. Rename

1. **`Plugins/MyService/plugin.json`**:
   - Set `"id"` to a unique `[a-z0-9-]+` identifier (for example `"my-service"`). Installed folders must match this ID.
   - Update `"name"`, `"description"`, `"serviceName"`, `"urlPatterns"`, `"settings"`, and all five `"executable"` paths (`bin/<platform>/<id>-plugin`).
   - Add `"requiresConsent"` (`"scraping"` or `"p2p"`) and `"account"` if the service needs consent or sign-in.
   - To use an account another plug-in signs in to, add `"borrowsAccount": { "id": "google", "setting": "useAccount" }` and a `bool` setting with that key, off by default. While it is on, `settings["account"]` holds the session.
2. **Source folder and types**:
   - Rename `Plugins/MyService/Sources/TemplatePlugin/` to `Plugins/MyService/Sources/MyServicePlugin/`.
   - Rename `TemplateHandler` and update `pluginID` / `version` in `main.swift`.
   - Import only `Foundation` and `PluginKit` (plus `PluginKit.SHA256` / `PluginSHA1`), never write logs to `stdout`, and keep `Task.checkCancellation()` in long operations.
3. **`badge.svg`**:
   - Replace with a monochrome SVG having a square `viewBox` (`0 0 N N`) and a single `<path>` using only `M`, `L`, `C`, `Z` commands.
4. **`Tests/fixtures.json`**:
   - Provide sample inputs (and `offlineResponse` entries when `--offline` avoids network calls) for each declared role.
5. **Root `Package.swift`** (if the plug-in lives in this repository):
   - Add an `.executable(name: "MyServicePlugin", targets: ["MyServicePlugin"])` product and `.executableTarget(name: "MyServicePlugin", dependencies: ["PluginKit"], path: "Plugins/MyService/Sources/MyServicePlugin")`.
   - Add `"MyServicePlugin"` to `PluginKitTests` dependencies and unit/conformance tests in `Tests/PluginKitTests/MyServicePluginTests.swift`.

## 3. Choose roles

In `plugin.json` (`"roles"`) and `PluginMain.run(roles:)` (`TemplateHandler`), keep only the protocols your plug-in provides:

| Manifest role | Swift protocol | Purpose |
|---|---|---|
| `playlistSource` | `PlaylistSource` | Fetch `Playlist` + `[TrackRef]` from a URL (optionally `PlaylistReorderable`, `PlaylistEditable`, `PlaylistBrowsable`) |
| `resolver` | `Resolver` | Search downloadable `Candidate`s for a `TrackRef` and `QualityPolicy` |
| `downloader` | `Downloader` | Download a `Candidate` produced by the same plug-in into `destinationDir` |
| `share` | `ShareProvider` | Serve an index of shared files (`share/setIndex`, `share/stop`) |
| `metadataProvider` | `MetadataLookupProvider` | Search track and album metadata (`metadata/search`) |
| `lyricsProvider` | `LyricsLookupProvider` | Fetch plain or LRC lyrics (`lyrics/fetch`) |

Optional capability protocols on the same handler: `PluginConfigurable` (`initialize`, `settingsChanged`), `PluginAccountHandling` (`login`, `logout`, `status`), `PluginActionHandling` (`performAction(key:)`).

## 4. Build

```sh
swift build --product MyServicePlugin
mkdir -p Plugins/MyService/bin/macos
cp .build/debug/MyServicePlugin Plugins/MyService/bin/macos/my-service-plugin
```

Shipped plug-ins left under `Plugins/` (except `Plugins/Template/`) are built and bundled into `Build/iPod Pro Max/Plug-ins/` automatically by `Tools/Build/build.sh` and `Tools/Build/assemble-ipod.sh`.

## 5. Run the conformance check

`PluginCLI` (`ipodpromax plugin test`) runs 8 checks in order: manifest validation, executable presence, `initialize` (< 10 s), declared role calls against `Tests/fixtures.json`, `$/cancelRequest` (< 2 s), `badge.svg` parsing, clean `shutdown` (exit 0), and exit on `stdin` EOF.

```sh
swift run ipodpromax plugin test Plugins/MyService --offline
```

To verify the template itself without modifying it:

```sh
swift build --product TemplatePlugin
mkdir -p Plugins/Template/bin/macos
cp .build/debug/TemplatePlugin Plugins/Template/bin/macos/template-plugin
swift run ipodpromax plugin test Plugins/Template --offline
```

## 6. Package as `.ippmplugin`

```sh
swift run ipodpromax plugin pack Plugins/MyService
```

Creates `MyService-1.0.0.ippmplugin` (a ZIP archive containing `plugin.json`, `bin/`, `SHA256SUMS`, and optional `vendor/`, `badge.svg`, `LICENSE`, `README.md`).

## 7. Install

Install into the connected iPod (pass `--ipod <path>` to target a specific mount point, or omit when `Build/` is present):

```sh
swift run ipodpromax plugin install MyService-1.0.0.ippmplugin
```

During development you can also enable **Developer Mode** in Settings → Plug-ins and click **Load Unpacked…** on `Plugins/MyService/` without packing it.
