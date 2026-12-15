# 0015 — Architecture cible

- **Statut** : décisions du propriétaire, 2026-12-13 ; mise en œuvre progressive.
- **Portée** : organisation et frontières du dépôt, rendu, ordre de migration et vérification. Les décisions ci-dessous priment sur la synthèse et le second avis du même jour.

## Décisions

La V1 est **macOS uniquement** et comprend la **sync complète**. Jusqu'à nouvel ordre, on construit et teste seulement sur Mac. Windows et Linux sont prévus dans l'organisation et portés après la V1.

L'identité visuelle est strictement la même sur tous les OS, fenêtres, menus et dialogues compris : l'app a une apparence Mac partout. Le rendu utilise les outils natifs de chaque OS avec nos valeurs : **AppKit et Core Animation** sur Mac, **WinUI** sur Windows et **GTK 4** sur Linux. SwiftCrossUI reste présent pendant la transition mais ne fait pas partie de la cible à long terme.

Une décision ne s'écrit qu'une fois. **Logic** contient l'état, les règles, les actions et les textes, sans framework d'interface, avec des tests. **MacTheme** contient les valeurs visuelles. **UI** décrit une seule fois l'apparence de chaque partie et s'appuie sur le contrat **Rendering**. Chaque plateforme fournit les outils de dessin qui réalisent ce contrat et son intégration système. Pour la V1, une vue Mac peut garder de l'AppKit direct dans UI ou Platforms/Mac, si les décisions sont dans Logic et les valeurs dans MacTheme.

Le Journal (leçons et pérégrinations) vit **hors du dépôt**. `Docs/` contient la documentation de l'app. L'iPod simulé et la bibliothèque de test restent dans le `Build/` du checkout principal.

## Organisation cible

Ne créer aucun dossier vide. Les modules Swift ont des noms uniques, par exemple `AppLogic` et `AppUI`, et leurs chemins sont explicites dans `Package.swift`.

Un dossier ne devient pas nécessairement un module Swift pendant son déménagement : conserver les frontières de compilation actuelles jusqu'à une extraction séparée. Une vue AppKit propre à une partie peut rester dans `UI/` près de cette partie ; `Platforms/Mac/` accueille les outils de rendu et les intégrations système réutilisables. Garder les noms de cibles et de ponts existants lors des déplacements. Préserver d'abord les chemins et modes de chargement des ressources livrées ; leur déduplication est distincte.

```text
Sources/
  Kits/          LibraryKit  iPodKit  DeviceKit  MediaKit  MetadataKit  PlaybackKit  PluginKit  SubscriptionKit
  Logic/         Library/  Playback/  Sync/  Devices/  Install/  Navigation/  Sections/  Plugins/  Settings/
  UI/            MacTheme/  AppShell/  Pages/  Panels/  Components/  Rendering/
  Platforms/     Mac/  Windows/  Linux/ : Rendering/ et System/, plus ponts C propres
  App/           entrée et assemblage de la plateforme
  Launcher/      lanceur invisible copié sur l'iPod
  CLI/           ipodpromax
Plugins/         plug-ins livrés et Template/
Resources/       une source par asset ; le build génère les formats livrés
Tests/           LogicTests/ et un dossier par Kit ; UITests plus tard
Tools/           Build/  Packaging/  Checks/  Benchmarks/  Vendor/  Site/
Docs/            documentation de l'app
```

AppShell comprend Rail, Toolbar (LCD, Transport, Search) et Sidebar. Pages comprend ListPage, GridPage, BrowsePage, CollectionPage et DevicePage ; Panels comprend Onboarding, Settings et MetadataEditor ; Components accueille notamment Artwork, EmptyState, ColumnHeader et les boutons. `CMacAuth`, `CWinDevices` et `CGStreamer` rejoignent respectivement les plateformes Mac, Windows et Linux. `Plugins/` succède à `Plug-ins/`, et `Tools/Packaging/` à `Distribution/` ; le lanceur passe de `Distribution/Launcher` à `Sources/Launcher/`.

## Migration et validation

1. Préparer l'ADR, le glossaire, la carte README et les instructions d'architecture, puis les soumettre au propriétaire avant commit.
2. Déplacer une zone par lot, en commençant par les Kits, puis Platforms, UI/AppShell, UI/Pages et les autres zones. Chaque lot contient des `git mv` et des mises à jour de chemins (manifestes, scripts et documentation), sans changement de comportement.
3. Après chaque lot : `swift build`, tests, puis `Tools/Build/build.sh mac --run` ; vérifier l'app avec la bibliothèque configurée et l'iPod simulé du `Build/` principal. Préserver ce Build, ne jamais le supprimer et limiter les écritures du build Mac aux dossiers prévus.
4. Après le déménagement seulement, extraire les décisions vers Logic en commits séparés. Commencer par l'état vide de CollectionPage et ses tests.

