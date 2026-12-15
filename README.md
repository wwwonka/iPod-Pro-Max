# iPod Pro Max

**L’application macOS moderne pour retrouver les classiques d’iTunes sur les iPod classiques.**

iPod Pro Max découvre les iPod connectés, parcourt votre bibliothèque, synchronise les chansons et playlists, et conserve les données importantes sur l’appareil. Son interface en verre native est conçue pour macOS.

<p align="center">
  <img src="Tools/Site/public/img/music.png" alt="Bibliothèque musicale dans iPod Pro Max" width="880">
</p>

<p align="center">
  <img src="Tools/Site/public/img/device.png" alt="Page de synchronisation d’un iPod" width="880">
</p>

## L’essentiel

- Bibliothèque musicale rapide avec artistes, albums, chansons, playlists et recherche.
- Sélection multiple native et transfert glissé-déposé vers un iPod connecté.
- Synchronisation de la musique, des playlists et des métadonnées.
- Lecteur avec file de lecture, lecture aléatoire, répétition, volume et effets visuels.
- Détection, identification et éjection des iPod.
- Interface verre macOS, responsive et pensée pour rester légère au repos.
- Données de bibliothèque et caches conservés sur l’ordinateur ; données propres à chaque iPod conservées sur cet iPod.

## Premier lancement

macOS 10.15.4 ou plus récent est requis. Connectez un iPod pris en charge, lancez iPod Pro Max et choisissez les dossiers musicaux à utiliser dans les réglages.

L’app doit être lancée sur macOS à partir du dépôt tant que les releases installables ne sont pas publiées :

```sh
Tools/Build/build.sh mac --run
```

Cette commande construit l’application macOS universelle puis ouvre le résultat.

## Développement

### Plateformes visées

- **V1 : macOS**, avec synchronisation complète. Le build produit une app universelle pour Mac Intel (`x86_64`) et Apple Silicon (`arm64`). `Package.swift` et le build ciblent actuellement macOS 10.15.4 ; ce minimum de compilation reste à valider sur une machine correspondante avant de le promettre comme compatibilité effective.
- **Après la V1 : Windows et Linux**, avec rendu natif WinUI et GTK 4 respectivement. Les versions minimales et environnements pris en charge restent à définir et à vérifier ; ils ne sont pas construits ni testés pendant le chantier V1 Mac.

### Organisation

