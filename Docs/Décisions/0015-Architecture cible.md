# 0015 — Architecture cible

- **Statut** : décisions du propriétaire, 2026-12-13 ; mise en œuvre progressive.
- **Portée** : organisation et frontières du dépôt, rendu, ordre de migration et vérification. Les décisions ci-dessous priment sur la synthèse et le second avis du même jour.

## Décisions

La V1 est **macOS uniquement** et comprend la **sync complète**. Jusqu'à nouvel ordre, on construit et teste seulement sur Mac. Windows et Linux sont prévus dans l'organisation et portés après la V1.

L'identité visuelle est strictement la même sur tous les OS, fenêtres, menus et dialogues compris : l'app a une apparence Mac partout. Le rendu utilise les outils natifs de chaque OS avec nos valeurs : **AppKit et Core Animation** sur Mac, **WinUI** sur Windows et **GTK 4** sur Linux. SwiftCrossUI reste présent pendant la transition mais ne fait pas partie de la cible à long terme.

Une décision ne s'écrit qu'une fois. **Logic** contient l'état, les règles, les actions et les textes, sans framework d'interface, avec des tests. **MacTheme** contient les valeurs visuelles. **UI** décrit une seule fois l'apparence de chaque partie et s'appuie sur le contrat **Rendering**. Chaque plateforme fournit les outils de dessin qui réalisent ce contrat et son intégration système. Pour la V1, une vue Mac peut garder de l'AppKit direct dans UI ou Platforms/Mac, si les décisions sont dans Logic et les valeurs dans MacTheme.

Le Journal (leçons et pérégrinations) vit **hors du dépôt**. `Docs/` contient la documentation de l'app. L'iPod simulé et la bibliothèque de test restent dans le `Build/` du checkout principal.

## Organisation cible

Les noms ci-dessous sont une destination, pas une affirmation que les déplacements sont déjà faits. Ne créer aucun dossier vide. Les modules Swift ont des noms uniques, par exemple `AppLogic` et `AppUI`, et leurs chemins sont explicites dans `Package.swift`.

Un dossier ne devient pas nécessairement un module Swift pendant son déménagement : conserver les frontières de compilation actuelles jusqu'à une extraction séparée. Une vue AppKit propre à une partie peut rester dans `UI/` près de cette partie ; `Platforms/Mac/` accueille les outils de rendu et les intégrations système réutilisables. Garder les noms de cibles et de ponts existants lors des déplacements. Préserver d'abord les chemins et modes de chargement des ressources livrées ; leur déduplication est distincte.

```text
Sources/
  Kits/          iPodKit  MediaKit  DeviceKit  PluginKit
  Logic/         Library/  Playback/  Sync/  Devices/  Install/  Navigation/  Sections/
  UI/            MacTheme/  AppShell/  Pages/  Panels/  Components/  Rendering/
  Platforms/     Mac/  Windows/  Linux/ : Rendering/ et System/, plus ponts C propres
  App/           entrée et assemblage de la plateforme
  Launcher/      lanceur invisible copié sur l'iPod
  CLI/           ipodpromax
  Helpers/       FAT32LabelHelper
  CLibraries/    CZlib  CSockets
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

**Écart à résoudre avant la validation des lots :** actuellement, `build.sh mac --run` assemble et ouvre le `Build/` du worktree ; il ne prend pas en compte `IPPM_PORTABLE_ROOT` pour choisir la racine du lancement. `run-mac.sh` peut lancer le debug avec la racine principale. La vérification du build empaqueté sur la bibliothèque principale doit donc être rendue possible sans remplacer ni supprimer les données de ce Build.

La sélection Installed ou Portable est indépendante de la plateforme. Les modalités d'intégration des racines et des données existantes doivent préserver le comportement pendant les déplacements.

## Relations avec les décisions précédentes

- **0002** : remplacée quant à SwiftCrossUI comme cible définitive ; le code actuel l'utilise encore pendant la transition.
- **0003** : remplacée quant au backend et à l'apparence : WinUI sur Windows, GTK 4 sur Linux, identité Mac stricte partout.
- **0008** : complétée quant à la place de PluginKit et des plug-ins. Son statut proposé et ses autres décisions restent inchangés.
- **0014** : prolongée : logique, valeurs et apparence sont écrites une fois ; le contrat de dessin est réalisé par chaque OS. Les vues Mac existantes peuvent rester en AppKit direct pendant la transition. PageSpec et le rendu actuel continuent de fonctionner pendant le déménagement.
