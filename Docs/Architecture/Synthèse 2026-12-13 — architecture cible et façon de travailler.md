# Synthèse du 2026-12-13 : architecture cible et façon de travailler

> **Statut : proposition, rien n'est encore implémenté.** Ce document résume une longue discussion entre le propriétaire du projet et Claude. Il sert de base à un **second avis** par un autre agent, avant toute restructuration.

## 1. Le projet en une phrase

iPod Pro Max est une app de bureau (macOS, puis Windows et Linux) qui gère une bibliothèque musicale et la synchronise avec des iPod classiques. Elle reste **fidèle au pixel près au langage visuel d'Apple sur les trois OS**, et fait de l'iPod l'appareil polyvalent et portable qu'il aurait toujours dû être : l'app peut même **vivre sur l'iPod** et s'ouvrir sur n'importe quel ordinateur.

Le nom vient d'un fork d'un projet beaucoup moins ambitieux. On le garde pour l'instant, et le propriétaire envisage de contacter l'auteur original.

## 2. Contraintes non négociables

- **Mac seulement jusqu'à la V1** : on peaufine l'expérience Mac jusqu'à satisfaction. Windows et Linux viennent ensuite.
- **Une modification, trois OS. Jamais de triple écriture.** Un changement fait et testé sur Mac doit valoir pour Windows et Linux sans y toucher, et sans glitch.
- **Fidélité visuelle Apple au pixel près sur les trois OS.** Les icônes et ressources Apple peuvent être reprises : l'usage est personnel, pas une distribution commerciale.
- **Performance** : ultra léger, ultra réactif, aucun travail au repos (voir AGENTS.md). L'app livrée doit être **petite**.
- **Intelligibilité** : un nouveau venu, humain ou agent, doit comprendre le dépôt au premier coup d'œil, et un agent doit trouver le bon fichier sans fouiller (économie de tokens).
- **Agnostique de l'agent** : le propriétaire utilise **Orca** avec plusieurs agents (Claude Code, Codex et d'autres). Tout ce qui décrit l'équipe et les méthodes doit être lisible par n'importe quel agent, pas seulement par Claude Code.

## 3. État actuel, mesuré

- **`iPod Pro Max/UI/`** : 106 fichiers **à plat**, où se mélangent du code Mac, GTK, WinUI et partagé. Plusieurs fichiers dépassent 2 000 lignes (`App.swift` 2 825, `TrackTable.swift` 2 274, `AlbumPageMac.swift` 2 114, `MetadataEditorMac.swift` 5 529).
- **Des concepts sont dupliqués**, et chaque copie dérive :
  - 3 lignes de chanson différentes, dont deux classes privées nommées `SongCell` ;
  - environ 9 copies du chargement des pochettes (cache, placeholder, fondu) ;
  - 2 implémentations de l'état vide, avec des conditions différentes, ce qui cause des bugs visibles ;
  - 2 pages de détail d'album ;
  - 2 barres de colonnes, dont une seule triable ;
  - 3 menus contextuels de chanson écrits à la main ;
  - un dossier de playlists qui s'ouvre en grille ou en page selon le chemin.
- **Des décisions se cachent dans les fichiers Mac** (par exemple, quel indicateur afficher sur une ligne). C'est la cause de la future triple écriture.
- **Un contre-exemple réussi existe** : le LCD. `Sources/Kits/MediaKit/PlayerLCDPresentation.swift` décide et il est testé ; `PlayerLCDContentMac.swift` ne fait que dessiner.
- **Les tests** n'importent que les Kits, jamais l'app. Les règles qui vivent dans l'app ne sont donc pas testées.
- **La taille de l'app Mac est de 106 Mo** :
  - le binaire fait 63 Mo et n'est **pas strippé** (36 Mo une fois strippé ; il est universel Intel + ARM, ce qu'on garde) ;
  - `DeviceIcons` fait 21 Mo, chaque icône étant en double (`Originals/` et `PNG/`) ;
  - ffmpeg fait 12 Mo, `FAT32LabelHelper` 5,8 Mo, les `.icns` 2,9 Mo ;
  - objectif : environ 50 Mo.
