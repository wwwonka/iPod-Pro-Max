# Ajouter une section

Toutes les décisions d'affichage et de barre d'outils d'une page vivent dans `AppLogic` (`Sources/Logic/Navigation/`), avec des `switch` exhaustifs sans `default`. La vue principale (`ContentView+Pages.swift`) ne teste jamais de nom de section : elle assemble les composants réutilisables à partir de ces réponses.

> **Règle de performance** : `ContentView+Pages.swift` garde toujours le `TrackTable` natif monté à la même place dans le `ZStack` principal. Sur Mac, `PlaylistPage` se superpose au tableau désactivé, qui conserve ses lignes, son tri et sa sélection. Détacher la `NSTableView` coûterait ~60 ms par clic dans la barre latérale ; une page sans tableau dessine par-dessus.

## Étapes et fichiers à modifier

1. **Déclarer la page dans `SidebarItem`** — [`Sources/Logic/Navigation/SidebarItem.swift`](../../Sources/Logic/Navigation/SidebarItem.swift)
   - Ajouter le cas dans `SidebarItem`, ainsi que `persistentName`, `init?(persistentName:)`, `media`, `railName`, `title`, `icon` (et `listsSongs` / `remembersPickedSongs` si la page affiche des pistes).
   - Ajouter l'entrée à `SidebarItem.library` ou `SidebarItem.otherSections` si elle apparaît dans le rail, et gérer ses sous-pages éventuelles dans `sidebarSections(...)` ([`SidebarSections.swift`](../../Sources/Logic/Navigation/SidebarSections.swift)).

2. **Choisir le layout, les clés et la barre d'outils** — [`Sources/Logic/Navigation/PageLayout.swift`](../../Sources/Logic/Navigation/PageLayout.swift)
   - `layout` (`PageLayout`) : renseigner `.list`, `.grid(...)`, `.browse(BrowseOptions)`, `.collection`, `.photos` ou `.device`. Pour `.browse`, `BrowseOptions` décrit la source (`.libraryGroups` ou `.podcasts`), le libellé de la ligne de tête éventuelle (`allEntryTitle`), l'édition de photo (`allowsGroupPhoto`) et la clé de largeur sur disque (`widthKey`, `defaultWidth`).
   - `toolbarActions(albumOpen:playlistFolderOpen:)` : retourner les `PageToolbarAction` voulus avant le champ de recherche (ajout, rafraîchissement, bouton de retour, actions de playlist vidéo…).
   - `tableViewKey`, `tableSortScope` et `usesVideoPlaylists` : indiquer sous quelle clé `TrackTable` sauvegarde ses colonnes/tris et s'il agit sur les playlists vidéo.

3. **Fournir le contenu, le titre et l'état vide** — [`Sources/Logic/Navigation/`](../../Sources/Logic/Navigation/)
   - [`ListPage.swift`](../../Sources/Logic/Navigation/ListPage.swift) rassemble les clés de tri et de sélection, les commandes et la collection éventuelle. [`TrackColumn.swift`](../../Sources/Logic/Library/TrackColumn.swift) décrit les colonnes, leur visibilité et leur type de tri. Les largeurs restent dans `MacTheme/TrackColumnStyle.swift`.
   - [`DetailPane.swift`](../../Sources/Logic/Navigation/DetailPane.swift) : ajouter le cas dans `listKind`, `tableActive`, `rows` et `cover` (sans `default`).
   - [`PageTitle.swift`](../../Sources/Logic/Navigation/PageTitle.swift) et [`ShownPage.swift`](../../Sources/Logic/Navigation/ShownPage.swift) : renseigner le sous-titre et exposer les données nécessaires à l'affichage.

4. **Assembler la vue si un nouveau composant est nécessaire** — [`Sources/UI/AppShell/Window/ContentView+Pages.swift`](../../Sources/UI/AppShell/Window/ContentView+Pages.swift)
   - Si la section réutilise un layout existant (`.list`, `.browse` sur `GroupList`, `.grid`), il n'y a rien à ajouter côté vue sauf un éventuel nouveau cas de `PageToolbarAction` dans `toolbarControl(_:)` ou un nouveau `GridKind` / `BrowseOptions.Source`.
   - Les layouts et cellules (`GroupList`, `GridPage`, `TrackTable`…) reçoivent uniquement leurs données et closures ; ne pas y importer ni mentionner `SidebarItem`.

5. **Tester** — [`Tests/LogicTests/`](../../Tests/LogicTests/)
   - Ajouter la nouvelle section à [`PageLayoutTests.swift`](../../Tests/LogicTests/PageLayoutTests.swift) (`allPages`, layout, actions de barre d'outils, clés sur disque) et compléter [`DetailPaneTests.swift`](../../Tests/LogicTests/DetailPaneTests.swift) / [`ShownPageTests.swift`](../../Tests/LogicTests/ShownPageTests.swift).
   - Vérifier avec `swift test` puis `Tools/Build/build.sh mac`.