**Vérification sur la bibliothèque principale :** `build.sh mac --run` ouvre le `Build/` du worktree. Pour vérifier sur la bibliothèque de test du checkout principal, lancer l'app compilée avec `--portable-root`, ou `IPPM_PORTABLE_ROOT=… Tools/Build/run-mac.sh`. `IPPM_SNAPSHOT` permet de comparer l'image de deux versions.

### État au 14 décembre 2026

Les déplacements de dossiers et la séparation des cibles sont faits (`Sources/Logic/`, `Sources/UI/`, `Sources/Platforms/`, `Sources/App/`, `Sources/CLI/`, `Plugins/`, `Resources/`, `Tests/`, `Tools/`). Placements retenus là où l'arborescence ne tranchait pas :

- `Sources/Kits/Hashing/` : module commun en Swift pur qui fournit SHA-256 à l'identique sur les trois OS pour les empreintes de fichiers et les paquets de plug-ins.
- `Sources/UI/Checks/` : contrôles intégrés (`IPPM_CHECK_*`, `IPPM_SNAPSHOT`) et mesures qui pilotent la vraie application dans les builds de développement (`APP_CHECKS`) sans aucune fonctionnalité produit.
- `Sources/UI/Pages/` : vues des pages principales de contenu (`ListPage`, `GridPage`, `BrowsePage`, `CollectionPage`, `DevicePage`, `PhotosView`, `PodcastsView`). Une section choisit sa présentation et ses boutons dans `Sources/Logic/Navigation/PageLayout.swift` ; voir [Ajouter une section](../Architecture/Ajouter%20une%20section.md).
- `Sources/Logic/Pages/PageSpec.swift` : description de page dessinée par chaque OS ; son rendu Mac est dans `Platforms/Mac/Rendering/`.
- `Sources/Logic/Plugins/` et `Sources/Logic/Settings/` : choix du propriétaire.
- `Tools/Vendor/import-device-icons.swift` : import ponctuel des icônes d'iPod ; choix du propriétaire.
- `Tools/Build/Build.command` : lanceur Finder macOS déplacé depuis la racine (`build.sh mac`), avec le scratch `x86_64` rangé dans `.build-work/x86_64-scratch/`.
- `Resources/` : tous les assets de l'app (choix du propriétaire). Les badges restent avec leur plug-in et les images du site avec le site. La cible `AppAssets` y rend les icônes d'iPod lisibles en développement et dans les tests.
- Sur l'iPod, le dossier installé reste `iPod Pro Max/Plug-ins/` : seul le dossier du dépôt devient `Plugins/`.

Le module `AppUI` réunit encore `UI` et `Platforms`, parce que chaque vue Mac dessine encore avec AppKit et que l'OS dessine nos vues ; les séparer demandera de généraliser le contrat `Sources/UI/Rendering/` (limité aujourd'hui à `PlainPage.swift`). `App` ne garde que le point d'entrée. `SwiftCrossUI` reste présent pour la coque et certaines vues pendant la transition.

Dans `Sources/UI/MacTheme/`, 20 fichiers composent désormais le module testé `MacTheme`, tandis que 3 fichiers (`MacColor.swift`, `SidebarMetrics.swift`, `SymbolInteractionMac.swift`) restent exclus de ce module et compilés dans `AppUI`. Des vues gardent encore des décisions ou des valeurs visuelles, et **Forget iPod** reste désactivé sur la page appareil.

**Un seul endroit relie les contrôleurs.** `AppModel` crée chaque contrôleur et lui donne ce dont il a besoin. Un essai en crée donc un vrai, avec une bibliothèque jetable. Gardent un `shared` : `PortablePreferences`, `ApplicationLifecycle`, `PhotoInventory`, `GameCatalog` et `TemporaryMediaCache`, uniques par nature pour toute l'app.

**Découpage des fichiers fourre-tout.** La coque (Rail, Toolbar, Sidebar), les panneaux (Settings, MetadataEditor, Subscriptions) et `App.swift` sont découpés par responsabilité ; les dessins GTK et WinUI restent dans `Platforms/`, les contrôles intégrés dans `Sources/UI/Checks/`, et `ContentView+Pages.swift` assemble les pages sans nommer de section. Un contrôleur trop gros n'est pas coupé en morceaux, ce qui rendrait son état modifiable de partout : on lui retire des modules, chacun avec son état et ses tests (`Subscriptions/`, `Plugins/`, `Playback/`, `Devices/`, `CLI/`, `Library/`).

