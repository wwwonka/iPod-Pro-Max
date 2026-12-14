# iPod Pro Max

Une application Swift pour gérer une bibliothèque et synchroniser des iPods classiques. La V1 vise macOS et la sync complète ; Windows et Linux viendront ensuite.

Le projet est issu du [projet de Stephen Robles](https://github.com/stephenrobles/iPod-Pro-Max), conservé comme origine et référence. L’interface SwiftCrossUI, auparavant expérimentale, est désormais l’application principale. Les fonctionnalités de l’ancienne application sont reprises progressivement.

## Plateformes visées

- **V1 : macOS**, avec synchronisation complète. Le build produit une app universelle pour Mac Intel (`x86_64`) et Apple Silicon (`arm64`). `Package.swift` et le build ciblent actuellement macOS 10.15.4 ; ce minimum de compilation reste à valider sur une machine correspondante avant de le promettre comme compatibilité effective.
- **Après la V1 : Windows et Linux**, avec rendu natif WinUI et GTK 4 respectivement. Les versions minimales et environnements pris en charge restent à définir et à vérifier ; ils ne sont pas construits ni testés pendant le chantier V1 Mac.

## Organisation

Organisation décidée dans [l'ADR 0015](Docs/Décisions/0015-Architecture%20cible.md). Un dossier n'apparaît que lorsqu'il reçoit un fichier.

| Dossier | Rôle |
|---|---|
| `Sources/Kits/` | Capacités partagées, un métier par Kit (tableau plus bas) |
| `Sources/Logic/` | Ce que l'app sait et décide : Library, Playback, Sync, Devices, Install, Navigation, Sections, Subscriptions, Plugins, Settings |
| `Sources/UI/` | À quoi l'app ressemble : MacTheme, AppShell, Pages, Panels, Components, Rendering (contrat de dessin) |
| `Sources/Platforms/` | Mac, Windows, Linux : Rendering (dessin natif), System (lien avec l'OS) et ponts C |
| `Sources/App/` | Point d'entrée : les fenêtres et le menu de l'app |
| `Sources/CLI/` | Outil `ipodpromax` |
| `Plugins/` | Sources des plug-ins livrés, avec les bibliothèques C qu'ils sont seuls à utiliser (sur l'iPod, ils s'installent dans `iPod Pro Max/Plug-ins/`) |
| `Resources/` | Tous les assets de l'app : icône, symboles, icônes d'iPod ; `iPod Root Template/` : tout ce qui va tel quel à la racine de l'iPod (lanceur, icônes du volume…) ; `Local/` (polices privées) n'est pas dans Git |
| `Tests/` | `LogicTests/` et un dossier par Kit |
| `Tools/` | Build, Checks, Benchmarks, Vendor (ffmpeg, yt-dlp), Site |
| `Docs/` | Documentation de l'app (vault Obsidian) ; le Journal reste hors du dépôt |

**Les Kits.** Un Kit fait un seul métier, marcherait dans une autre app et cache beaucoup de travail derrière quelques commandes. Sinon, le code va dans `Logic` (ce que l'app décide) ou `UI` (ce qu'on voit).

| Kit | Son métier |
|---|---|
| LibraryKit | Tenir la bibliothèque : chansons, playlists, émissions, choix de sync et réglages, enregistrés sans risque sur l'iPod |
| iPodKit | Comprendre le contenu d'un iPod : base de données, pochettes, sync |
| DeviceKit | Parler à l'appareil branché : le trouver, le renommer (`VolumeRenamer` et son helper), l'éjecter |
| MediaKit | Travailler sur les fichiers : tags, pochettes, conversion |
| PlaybackKit | Faire jouer une piste sur chaque OS : moteur natif, file d'attente, analyse du son |
| MetadataKit | Retrouver les infos, la pochette et les paroles manquantes d'une chanson, en ligne |
| PluginKit | Faire fonctionner les plug-ins |
| SubscriptionKit | Suivre une playlist en ligne et récupérer ce qui manque, avec les services apportés par les plug-ins |

`Kits/Hashing` n'est pas un métier mais un outil commun : SHA-256 en Swift pur, identique sur les trois OS.

**S'y retrouver.** Un fichier = une partie. Les conventions de nom :

- `Pages/<Type de page>/` : ListPage (tables de chansons), GridPage (grilles de pochettes), BrowsePage (artistes), CollectionPage (album, playlist), DevicePage (iPod).
- Suffixe `Mac`, `Gtk` ou `WinUI` : ce fichier dessine pour un seul OS. Sans suffixe, il vaut pour tous.
- `Type+Sujet.swift` : un gros type réparti par sujet. Exemple : `AppShell/Window/ContentView+Pages.swift`, `AppShell/WindowChrome+SearchMac.swift`, `MetadataEditor/MetadataEditor+UndoMac.swift`.
- `UI/Checks/` : contrôles (`IPPM_CHECK_*`) et mesures qui pilotent la vraie app ; aucune fonctionnalité. Ils n'existent que dans les builds de développement (`APP_CHECKS`). Pour mesurer un build optimisé : `swift build -c release -Xswiftc -DAPP_CHECKS`.

**Où se prennent les décisions.** Tout `Sources/Logic/` forme le module `AppLogic`, sans interface graphique : le compilateur refuse qu'il touche à une vue. Chaque question y a une seule réponse, la même pour tous les OS :

| Question | Réponse |
|---|---|
| Que montre la page ouverte (titre, chansons, pochettes, message si vide) ? | `ShownPage`, avec `PageTitle` et `DetailPane` |
| Que fait le menu avec les chansons choisies ? | `SelectedSongs` |
| Que demander avant de créer, renommer ou supprimer une playlist ? | `PlaylistActions` |
| Où est-on, où retourne-t-on, qu'est-ce qui rouvre au lancement ? | `AppNavigation` |
| Que montre la barre latérale, et dans quel ordre ? | `sidebarSections`, `SidebarItem`, `RailOrder` |
| Que contient la bibliothèque, déjà triée et regroupée ? | `Library`, `BrowseIndex`, `ArtistSelectionCache` |
| Qu'est-ce qui correspond à la recherche ? | `SearchCache` |
| Qu'est-ce qui joue, et qu'est-ce qui vient après ? | `PlaybackController` |
| Que montre le LCD, et dans quel ordre ? | `PlayerDisplayController`, avec les règles `PlayerLCDPresentation`, `PlayerLCDSection`, `PlayerActivityList` |
| Comment trier, choisir et déplacer ? | `TrackListSort`, `AlbumSelectionRules`, `SidebarDragSession` |
| Que dit une page vide ? | `PlaylistKind`, `EmptyStateContent` |
| Comment une modification arrive-t-elle sur le disque ? | `LibrarySession` (playlists, favoris), `MetadataEdits` (infos et pochettes ; `MetadataDraft` est ce que l’éditeur modifie avant) |
| Quels fichiers déplacer, et avec quel accord ? | `MusicFolderOrganization` |
| Quels dossiers font la bibliothèque, et quand les relire ? | `LibrarySources` |
| Que se passe-t-il quand un iPod arrive, part, se synchronise ou s'éjecte ? | `ConnectedDevices` |
| Que montre la page d'un iPod, et que fait chacun de ses boutons ? | `DevicePage`, décrite par une `PageSpec` |
| Comment une chanson passe-t-elle de l'iPod à la bibliothèque ? | `DeviceSongImport` |
| Comment suit-on une playlist en ligne, et quand se remet-elle à jour ? | `SubscriptionController` |
| Que montre une playlist suivie, et où en est chaque chanson ? | `SubscribedPlaylists` |
| Que devient une modification faite sur une playlist en ligne ? | `OnlinePlaylistEdits` |
| Quels plug-ins sont là, lesquels marchent, et que faut-il accepter avant ? | `PluginController` |
| Suis-je connecté à ce service, et comment le rester ? | `ServiceAccounts` |
| Que valent les réglages d'un plug-in ? | `PluginSettings` |
| Que montrent les réglages d'un plug-in et de ses comptes ? | `PluginCard`, `PluginSettingValue`, `AccountTexts` |
| Comment ajouter ou retirer un plug-in ? | `PluginInstaller` |
| Quels fichiers télécharger, et où les ranger ? | `DownloadPreferences` |
| Quelles chansons partage-t-on avec les autres ? | `LibrarySharing` |

**Les modules.** L'app empile trois modules, et le compilateur interdit de remonter : `AppLogic` (Logic), puis `AppUI` (UI et Platforms, qui ont besoin l'un de l'autre), puis `iPodProMaxApp` (App), qui ouvre les fenêtres. Les Kits sont dessous.

**Comment les morceaux se parlent.** Les vues appellent Logic ; Logic ne connaît pas les vues. Quand un contrôleur change, il le dit par son `didChange` (`ChangeSignal`), et qui l'affiche se redessine. `AppModel` est le seul endroit qui crée les contrôleurs et dit qui parle à qui : chacun reçoit ce dont il a besoin, aucun ne va le chercher. Une question à l'utilisateur est une `Question` : Logic écrit les mots, l'OS montre la fenêtre. Ce que seul l'OS sait faire (fenêtre de connexion, accord pour renommer un iPod) est branché au lancement, à un seul endroit : `startInterface()` dans `Platforms/Startup.swift`.

`MacTheme` contient les valeurs visuelles ; les fichiers déjà dans le module testé sont listés en haut de `Package.swift` (`macTheme`).

**Ce qui reste en transition.** Des vues contiennent encore des décisions et des valeurs visuelles. SwiftCrossUI reste utilisé mais ne fait pas partie de la cible à long terme.

Un seul `Package.swift` à la racine décrit l’application, les bibliothèques et la CLI. Les dossiers utilisent une majuscule initiale ; les noms techniques existants comme `iPodKit`, `ipodpromax` et les dossiers cachés des outils gardent leur orthographe. Aucun dossier vide n’est ajouté pour les fonctionnalités futures.

## Compiler et lancer

Pour la V1 et cette migration, construire et tester **seulement sur macOS**. Le build prépare `Build/` comme racine d'iPod simulé. Ne jamais supprimer `Build/` : dans un worktree, la bibliothèque et le simulateur de référence restent dans le `Build/` du checkout principal.

Depuis la racine du dépôt :

```sh
Tools/Build/build.sh mac --run    # seulement macOS, puis lance l’app par Build/LAUNCHER.bat
sh Build/LAUNCHER.bat cli list    # la CLI de cet OS, depuis l’iPod simulé
Tools/Build/run-mac.sh            # lancement de développement
IPPM_PORTABLE_ROOT='/Users/julien/Desktop/Coding/iPod-Pro-Max/Build' Tools/Build/run-mac.sh # debug d'un worktree sur la bibliothèque de référence
```

`iPod_Control/` et `iPod Pro Max/Persistent Data/` (réglages partagés par les 3 OS) sont conservés d’un build à l’autre. Ce qu’on veut simplement retrouver sur l’iPod va dans `Resources/iPod Root Template/` (plusieurs fichiers y sont cachés : ⌘⇧. dans le Finder). Disposition : [Sur l’iPod](Docs/Données/Sur%20l'iPod.md).

Les scripts résolvent les dépendances et appliquent les correctifs SwiftCrossUI avant de compiler. Les exécutables s’appellent `iPodProMaxApp` (interface) et `ipodpromax` (CLI), pour éviter une collision sur les disques insensibles à la casse.

```sh
swift build --product ipodpromax
swift test
.build/debug/ipodpromax list
```

Détails : [application SwiftCrossUI](Docs/Architecture/Application%20SwiftCrossUI.md). Les étapes intermédiaires (ffmpeg, icônes, logs, build de chaque OS) vont dans `.build-work/`, l’iPod dans `Build/`, les ressources privées restent dans `Resources/Local/`. Ces dossiers sont ignorés par Git.

## État fonctionnel

L’interface propose une barre de médias, une navigation musicale secondaire (ajouts récents, chansons, artistes, albums et playlists), des tables à pochettes et une grille d’albums virtualisées. Le lecteur flottant conserve une file issue de l’ordre affiché, avec précédent/suivant, aléatoire, répétition, volume et waveform analysée en arrière-plan. La lecture utilise AVPlayer sur Mac, MediaPlayer sur Windows et GStreamer sur Linux. Voir [interface verre et lecture](Docs/Interface/Interface%20verre%20et%20lecture.md) pour les choix techniques et les mesures.

La page appareil lit les informations et permet l’éjection. La sélection multiple de chansons ou d’artistes (Cmd/Ctrl-clic et Shift-clic) et leur dépôt sur un iPod lancent un transfert en ajout uniquement, sans supprimer les autres pistes, playlists ou pochettes. Sync complet (avec crochets par piste), Import et Forget restent à connecter. Les données de l’app restent sur l’iPod : `known_hosts.json`, caches de bibliothèque par hôte, pochettes, conversions et préférences. Seuls les médias accessibles apparaissent ; les dossiers sources restent mémorisés même indisponibles. Le lanceur exécute directement l’app depuis l’iPod. Le noyau portable fournit aussi une CLI.

L’ancienne application macOS SwiftUI a été retirée du dépôt ; sa dernière version, projet Xcode compris, reste dans l’historique (commit `9461a18`, dossier `Refs/SwiftUI/`). L’application principale se compile avec `Tools/Build/build.sh`.

## Documentation et suite

Ouvrir `Docs/` dans Obsidian. Les anciennes phases et décisions documentent l’évolution du projet ; elles ne constituent pas une nouvelle liste de tâches. La vision finale et le prochain GitHub Project seront définis avec le propriétaire après ce rangement.

## Licence et origine

MIT — voir [LICENSE](LICENSE). Le code issu du projet de Stephen Robles conserve ses mentions d’origine. iPod est une marque d’Apple ; ce projet n’est ni affilié à Apple ni approuvé par Apple.