Organisation décidée dans [l'ADR 0015](Docs/Décisions/0015-Architecture%20cible.md). Un dossier n'apparaît que lorsqu'il reçoit un fichier.

| Dossier | Rôle |
|---|---|
| `Sources/Kits/` | Capacités partagées, un métier par Kit (tableau plus bas) |
| `Sources/Logic/` | Ce que l'app sait et décide : CLI, Devices, Install, Library, Navigation, Pages, Playback, Plugins, Sections, Settings, Subscriptions, Sync |
| `Sources/UI/` | À quoi l'app ressemble : MacTheme, AppShell, Pages, Panels, Components, Rendering (contrat de dessin), Checks |
| `Sources/Platforms/` | Mac, Windows, Linux : Rendering (dessin natif), System (lien avec l'OS) et ponts C |
| `Sources/App/` | Point d'entrée : les fenêtres et le menu de l'app |
| `Sources/CLI/` | Outil `ipodpromax` |
| `Plugins/` | Sources des plug-ins livrés, avec les bibliothèques C qu'ils sont seuls à utiliser (sur l'iPod, ils s'installent dans `iPod Pro Max/Plug-ins/`) |
| `Resources/` | Tous les assets de l'app : icône, symboles, icônes d'iPod ; `iPod Root Template/` : tout ce qui va tel quel à la racine de l'iPod (lanceur, icônes du volume…) ; `Local/` (polices privées) n'est pas dans Git |
| `Tests/` | `LogicTests/`, `MacThemeTests/`, `MacSystemTests/`, `HashingTests/` et un dossier par Kit |
| `Tools/` | Build (dont `Build.command`), Checks, Benchmarks, Vendor (ffmpeg, yt-dlp), Site |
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

`Kits/Hashing` n'est pas un métier mais un outil commun : il fournit SHA-256 en Swift pur, identique sur les trois OS, pour les empreintes de fichiers et les paquets de plug-ins.

**S'y retrouver.** Un fichier = une partie. Les conventions de nom :

- `UI/Pages/` rassemble les vues de contenu principal de l’app, réparties par type de page (`ListPage` pour les tables de chansons, `GridPage` pour les grilles, `BrowsePage` pour les artistes, `CollectionPage` pour les albums et playlists, `DevicePage` pour l’iPod, plus `PhotosView` et `PodcastsView`).
- Suffixe `Mac`, `Gtk` ou `WinUI` : ce fichier dessine pour un seul OS. Sans suffixe, il vaut pour tous.
- `Type+Sujet.swift` : un gros type réparti par sujet. Exemple : `AppShell/Window/ContentView+Pages.swift`, `AppShell/WindowChrome+SearchMac.swift`, `MetadataEditor/MetadataEditor+UndoMac.swift`.
- `UI/Checks/` regroupe les contrôles (`IPPM_CHECK_*`, `IPPM_SNAPSHOT`) et mesures qui pilotent la vraie app dans les builds de développement (`APP_CHECKS`) sans aucune fonctionnalité produit (`swift build -c release -Xswiftc -DAPP_CHECKS` pour mesurer un build optimisé).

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

`MacTheme` contient les valeurs visuelles ; les 20 fichiers déjà dans le module testé sont listés en haut de `Package.swift` (`macTheme`), tandis que trois fichiers (`MacColor.swift`, `SidebarMetrics.swift`, `SymbolInteractionMac.swift`) restent compilés dans `AppUI`.

**Ce qui reste en transition.** SwiftCrossUI reste utilisé pour la coque et certaines vues bien qu'il ne fasse pas partie de la cible à long terme ; `AppUI` réunit encore `UI` et `Platforms` tant que le contrat `UI/Rendering/` (`PlainPage.swift` pour l'instant) n'est pas généralisé et que des vues Mac utilisent AppKit directement ; enfin, des vues conservent encore des valeurs visuelles ou des décisions.

Un seul `Package.swift` à la racine décrit l’application, les bibliothèques et la CLI. Les dossiers utilisent une majuscule initiale ; les noms techniques existants comme `iPodKit`, `ipodpromax` et les dossiers cachés des outils gardent leur orthographe. Aucun dossier vide n’est ajouté pour les fonctionnalités futures.

### Compiler et lancer

Pour la V1 et cette migration, construire et tester **seulement sur macOS**. Le build prépare `Build/` comme racine d'iPod simulé. Ne jamais supprimer `Build/` : dans un worktree, la bibliothèque et le simulateur de référence restent dans le `Build/` du checkout principal.

Depuis la racine du dépôt :

```sh
Tools/Build/build.sh mac --run    # seulement macOS (ou Tools/Build/Build.command depuis le Finder), puis lance l’app par Build/LAUNCHER.bat
sh Build/LAUNCHER.bat cli list    # la CLI de cet OS, depuis l’iPod simulé
Tools/Build/run-mac.sh            # lancement de développement
IPPM_PORTABLE_ROOT='<checkout principal>/Build' Tools/Build/run-mac.sh # debug d'un worktree sur la bibliothèque de référence
```

`iPod_Control/` et `iPod Pro Max/Persistent Data/` (réglages partagés par les 3 OS) sont conservés d’un build à l’autre. Ce qu’on veut simplement retrouver sur l’iPod va dans `Resources/iPod Root Template/` (plusieurs fichiers y sont cachés : ⌘⇧. dans le Finder). Disposition : [Sur l’iPod](Docs/Données/Sur%20l'iPod.md).

Les scripts résolvent les dépendances et appliquent les correctifs SwiftCrossUI avant de compiler. Les exécutables s’appellent `iPodProMaxApp` (interface) et `ipodpromax` (CLI), pour éviter une collision sur les disques insensibles à la casse.

```sh
swift build --product ipodpromax
swift test
.build/debug/ipodpromax list
```

Détails : [application SwiftCrossUI](Docs/Architecture/Application%20SwiftCrossUI.md). Les étapes intermédiaires (ffmpeg, icônes, logs, scratch `x86_64` dans `x86_64-scratch/`, build de chaque OS) vont dans `.build-work/`, l’iPod dans `Build/`, les ressources privées restent dans `Resources/Local/`. Ces dossiers sont ignorés par Git.

### État fonctionnel

L’interface propose un rail de médias, une navigation musicale secondaire (ajouts récents, chansons, artistes, albums, soundtracks, musique classique et favoris), des tables à pochettes et une grille d’albums virtualisées, ainsi que les sections Podcasts, Audiobooks, Videos, Photos et Games. Le lecteur flottant conserve une file issue de l’ordre affiché, avec précédent/suivant, aléatoire, répétition, volume et waveform analysée en arrière-plan. La lecture utilise AVPlayer sur Mac, MediaPlayer sur Windows et GStreamer sur Linux. Voir [interface verre et lecture](Docs/Interface/Interface%20verre%20et%20lecture.md) pour les choix techniques et les mesures.

La page appareil lit les informations, renomme l’iPod, éjecte l’appareil, affiche ses contenus par onglet (`Summary`, `Music`, `Podcasts`, `Audiobooks`, `Videos`, `Photos`), importe les morceaux sélectionnés (`DeviceSongImport`) et permet la suppression directe sur l’iPod (`DeviceTrackRemoval`). La sélection multiple de chansons ou d’artistes (Cmd/Ctrl-clic et Shift-clic) et leur dépôt sur un iPod lancent un transfert en ajout uniquement, sans supprimer les autres pistes, playlists ou pochettes, tout en cochant les morceaux déposés. Le bouton **Sync** lance la synchronisation complète en miroir (`SyncEngine` et `PortableMusicTransfer.prepareMirror`) avec sélection par piste (`SyncSelectionController`), playlists, podcasts, livres audio, vidéos, pochettes, photos et préservation des autres hôtes (un `commit` intermédiaire d’`iTunesDB` précède la suppression des fichiers retirés pour protéger la cohérence en cas d’annulation ou d’échec) ; seul le bouton **Forget iPod** reste désactivé. Les données de l’app restent sur l’iPod (`known_hosts.json`, `sync-selection.json`, `manifest.json`, `device.json`, `settings.json`, `plugins.json`, caches par hôte) ; les plug-ins externes (`Spotify`, `YouTube Music`, `Soulseek`, `yt-dlp`), les abonnements en ligne et le remplissage automatique des métadonnées sont connectés. Le noyau portable fournit aussi une CLI (`ipodpromax`).

L’ancienne application macOS SwiftUI a été retirée du dépôt ; sa dernière version, projet Xcode compris, reste dans l’historique (commit `9461a18`, dossier `Refs/SwiftUI/`). L’application principale se compile avec `Tools/Build/build.sh`.

### Documentation et suite

Ouvrir `Docs/` dans Obsidian. Les anciennes phases et décisions documentent l’évolution du projet ; elles ne constituent pas une nouvelle liste de tâches. La vision finale et le prochain GitHub Project seront définis avec le propriétaire après ce rangement.

## Fonctionnement

iPod Pro Max utilise les formats iTunesDB et les structures de données nécessaires aux iPod classiques. Le noyau est écrit en Swift et les intégrations système restent séparées de la logique métier.

Le travail lourd est parallèle, les mises à jour d’interface sont regroupées et l’application ne lance aucun timer ni sondage lorsque rien ne lui est demandé.

## Licence et origine

MIT — voir [LICENSE](LICENSE). Le code issu du projet de Stephen Robles conserve ses mentions d’origine. iPod est une marque d’Apple ; ce projet n’est ni affilié à Apple ni approuvé par Apple.
