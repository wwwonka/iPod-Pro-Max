// swift-tools-version:6.0

// iPod Pro Max: SwiftCrossUI application, portable libraries and command-line tool.
// See Docs/Architecture/Modules.md.
//
//   LibraryKit  the library (songs, playlists, shows), what to sync and the settings, saved safely on the iPod.
//   iPodKit     iTunesDB, ArtworkDB, PhotoDB, Play Counts, hash58, the sync engine. Foundation only.
//   MediaKit    tags, artwork decoding, transcoding: AVFoundation/ImageIO on macOS, pure Swift + ffmpeg elsewhere.
//   DeviceKit   finds, watches, identifies and ejects iPods (one implementation per OS).
//   PlaybackKit     plays a track on each OS: native engine, queue, clock, sound analysis.
//   PluginKit       runs the plug-ins (separate programs) and speaks their protocol.
//   MetadataKit     finds a song's missing information (lyrics, tags, covers) and says what it found.
//   SubscriptionKit follows an online playlist: compares, chooses, downloads, files.
//   ipodpromax  command-line tool: list, info, sync <folder>, eject, watch.
//
// Folder layout: Docs/Décisions/0015-Architecture cible.md.

import PackageDescription

/// The files of `Sources/UI/MacTheme` in the tested `MacTheme` module: plain numbers, no UI framework.
let macTheme = [
    "TrackTableGeometry.swift",
    "ScrollerTrackStyle.swift",
    "AlbumArtworkStyle.swift",
    "AlbumGridStyle.swift",
    "AlbumPageHeaderLayout.swift",
    "AlbumPageStyle.swift",
    "AlbumTileLayout.swift",
    "ArtistLayoutMetrics.swift",
    "ArtworkGeometry.swift",
    "CompactHeaderStyle.swift",
    "DownloadGlyphStyle.swift",
    "GridSection.swift",
    "MediaRailStyle.swift",
    "MetadataEditorStyle.swift",
    "PageControlStyle.swift",
    "PlayerLCDLayout.swift",
    "PlayerLCDStyle.swift",
    "PlayerQueueStyle.swift",
    "RevealMotion.swift",
    "SearchFieldStyle.swift",
    "SectionControlsLayout.swift",
    "SectionControlsStyle.swift",
    "SidebarOutlineStyle.swift",
    "SidebarSwipeStyle.swift",
    "SymbolDrawingStyle.swift",
    "TransportSymbolStyle.swift",
    "ViewTransitionTiming.swift",
    "WindowChromeMetrics.swift",
]