- **Le build est lent** : `build.sh` compile toujours en release, pour deux architectures, sur un seul gros module, et refait tout l'emballage.
- **Les ADR concernés** : 0002 (SwiftCrossUI), 0003 (GTK et thème Mac), 0006 (noyau portable), 0007 (app entièrement portable), 0008 (plug-ins hors processus), 0014 (pages décrites une fois, rendues en natif).

## 4. Architecture de code proposée

Trois couches pour toute partie de l'interface :

| Couche | Rôle | Partagée ? |
|---|---|---|
| **Logic** | ce que l'app sait et décide : quoi afficher, quand, quel texte. Aucun framework d'interface. Testée. | oui |
| **Theme** | le langage visuel Apple en valeurs : tailles, couleurs clair/sombre, polices, rayons, courbes et durées d'animation, symboles. Sur Mac, il renvoie aux valeurs du système ; sur Windows et Linux, il **fournit** les valeurs de macOS. | oui |
| **UI** | chaque vue, écrite **une seule fois**, qui dessine à travers le Renderer | oui |
| **Renderer** | une dizaine de primitives de dessin (calques, image, texte, symbole, animation, survol, clic, glisser, fenêtre, menus), implémentées **une fois par OS** : Core Animation, GTK, WinUI Composition. Il ne connaît aucune fonctionnalité. | non, un par OS |

Le principe : **le nombre de fichiers propres à un OS ne grandit pas avec le nombre de fonctionnalités.** Ajouter une fonctionnalité ne touche jamais un Renderer.

Les **contrôles de saisie de texte** (champs, recherche, IME) et l'accessibilité restent natifs, parce que les redessiner coûte trop cher. Tout le reste est dessiné.

Ce que ça change aux décisions existantes : l'ADR-0014 est prolongé, mais sa phrase « les grilles et listes restent des composants natifs par plateforme » est renversée. SwiftCrossUI (ADR-0002) ne servirait plus qu'à la coque, voire disparaîtrait.

