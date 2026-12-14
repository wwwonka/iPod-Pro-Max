# iPod Pro Max

A Mac app (Windows and Linux later) that manages a music library and syncs it to classic iPods. The Music section follows the Library side of Apple's Music app closely, offline only, without iTunes' old restrictions. The interface is in English only for now.

## Architecture

These names describe the target in [ADR 0015](Docs/Décisions/0015-Architecture%20cible.md); the current files are being moved there in stages.

**Kit**: A shared capability with a clear responsibility, such as iPod formats and sync, media, devices, or plug-ins. A Kit does one job, would work in another app, and hides much work behind a few commands. The Kits are LibraryKit, iPodKit, DeviceKit, MediaKit, MetadataKit, PlaybackKit, PluginKit and SubscriptionKit.

**Logic**: What the app knows and decides: state, rules, actions and text. It has no UI framework and its decisions are tested.

**AppLogic**: The tested Swift module that holds the part of Logic already separated from any UI framework. Files of Logic join it one decision at a time.

**Detail pane**: The answer to "what does this page show?": its songs, whether its table is live, and what it says when empty. Decided once in Logic; pages only draw it.

**UI**: What each part of the app looks like, written once and driven by Logic. It uses MacTheme for visual values and Rendering for drawing.

**MacTheme**: The shared visual values of the Mac appearance: colors, sizes, type, spacing, shapes and motion. Every platform applies our values.

**AppShell**: The app's surrounding interface: Rail, Toolbar and Sidebar. The Toolbar includes the LCD, transport controls and search.

**Pages**: Main content layouts such as ListPage, GridPage, BrowsePage, CollectionPage and DevicePage.

**Panels**: Interfaces for a focused task, such as Onboarding, Settings and MetadataEditor.

**Components**: Reusable interface parts such as artwork, empty states, column headers and buttons.

**Rendering**: The shared contract for drawing and interaction tools, implemented with native facilities by each platform. It is filled in progressively.

**Platforms**: The OS-specific implementations. Each supplies Rendering and System integration; the target is AppKit/Core Animation on Mac, WinUI on Windows and GTK 4 on Linux.

**Sections**: App areas grouped by domain in Logic. This architectural term is distinct from a song's **Section** below (Pop, Soundtrack or Classical).

**Installed**: The app runs from an installation on the host computer.

**Portable**: The app runs from the iPod, using its portable root and launcher. The OS and execution mode are separate choices.

## Music section

**Song**:
A single audio recording in the library. "Song", "track" and "morceau" all name the same thing and may be used interchangeably.

**Favorite**:
A mark the user puts on a **Song**, an **Album** or an **Artist** to single it out (playlists cannot be favorites). It is shown as a heart (the default) or a star, depending on the user's preference, next to the title: on hover to toggle it, and always once set.

**Favorites**:
The single collection of every **Favorite**, gathered from the app, the iPod (through the RepriseOS custom firmware) and the online **Service plug-ins**, when the user allows it. Removing a **Favorite** removes it everywhere in the app; whether that removal also reaches a service's own playlists is the user's choice. A service **Favorite** whose **Song** is not in the library is shown dimmed, and is downloaded only if the user turns that on.

**Album page**:
The page that opens from an **Album** in the grid: large cover, title, **Artist**, genres and year, Play and Shuffle, then the list of its **Songs**.

**View transition**:
The animation that accompanies every change of view (for example the cover of an **Album** growing into its **Album page**). Going back plays the same animation in reverse. Changing view without one is an exception, and Reduce Motion turns transitions into short fades.

**Sync selection**:
The **Songs**, **Albums** and **Artists** the user marked to be included in the next sync to one iPod, shown by a check mark. Each iPod has its own; a new iPod starts with everything selected, and new **Songs** join it automatically until the user picks a manual selection. An **Album** or **Artist** with only some **Songs** selected shows a partial mark.

**Album**:
A set of **Songs** released together, identified by its album artist and title.

**Artist**:
The performer credited on **Songs** and **Albums**.

**Sidebar entry**:
A view of the library listed in the sidebar (Recently Added, Artists, Albums, Songs, Genres, Composers, Compilations, Soundtracks, Classical, Favorites). The user chooses which ones are visible, as in Apple's "Edit Sidebar".

**Browse view**:
The shared view pattern of a list on one side (**Artists**, Genres, Composers, Soundtracks, Classical) and, on the other, the **Albums** of the chosen item. It is one pattern for the whole app: the Podcasts, Audiobooks, Videos and Photos sections reuse it, and a change to its interactions applies everywhere.

**Search**:
The field at the top of the sidebar that searches the library only, updating as the user types, with results grouped by **Artists**, **Albums**, **Songs** and playlists.

**Songs view**:
The **Sidebar entry** showing every **Song** as a table with sortable, hideable columns. Each row shows a small cover, an animated equalizer on the **Song** playing, and Play and **Favorite** buttons that appear on hover; rows are never highlighted until clicked.

**Recently Added**:
The **Sidebar entry** listing what entered the library, newest first: a list of **Songs** by default, switchable to a grid of **Albums**.

**Service plug-in**:
A plug-in that connects an online music service (for now Spotify and YouTube Music) to the library.

**Host**:
A computer the iPod is plugged into and that runs the app. The same iPod may meet many hosts on different platforms; its settings follow it unchanged.

**Section**:
Which of the three shelves a **Song** belongs to: **Pop**, **Soundtrack** or **Classical**. Every **Song** has exactly one, and Pop is the default — it means "neither of the other two", not a musical genre. A **Song**'s Section travels with its file, so it survives a copy and reads the same on every **Host**. It decides where the **Song** appears on the iPod, and which **Organized folder** holds its file. The user sets it in the Metadata Editor; no online lookup ever changes it. The Section is not a genre: a Classical **Song** may be tagged Baroque or Opera, a Soundtrack may be tagged Film Score.

**Classical menu**:
The iPod's own entry, added by the **iPod extension**, that lists the composers of the **Songs** in the Classical **Section**, then that composer's **Albums**, then their **Songs**. Composers are the only level above **Album**: a work is an **Album**. A **Song** outside the Classical Section never appears there, and no **Artist** of a Classical or Soundtrack **Song** appears in the iPod's Artists menu.

**iPod extension**:
The small program the project publishes for RepriseOS, the custom firmware, which adds the **Classical menu** to the iPod and keeps Classical and Soundtrack **Artists** out of its Artists menu. It is a separate deliverable from the app, and an iPod without it still plays everything the app sent.

**On This iPod**:
The list of the **Songs** one iPod holds, shown on that iPod's own page, read from the iPod rather than from the library. The user plays them from the app without copying anything, and may filter the list down to the **Songs** the **Host**'s library does not have — the ones an import would actually bring in.

**Organized folders**:
The three folders — Music, Soundtracks and Classical — that hold the library's files when the user lets the app organize them. A **Song**'s **Section** decides which folder holds its file and changing the **Section** moves the file. They are the library's source folders, not a second copy; files outside them are left alone and only reported as unorganized.

**Review matches**:
The list of changes an online lookup proposes but does not apply: a field whose current value differs from what the service returned, with both values side by side. A lookup over many **Songs** fills empty fields only and sends every conflict here.