let package = Package(
    name: "iPodProMax",
    platforms: [.macOS("10.15.4")],
    products: [
        .executable(name: "iPodProMaxApp", targets: ["iPodProMaxApp"]),
        .library(name: "LibraryKit", targets: ["LibraryKit"]),
        .library(name: "iPodKit", targets: ["iPodKit"]),
        .library(name: "PluginKit", targets: ["PluginKit"]),
        .library(name: "MediaKit", targets: ["MediaKit"]),
        .library(name: "PlaybackKit", targets: ["PlaybackKit"]),
        .library(name: "MetadataKit", targets: ["MetadataKit"]),
        .library(name: "SubscriptionKit", targets: ["SubscriptionKit"]),
        .library(name: "DeviceKit", targets: ["DeviceKit"]),
        .executable(name: "ipodpromax", targets: ["ipodpromax"]),
        .executable(name: "FAT32LabelHelper", targets: ["FAT32LabelHelper"]),
        .executable(name: "SpotifyPlugin", targets: ["SpotifyPlugin"]),
        .executable(name: "YouTubeMusicPlugin", targets: ["YouTubeMusicPlugin"]),
        .executable(name: "SoulseekPlugin", targets: ["SoulseekPlugin"]),
        .executable(name: "YtDlpPlugin", targets: ["YtDlpPlugin"]),
        .executable(name: "TemplatePlugin", targets: ["TemplatePlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/moreSwift/swift-cross-ui", exact: "0.10.0"),
        // JPEG/PNG/WebP decoding and JPEG encoding off macOS (ImageIO does it on the Mac).
        .package(url: "https://github.com/stackotter/swift-image-formats", from: "0.5.0"),
    ],
    targets: [
        // The entry point: the app's windows and its menu.
        .executableTarget(name: "iPodProMaxApp", dependencies: [
            "AppUI", .product(name: "SwiftCrossUI", package: "swift-cross-ui"), .product(name: "DefaultBackend", package: "swift-cross-ui"),
        ], path: "Sources/App"),
        // What the app looks like, and how each OS draws it.
        .target(
            name: "AppUI",
            dependencies: [
                "AppLogic", "MacTheme",
                "LibraryKit", "iPodKit", "DeviceKit", "MediaKit", "PlaybackKit", "PluginKit", "MetadataKit", "SubscriptionKit",
                .product(name: "SwiftCrossUI", package: "swift-cross-ui"),
                .product(name: "DefaultBackend", package: "swift-cross-ui"),
            ],
            path: "Sources",
            exclude: [
                "App", "Kits", "CLI", "Logic",
                "Platforms/Mac/CMacAuth", "Platforms/Windows/CWinDevices",
                "Platforms/Linux/CGStreamerPlayback", "Platforms/Linux/GStreamer",
            ] + macTheme.map { "UI/MacTheme/" + $0 },
            sources: ["UI", "Platforms"],
            // The built-in checks (Sources/UI/Checks) never ship. To measure an optimized build:
            // swift build -c release -Xswiftc -DAPP_CHECKS
            swiftSettings: [.define("APP_CHECKS", .when(configuration: .debug))]
        ),
        // What the app knows and decides, without any UI framework: the compiler keeps it that way.
        .target(
            name: "AppLogic",
            dependencies: [
                "LibraryKit", "iPodKit", "DeviceKit", "MediaKit", "PlaybackKit", "PluginKit", "MetadataKit", "SubscriptionKit",
            ],
            path: "Sources/Logic"
        ),
        .target(name: "MacTheme", path: "Sources/UI/MacTheme",
                exclude: ["TrackColumnStyle.swift", "MacColor.swift", "SidebarMetrics.swift", "SymbolInteractionMac.swift"],
                sources: macTheme),
        .target(name: "PlaybackKit", dependencies: [
            "MediaKit",
            .target(name: "CGStreamerPlayback", condition: .when(platforms: [.linux])),
        ], path: "Sources/Kits/PlaybackKit"),
        .systemLibrary(name: "GStreamer", path: "Sources/Platforms/Linux/GStreamer", pkgConfig: "gstreamer-1.0", providers: [.apt(["libgstreamer1.0-dev"])]),
        .target(name: "CGStreamerPlayback", dependencies: ["GStreamer"], path: "Sources/Platforms/Linux/CGStreamerPlayback"),
        // Every asset lives in Resources/; this target only bundles the ones read at run time.
        .target(name: "AppAssets", path: "Resources",
                exclude: ["AppIcon.appiconset", "AppIcon-Dark.icns", "Symbols", "iPod Root Template"],
                sources: ["AppAssets.swift"], resources: [.copy("DeviceIcons")]),
        .target(name: "LibraryKit", path: "Sources/Kits/LibraryKit"),
        .target(name: "iPodKit", dependencies: ["LibraryKit", "AppAssets"], path: "Sources/Kits/iPodKit"),
        // SHA-256 in plain Swift, the same on the three OSes: file identities and plug-in packages.
        .target(name: "Hashing", path: "Sources/Kits/Hashing"),
        .target(name: "PluginKit", dependencies: ["Hashing"], path: "Sources/Kits/PluginKit"),
        .target(
            name: "MediaKit",
            dependencies: [
                "LibraryKit", "iPodKit",
                "Hashing",
                .product(name: "ImageFormats", package: "swift-image-formats",
                         condition: .when(platforms: [.linux, .windows])),
            ],
            path: "Sources/Kits/MediaKit"
        ),
        .target(
            name: "MetadataKit",
            dependencies: ["LibraryKit", "iPodKit", "MediaKit", "PluginKit"],
            path: "Sources/Kits/MetadataKit"
        ),
        .target(
            name: "SubscriptionKit",
            dependencies: ["LibraryKit", "iPodKit", "MediaKit", "PluginKit", "MetadataKit"],
            path: "Sources/Kits/SubscriptionKit"
        ),
        // Plug and Play (cfgmgr32) helpers in C for DeviceKit on Windows. Empty elsewhere.
        .target(name: "CWinDevices", path: "Sources/Platforms/Windows/CWinDevices"),
        // Native macOS AuthorizationExecuteWithPrivileges bridge for DeviceKit. Empty elsewhere.
        .target(name: "CMacAuth", path: "Sources/Platforms/Mac/CMacAuth", linkerSettings: [
            .linkedFramework("Security", .when(platforms: [.macOS])),
        ]),
        .target(
            name: "DeviceKit",
            dependencies: [
                "LibraryKit", "iPodKit",
                .target(name: "CWinDevices", condition: .when(platforms: [.windows])),
                .target(name: "CMacAuth", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/Kits/DeviceKit",
            exclude: ["FAT32LabelHelper"],
            linkerSettings: [
                .linkedFramework("DiskArbitration", .when(platforms: [.macOS])),
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("LocalAuthentication", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS])),
                .linkedFramework("ServiceManagement", .when(platforms: [.macOS])),
                .linkedLibrary("cfgmgr32", .when(platforms: [.windows])),
                // SwiftCrossUI lays views out recursively on the main thread: Windows gives it 1 MB
                // of stack (macOS and Linux 8 MB), which the iPod page overflows.
                .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows])),
            ]
        ),
        .executableTarget(name: "ipodpromax", dependencies: ["AppLogic", "LibraryKit", "iPodKit", "PluginKit", "MediaKit", "DeviceKit"], path: "Sources/CLI"),
        // Times the import of a music folder. Never ships.
        .executableTarget(name: "ImportBench", dependencies: ["AppLogic", "iPodKit"], path: "Tools/Benchmarks/ImportBench"),
        .executableTarget(name: "FAT32LabelHelper", dependencies: ["DeviceKit"], path: "Sources/Kits/DeviceKit/FAT32LabelHelper"),
        .target(name: "CSockets", path: "Plugins/Soulseek/Libraries/CSockets", linkerSettings: [
            .linkedLibrary("ws2_32", .when(platforms: [.windows])),
        ]),
        .target(name: "CZlib", path: "Plugins/Soulseek/Libraries/CZlib"),
        .executableTarget(
            name: "SpotifyPlugin",
            dependencies: ["PluginKit"],
            path: "Plugins/Spotify/Sources/SpotifyPlugin"
        ),
        .executableTarget(
            name: "YouTubeMusicPlugin",
            dependencies: ["PluginKit"],
            path: "Plugins/YouTubeMusic/Sources/YouTubeMusicPlugin"
        ),
        .executableTarget(
            name: "SoulseekPlugin",
            dependencies: ["PluginKit", "CSockets", "CZlib"],
            path: "Plugins/Soulseek/Sources/SoulseekPlugin"
        ),
        .executableTarget(
            name: "YtDlpPlugin",
            dependencies: ["PluginKit"],
            path: "Plugins/yt-dlp/Sources/YtDlpPlugin"
        ),
        // The plug-in to copy to write a new one. Never ships.
        .executableTarget(
            name: "TemplatePlugin",
            dependencies: ["PluginKit"],
            path: "Plugins/Template/Sources/TemplatePlugin"
        ),
        .testTarget(name: "AppLogicTests", dependencies: ["AppLogic", "MediaKit", "PlaybackKit", "LibraryKit", "PluginKit", "iPodKit"], path: "Tests/LogicTests"),
        .testTarget(name: "MacSystemTests", dependencies: ["AppUI"], path: "Tests/MacSystemTests"),
        .testTarget(name: "MacThemeTests", dependencies: ["MacTheme"]),
        .testTarget(name: "LibraryKitTests", dependencies: ["LibraryKit"]),
        .testTarget(name: "iPodKitTests", dependencies: ["LibraryKit", "iPodKit"]),
        .testTarget(name: "DeviceKitTests", dependencies: ["DeviceKit"]),
        .testTarget(name: "HashingTests", dependencies: ["Hashing"]),
        .testTarget(name: "PluginKitTests", dependencies: ["PluginKit", "SpotifyPlugin", "YouTubeMusicPlugin", "SoulseekPlugin", "YtDlpPlugin", "TemplatePlugin"]),
        .testTarget(name: "PlaybackKitTests", dependencies: ["PlaybackKit", "MediaKit", "LibraryKit", "iPodKit"], path: "Tests/PlaybackKitTests"),
        .testTarget(name: "MediaKitTests", dependencies: ["MediaKit", "LibraryKit", "iPodKit", "Hashing"]),
        .testTarget(name: "MetadataKitTests", dependencies: ["MetadataKit", "MediaKit", "PluginKit", "LibraryKit", "iPodKit"], path: "Tests/MetadataKitTests"),
        .testTarget(name: "SubscriptionKitTests", dependencies: ["SubscriptionKit", "MediaKit", "PluginKit", "LibraryKit", "iPodKit"]),
    ],
    // Same language mode as the Xcode app; strict concurrency comes with the AppModel work (phase 3).
    swiftLanguageModes: [.v5]
)
