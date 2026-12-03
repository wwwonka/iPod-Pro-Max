# iPod Pro Max

A Mac app (Windows and Linux later) that manages a music library and syncs it to classic iPods. The Music section follows the Library side of Apple's Music app closely, offline only, without iTunes' old restrictions. The interface is in English only for now.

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