**Un métier par Kit** (accord du propriétaire, 2026-12-13). Un Kit marcherait dans une autre app et cache beaucoup de travail derrière quelques commandes. En conséquence :

- `PlaybackKit` réunit les moteurs audio natifs, la file, l'horloge et l'analyse du son. L'app demande `Playback.makeEngine()` sans nommer un OS. Le LCD n'y est pas : ses règles sont dans `AppLogic`, son dessin dans UI.
- `SubscriptionKit` réunit le suivi des playlists en ligne. Les plug-ins apportent les services, l'app compare, choisit et range.
- `CSockets` et `CZlib` sont dans `Plugins/Soulseek/Libraries/`, leur seul utilisateur. Le helper FAT32 est dans DeviceKit, derrière `VolumeRenamer`, parce que donner à un disque FAT32 un nom qui garde ses minuscules concerne les trois OS. `Sources/Helpers/` et `Sources/CLibraries/` n'existent plus.
- `MetadataKit` réunit la recherche en ligne des infos, pochettes et paroles manquantes. `MediaKit` travaille sur les fichiers et ne dépend plus de PluginKit. SHA-256, utile aux deux, a son propre module `Hashing` (`Sources/Kits/Hashing/`).
- `LibraryKit` tient la bibliothèque : le modèle (`LibraryTrack`, playlists, émissions), les choix de sync, les réglages et leur enregistrement sûr sur l'iPod. `iPodKit` en dépend, parce que la sync part de la bibliothèque, et ne parle plus que des formats et de la synchronisation de l'iPod (avec `commit` intermédiaire d'`iTunesDB` avant suppression des fichiers lors d'une sync complète). Les erreurs d'enregistrement ont leur type, `LibraryStorageError`, avec les mêmes textes. Le format des fichiers enregistrés n'a pas changé.
- Les services en ligne sont décrits par leur plug-in : connexion Web, commandes des playlists et avertissements viennent du manifeste. Seules les fenêtres de connexion propres à Spotify et YouTube Music restent dans `Platforms/Mac/System/`, les règles de session et de capture ayant rejoint `AppLogic/Plugins/`. `Plugins/Template/` est le modèle à copier pour un nouveau plug-in.

**`AppLogic` est tout `Sources/Logic/`.** Le module réunit 12 dossiers (`CLI`, `Devices`, `Install`, `Library`, `Navigation`, `Pages`, `Playback`, `Plugins`, `Sections`, `Settings`, `Subscriptions`, `Sync`) et n'importe ni SwiftCrossUI ni AppKit. Un contrôleur annonce ses changements par `ChangeSignal` ; `Watched` l'adapte aux vues SwiftCrossUI et disparaîtra avec elles. Ce que seul l'OS fait est branché au lancement par `startInterface()` (`Sources/Platforms/Startup.swift`). Règles suivies :

- l'interface du module est petite : `DetailPane` cache ses ingrédients et ne donne que ses réponses ;
- un module ne va pas chercher un singleton : on lui passe ce dont il a besoin (`sidebarSections(… subscription:)`), ce qui permet de le tester ;
- les vérifications qui vivaient dans l'app deviennent des tests de `Tests/LogicTests/`.

Le type `Playlist` de l'app s'appelle `PlaylistInfo`, comme `AlbumInfo` : PluginKit a déjà un `Playlist` (playlist en ligne), et LibraryKit un `LibraryPlaylist` (playlist enregistrée). La fenêtre morte `ReviewMatchesMac.swift` et ses restes inutilisés ont été retirés.

La sélection Installed ou Portable est indépendante de la plateforme. Les modalités d'intégration des racines et des données existantes doivent préserver le comportement pendant les déplacements.

## Relations avec les décisions précédentes

- **0002** : remplacée quant à SwiftCrossUI comme cible définitive ; le code actuel l'utilise encore pendant la transition.
- **0003** : remplacée quant au backend et à l'apparence : WinUI sur Windows, GTK 4 sur Linux, identité Mac stricte partout.
- **0008** : complétée quant à la place de PluginKit et des plug-ins. Son statut proposé et ses autres décisions restent inchangés.
- **0014** : prolongée : logique, valeurs et apparence sont écrites une fois ; le contrat de dessin est réalisé par chaque OS. Les vues Mac existantes peuvent rester en AppKit direct pendant la transition. PageSpec et le rendu actuel continuent de fonctionner pendant le déménagement.

**Précision du 14 décembre 2026.** Tout ce qui va tel quel à la racine de l'iPod est réuni dans `Resources/iPod Root Template/` : lanceur, icônes du volume et fichiers système. Ce dossier remplace `Tools/Packaging/`, `Sources/Launcher/` et `Resources/VolumeIcon/`.