**Le pilote proposé** : la **Collection page** (album, playlist, playlist abonnée, dossier : un seul concept), puis la **Song row** avec son **Interactive album art** (pochette, voile, ▶, barres), puis la **Cover artwork** (chargement sans saut, fondu seulement si l'image change).

## 5. Arborescence proposée

```
iPod-Pro-Max/
├─ README.md  AGENTS.md  GLOSSARY.md  Package.swift
├─ Sources/
│  ├─ Kits/        iPodKit  MediaKit  DeviceKit  PlaybackKit (nouveau)  PluginKit
│  ├─ Bridges/     CZlib  CSockets  CMacAuth  CWinDevices  CGStreamer   (ponts vers du C)
│  ├─ App/
│  │  ├─ Main/     App.swift : le point d'entrée
│  │  ├─ Logic/    Library/ Playback/ Sync/ Devices/ Navigation/ Install/
│  │  ├─ Theme/
│  │  ├─ UI/       Shell/ (Rail, Toolbar [LCD, Playback, Search], Sidebar, Content [GridPage,
│  │  │            ListPage, BrowsePage, CollectionPage]) · Windows/ (Onboarding, Settings,
│  │  │            MetadataEditor) · Common/ (Artwork, EmptyState, boutons…)
│  │  └─ Renderer/ Core/ Mac/ Gtk/ WinUI/
│  ├─ Launcher/    le lanceur invisible copié sur l'iPod (mode Portable)
│  ├─ Helpers/     FAT32LabelHelper
│  └─ CLI/         ipodpromax
├─ Plugins/        Spotify  YouTubeMusic  Soulseek  yt-dlp  Template
├─ Resources/      Icons/  DeviceIcons/  Images/  Sounds/  Fonts/  (une source par asset ;
│                  le build génère .icns, .ico, .png)
├─ Tests/          miroir de Sources/ et de Plugins/ (AppLogicTests en priorité)
├─ Tools/          Build/  Packaging/  Checks/  Benchmarks/  Vendor/ (FFmpeg…)  Site/
├─ Docs/           la documentation de l'app → site HTML (double-clic local + GitHub Pages)
└─ Journal/        les pérégrinations : leçons, recherches, mesures (privé, jamais publié)
```

- Les **dossiers** s'appellent `App/Logic`, `App/UI`…
- Les **modules** Swift gardent des noms uniques : `AppLogic`, `AppUI`, `AppTheme`, `RendererMac`…
- **`Tools/`** suit une règle simple : ce que l'utilisateur final ne reçoit jamais.

## 6. Les modes d'exécution

Il y a deux axes indépendants :
1. **Quel OS ?** C'est ce que règle le Renderer.
2. **D'où tourne l'app ?** C'est ce que règle Logic/Install, avec `PortableRoot` et l'ADR-0007.

Deux modes :
- **Installed** : l'app est installée sur l'ordinateur.
- **Portable** : l'app vit sur l'iPod, avec un lanceur invisible et une icône personnalisée à la racine.

L'interface pourra dire « On This Computer / On iPod ».

Dans les deux modes, l'action **« Install on iPod… »** copie l'app et le lanceur sur un iPod qui ne l'a pas encore. Une **OnboardingWindow** la propose à la première ouverture.

## 7. Plug-ins

- **PluginKit** est le contrat commun : manifeste, protocoles, registre, JSON-RPC, empaquetage. Il existe déjà.
- **`Plugins/`** contient ceux qu'on livre, plus un `Template/`. Ils tournent hors processus (ADR-0008), donc on peut en ajouter un sans recompiler l'app.
- **Objectif** : un agent écrit un plug-in à partir d'**un seul prompt**, grâce à :
  - un contrat documenté ;
  - le Template ;
  - `PluginCLI` pour tester sans l'app ;
  - un skill dédié.
- **Distribution** : un seul fichier par plug-in (par exemple `.ipmplugin`), avec une icône de document copiée de **l'icône Apple de bundle ou plug-in** (le bloc isométrique façon Lego), et le badge du plug-in posé dessus. Un double-clic l'installe.

## 8. Build, vitesse, confiance

- **Mode développement** : debug, une seule architecture, sans emballage. Un petit changement doit passer de plusieurs minutes à quelques secondes. C'est à mesurer.
- **Build de livraison** : release, universel, strippé, avec un **budget de taille** qui fait échouer le build s'il est dépassé.
- **Hot reload** :
  - **InjectionIII** remplace le code modifié dans l'app ouverte ;
  - le **Theme** est rechargé à chaud depuis un fichier, en mode dev seulement, sur un événement, sans polling ;
  - un **Atelier** (l'équivalent de Storybook) affiche chaque vue seule, dans tous ses états.
- **Confiance multi-OS** :
  - **GitHub Actions** construit et teste les 3 OS en parallèle à chaque push ;
  - plus tard, des **captures de référence** comparées au pixel près entre les OS ;
  - Parallels n'est plus nécessaire pour vérifier ;
  - Docker n'aide que pour Linux (sur Mac, c'est une VM, et Windows est impossible en conteneur).

## 9. Documentation

- **`Docs/`** est la documentation de l'app, en Markdown. Elle est générée en **site HTML pur** : `Docs/index.html` s'ouvre par double-clic, hors ligne, et le même site est publié sur **GitHub Pages** (le site est public, le dépôt reste privé avec GitHub Pro étudiant).
- **`Journal/`** contient les leçons (`/teach`), les recherches et les brouillons. Il n'est jamais publié et reste privé si le dépôt devient public.
- **Pas de Wiki GitHub** : ce serait une deuxième copie de la doc.
- **GLOSSARY.md** est révisé en deux niveaux :
  - mots de tous les jours : Kit, Logic, UI, Theme, Renderer, Shell, Rail, Toolbar, Sidebar, Content, Grid/List/Browse/Collection page, Window, Installed/Portable ;
  - mots d'architecte : triple écriture, deletion test, bon découpage.

## 10. GitHub

- **Réactiver les Issues** : les skills de Matt Pocock en dépendent, et elles s'affichent dans le Project.
- **Une PR par worktree**, même en solo. C'est là que la revue écrit son compte rendu.
- **Releases** pour chaque version, **Actions** pour la CI et la publication du site.
- **Copilot**, dont le quota d'écriture de code est vite épuisé, est cantonné à l'administration GitHub : relecture des PR, notes de version, tri et étiquetage des Issues.

## 11. L'équipe d'agents

- **Agnostique** : chaque rôle est un fichier Markdown dans le dépôt (par exemple `.agents/team/<rôle>.md`), référencé par `AGENTS.md`, que lisent Claude Code, Codex, Cursor et les autres. Les skills vivent au format ouvert `SKILL.md`, déjà utilisé par Orca (`~/.agents/skills`).
- **Les rôles** (noms à finaliser : le propriétaire veut des noms de métier plus évocateurs et explicites) :

| Rôle provisoire | Expertise | Philosophie / références |
|---|---|---|
| Project Manager | découper, ordonner, tenir le Project et les Issues | *Shape Up*, *The Mythical Man-Month* |
| Backend Engineer | Kits, Logic, performance, tests | Ousterhout, *A Philosophy of Software Design* |
| Frontend Engineer | UI, Renderer, Atelier, animations | Humble Object (Fowler), WWDC Core Animation |
| Designer | Theme, fidélité au pixel près | Dieter Rams, Apple Human Interface Guidelines |
| Janitor | revue, nettoyage, docs, commentaires, commit, push, PR | *Refactoring* (Fowler) |

- **Skills** : ceux de Matt Pocock (`mattpocock/skills`), dont plusieurs sont déjà installés (`teach`, `grilling`, `codebase-design`, `domain-modeling`, `improve-codebase-architecture`). Il faut y ajouter `to-spec`, `to-tickets`, `implement`, `tdd`, `code-review`, `pr`, `writing-for-agents`, `handoff` et `retro`.
- **Fin de worktree** : un skill de clôture, au nom à trouver, qui enchaîne revue, corrections, tests, build et budget, docs et commentaires, entrée de Journal, commit, push, PR, fusion et carte terminée.
- **Façon de travailler** : le propriétaire travaille **toujours dans des worktrees Orca**. Les agents parallèles exigent d'abord la nouvelle arborescence (un dossier par partie), sinon ils se marchent dessus.

## 12. Ordre proposé

1. Le mode développement du build : le gain quotidien le plus immédiat.
2. Les fondations écrites : ADR « Architecture cible », glossaire, README, AGENTS.md, fiches de l'équipe, réactivation des Issues.
3. Les gains de taille : strip, icônes en un seul exemplaire.
4. Le déménagement mécanique vers l'arborescence cible, sans changement de comportement.
5. Le pilote Collection page, puis Song row et Cover artwork, avec Logic testée.
6. L'Atelier, InjectionIII, le Theme à chaud.
7. Le site de documentation, GitHub Actions sur 3 OS, la publication sur Pages.
8. Après satisfaction du Mac : les Renderers Gtk et WinUI, et les captures de référence.

## 13. Questions encore ouvertes

- Les noms définitifs des rôles d'agents et du skill de clôture.
- Le Renderer maison face aux options existantes (SwiftCrossUI étendu, Skia, autre) : coût réel, risques, et ce qu'on perd en natif (accessibilité, défilement, saisie).
- Les polices et symboles Apple sur Windows et Linux : faisabilité technique de la reprise à l'identique.
- Le déménagement en un seul gros commit ou progressif.
- Le Kit de lecture audio (PlaybackKit) : son périmètre exact.
- Les budgets chiffrés : taille, temps de démarrage, temps de build incrémental.
