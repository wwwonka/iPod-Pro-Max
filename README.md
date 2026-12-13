# iPod Pro Max

Une application Swift pour gérer une bibliothèque et synchroniser des iPods classiques. La V1 vise macOS et la sync complète ; Windows et Linux viendront ensuite.

Le projet est issu du [projet de Stephen Robles](https://github.com/stephenrobles/iPod-Pro-Max), conservé comme origine et référence. L’interface SwiftCrossUI, auparavant expérimentale, est désormais l’application principale. Les fonctionnalités de l’ancienne application sont reprises progressivement.

## Plateformes visées

- **V1 : macOS**, avec synchronisation complète. Le build produit une app universelle pour Mac Intel (`x86_64`) et Apple Silicon (`arm64`). `Package.swift` et le build ciblent actuellement macOS 10.15.4 ; ce minimum de compilation reste à valider sur une machine correspondante avant de le promettre comme compatibilité effective.
- **Après la V1 : Windows et Linux**, avec rendu natif WinUI et GTK 4 respectivement. Les versions minimales et environnements pris en charge restent à définir et à vérifier ; ils ne sont pas construits ni testés pendant le chantier V1 Mac.

## Organisation

Le dépôt est en transition : la carte suivante décrit **la cible**, décidée dans [l'ADR 0015](Docs/Décisions/0015-Architecture%20cible.md). Les chemins actuels figurent juste après ; aucun dossier cible vide n'est créé à l'avance.

| Dossier cible | Rôle |
|---|---|
| `Sources/Kits/` | iPodKit, MediaKit, DeviceKit, PluginKit |
| `Sources/Logic/` | État, règles, actions et textes partagés, sans framework d'interface |
| `Sources/UI/` | MacTheme, AppShell, Pages, Panels, Components et contrat Rendering |
| `Sources/Platforms/` | Mac, Windows et Linux : Rendering natif, System et ponts C propres |
| `Sources/App/`, `Launcher/`, `CLI/`, `Helpers/`, `CLibraries/` | Assemblage, lanceur portable, CLI, helper et bibliothèques C partagées sous `Sources/` |
| `Plugins/` | Plug-ins livrés et modèle |
| `Resources/` | Sources des assets, dont les formats livrés sont générés |
| `Tests/` | Tests de Logic et des Kits ; tests visuels plus tard |
| `Tools/` | Build, Packaging, Checks, Benchmarks, Vendor et Site |
| `Docs/` | Documentation de l'app ; le Journal reste hors du dépôt |

L'apparence est écrite une fois dans UI, avec les décisions dans Logic et les valeurs dans MacTheme. Chaque OS fournit son rendu natif et son intégration système. SwiftCrossUI reste utilisé actuellement mais ne fait pas partie de la cible à long terme.

### Chemins actuels

| Dossier | Rôle |
|---|---|
| `iPod Pro Max/App/` | Entrée de l’application et composition des écrans |
| `iPod Pro Max/UI/` | Interface et composants natifs par plateforme |
| `iPod Pro Max/Library/` | Lecture et indexation de la bibliothèque |
| `iPod Pro Max/Platforms/` | Intégration système et suivi des appareils |
| `iPod Pro Max/Resources/` | Icônes et ressources |
| `Sources/` | Modules partagés : iPodKit, MediaKit, DeviceKit, CWinDevices et CLI |
| `Tests/` | Tests des modules partagés |
| `Tools/Build/` | Compilation, lancement et correctifs SwiftCrossUI |
| `Tools/DbTest/`, `Tools/GpodCheck/`, `Tools/FFmpeg/` | Diagnostics et outils média |
| `Docs/` | Documentation et vault Obsidian |
| `Refs/` | Liens, ancienne app SwiftUI, site d’origine et diagnostics conservés |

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

`iPod_Control/` et `iPod Pro Max/Persistent Data/` (réglages partagés par les 3 OS) sont conservés d’un build à l’autre. Ce qu’on veut simplement retrouver sur l’iPod va dans `Distribution/iPod Root/`. Disposition : [Sur l’iPod](Docs/Données/Sur%20l'iPod.md).

Les scripts résolvent les dépendances et appliquent les correctifs SwiftCrossUI avant de compiler. Les exécutables s’appellent `iPodProMaxApp` (interface) et `ipodpromax` (CLI), pour éviter une collision sur les disques insensibles à la casse.

```sh
swift build --product ipodpromax
swift test
.build/debug/ipodpromax list
```

Détails : [application SwiftCrossUI](Docs/Architecture/Application%20SwiftCrossUI.md). Les étapes intermédiaires (ffmpeg, icônes, logs, build de chaque OS) vont dans `.build-work/`, l’iPod dans `Build/`, les ressources privées restent dans `iPod Pro Max/Resources/Local/`. Ces dossiers sont ignorés par Git.

## État fonctionnel

L’interface propose une barre de médias, une navigation musicale secondaire (ajouts récents, chansons, artistes, albums et playlists), des tables à pochettes et une grille d’albums virtualisées. Le lecteur flottant conserve une file issue de l’ordre affiché, avec précédent/suivant, aléatoire, répétition, volume et waveform analysée en arrière-plan. La lecture utilise AVPlayer sur Mac, MediaPlayer sur Windows et GStreamer sur Linux. Voir [interface verre et lecture](Docs/Interface/Interface%20verre%20et%20lecture.md) pour les choix techniques et les mesures.

La page appareil lit les informations et permet l’éjection. La sélection multiple de chansons ou d’artistes (Cmd/Ctrl-clic et Shift-clic) et leur dépôt sur un iPod lancent un transfert en ajout uniquement, sans supprimer les autres pistes, playlists ou pochettes. Sync complet (avec crochets par piste), Import et Forget restent à connecter. Les données de l’app restent sur l’iPod : `known_hosts.json`, caches de bibliothèque par hôte, pochettes, conversions et préférences. Seuls les médias accessibles apparaissent ; les dossiers sources restent mémorisés même indisponibles. Le lanceur exécute directement l’app depuis l’iPod. Le noyau portable fournit aussi une CLI.

L’ancienne application macOS SwiftUI a été retirée du dépôt ; sa dernière version, projet Xcode compris, reste dans l’historique (commit `9461a18`, dossier `Refs/SwiftUI/`). L’application principale se compile avec `Tools/Build/build.sh`.

## Documentation et suite

Ouvrir `Docs/` dans Obsidian. Les anciennes phases et décisions documentent l’évolution du projet ; elles ne constituent pas une nouvelle liste de tâches. La vision finale et le prochain GitHub Project seront définis avec le propriétaire après ce rangement.

## Licence et origine

MIT — voir [LICENSE](LICENSE). Le code issu du projet de Stephen Robles conserve ses mentions d’origine. iPod est une marque d’Apple ; ce projet n’est ni affilié à Apple ni approuvé par Apple.
