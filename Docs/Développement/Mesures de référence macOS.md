# Mesures de référence macOS

Ce document consigne les valeurs de référence relevées sur macOS avant les optimisations ou la réarchitecture, ainsi que les commandes reproductibles pour refaire ces mesures plus tard sur la même base.

## Contexte de la mesure

- **Date** : 13 décembre 2026
- **Commit** : `58c75ea` (`58c75ea7ac9f7e8eda43f329f1c1a02218a45f2e`)
- **Machine** : MacBook (Apple M1 Max, 10 cœurs/threads, 64 Gio de RAM)
- **Système** : macOS 15.7.1 (`24G231`)
- **Outils** : Xcode 16.4 (`16F6`), Apple Swift `6.1.2`
- **Périmètre** : application macOS uniquement (build Release universel `arm64` + `x86_64`), exécutée sur le dossier `Build/` neuf du worktree (`1` iPod simulé vide et bibliothèque locale vide).

> [!NOTE]
> Pendant la phase de téléchargement et de résolution du build à froid, un autre chantier (`rearchitecture`) compilait aussi sur la machine. Les mesures suivantes (build après petite modification, tailles et démarrage) ont été relevées ensuite sur une machine au repos.

## Comment relancer les mesures

Tout est regroupé dans `Tools/Benchmarks/run.sh`, qui appelle `Tools/Build/build.sh mac` sans le modifier et remet les sources exactement à l'identique à la fin :

```sh
# Série complète (nettoie tout, compile à froid, teste une petite modif, mesure la taille et le démarrage)
./Tools/Benchmarks/run.sh

# Variantes utiles :
./Tools/Benchmarks/run.sh --keep-downloads   # garde les archives yt-dlp/deno et ffmpeg déjà téléchargées
./Tools/Benchmarks/run.sh --skip-cold        # saute le build à froid et mesure modif + taille + démarrage
./Tools/Benchmarks/run.sh --runs 5           # change le nombre d'essais de démarrage (4 par défaut)
```

Les journaux détaillés et les résultats JSON sont enregistrés dans `.build-work/benchmarks/` (ignoré par git).

---

## 1. Temps de build (`Tools/Build/build.sh mac`)

### Build à froid (depuis zéro)

Dossiers supprimés avant lancement : `.build`, `.build-x86_64`, `.build-work`, `Build`, `Plug-ins/*/bin`, `Plug-ins/yt-dlp/vendor`, `Tools/FFmpeg/.cache`.

| Étape | Durée | Part |
|---|---:|---:|
| Téléchargement `yt-dlp` + `deno` + création des icônes | 435,5 s (7 min 15 s) | 16,6 % |
| Résolution et téléchargement des dépendances Swift (`.build` + `.build-x86_64`) | 1 381,2 s (23 min 01 s) | 52,8 % |
| Compilation Swift Release (`arm64` + `x86_64`, app + CLI + 4 plug-ins) | 452,6 s (7 min 33 s) | 17,3 % |
| Téléchargement et compilation `ffmpeg` 8.1 (`arm64` + `x86_64` + `lipo`) | 340,1 s (5 min 40 s) | 13,0 % |
| Assemblage final (`lipo`, signatures, plug-ins, `Build/`) | 7,6 s | 0,3 % |
| **Total à froid** | **2 617,0 s (43 min 37 s)** | **100 %** |

À retenir :
- **La partie purement compilation + assemblage dure ~13 min 20 s** (`452,6 s` Swift + `340,1 s` FFmpeg + `7,6 s` assemblage).
- **Les ~30 minutes restantes viennent du réseau et de SwiftPM** : le cache local de `swift-cross-ui` avait un verrou manquant (`maintenance.lock`), ce qui a forcé deux clones complets depuis GitHub (pour `arm64` et `x86_64`).

### Build après une petite modification

Modification d'une ligne privée dans `iPod Pro Max/App/LaunchReadiness.swift` (puis remise à l'état initial, avec vérification `git diff --quiet`).

| Essai | Série 1 | Série 2 (CPU au repos) |
|---|---:|---:|
| Ajout de la petite modification (`build.sh mac`) | 108,9 s (1 min 49 s) | 97,4 s (1 min 37 s) |
| Retour au fichier d'origine (`build.sh mac`) | 94,0 s (1 min 34 s) | 87,5 s (1 min 28 s) |

En mode Release, une petite modification dans le module principal `iPodProMaxApp` recompile tout ce module pour les deux architectures (`arm64` et `x86_64`) et réassemble le bundle, soit environ **1 min 30 s à 1 min 45 s** (sans recompiler `ffmpeg` ni les dépendances).

---

## 2. Taille de l'app Mac par composant

Mesure exacte en octets sur `Build/iPod Pro Max/Applications/macOS/iPod Pro Max.app` (`1 Mio = 1 048 576 o`, `1 Mo = 1 000 000 o`).

| Composant | Taille | Part du `.app` | Détail architectures (`arm64` / `x86_64`) |
|---|---:|---:|---|
| `Contents/MacOS/iPodProMaxApp` | 63,58 Mio (66 672 848 o) | 61,0 % | `arm64` : 31,01 Mio / `x86_64` : 32,56 Mio |
| `Contents/Resources/DeviceIcons` (277 fichiers) | 20,21 Mio (21 193 666 o) | 19,4 % | — |
| `Contents/MacOS/ffmpeg` | 12,27 Mio (12 862 928 o) | 11,8 % | `arm64` : 5,14 Mio / `x86_64` : 7,11 Mio |
| `Contents/MacOS/FAT32LabelHelper` | 5,81 Mio (6 091 952 o) | 5,6 % | `arm64` : 2,84 Mio / `x86_64` : 2,95 Mio |
| `Contents/Resources/AppIcon.icns` | 1,29 Mio (1 348 471 o) | 1,2 % | — |
| `Contents/MacOS/libswift_Concurrency.dylib` | 1,07 Mio (1 124 624 o) | 1,0 % | `arm64` : 538,3 Kio / `x86_64` : 539,1 Kio |
| `Contents/_CodeSignature` | 79,2 Kio (81 059 o) | 0,1 % | — |
| `Contents/Info.plist` + `LaunchDaemons` plist | 1 377 o | < 0,1 % | — |
| **Total `iPod Pro Max.app` (285 fichiers)** | **104,31 Mio (109 376 925 o)** | **100 %** | Espace disque (`du -sk`) : 107 428 Kio |

### Autres livrables macOS dans `Build/iPod Pro Max/` (hors `.app`)

L'iPod portatif embarque aussi l'outil en ligne de commande et les plug-ins à côté de l'app :

| Dossier | Taille | Détail |
|---|---:|---|
| `Command Line/macOS/` | 32,41 Mio (33 980 512 o) | `ipodpromax` (19,07 Mio) + `ffmpeg` (12,27 Mio) + `libswift_Concurrency.dylib` (1,07 Mio) |
| `Plug-ins/soulseek/` | 8,68 Mio (9 105 645 o) | Binaire du plug-in + métadonnées |
| `Plug-ins/spotify/` | 8,23 Mio (8 632 378 o) | Binaire du plug-in + métadonnées |
| `Plug-ins/youtube-music/` | 7,70 Mio (8 076 918 o) | Binaire du plug-in + métadonnées |
| `Plug-ins/yt-dlp/` | 214,57 Mio (224 988 908 o) | Binaire Swift `yt-dlp-plugin` (6,87 Mio) + outils tiers `vendor/` (**207,69 Mio** : `yt-dlp` 35,73 Mio, `deno` arm64 77,74 Mio, `deno` x64 94,22 Mio) |

---

## 3. Temps de démarrage (macOS)

Mesuré sur le binaire compilé en Release (`iPodProMaxApp --portable-root <worktree>/Build`) via la sonde `Tools/Benchmarks/launch_probe.swift` qui observe l'apparition et la taille des fenêtres dans macOS (`CGWindowListCopyWindowInfo`) et la sortie `[app] iPods:` sur `stderr`.

### Mode normal (avec animation d'ouverture) — 4 essais

| Étape observée | 1er lancement | Médiane (4 essais) | Min – Max |
|---|---:|---:|---:|
| 1re fenêtre visible (carré de verre 260×260) | 995,7 ms | **916,5 ms** | 894,3 – 995,7 ms |
| Détection initiale iPod (`[app] iPods:`) | 947,1 ms | **876,4 ms** | 867,3 – 947,1 ms |
| Début de l'agrandissement | 1 657,1 ms | **1 624,6 ms** | 1 614,1 – 1 657,1 ms |
| Fenêtre complète stable (`1100×700`) | 2 198,3 ms | **2 168,8 ms** | 2 159,5 – 2 198,3 ms |

*(Remarque : lors d'une première série avec la version initiale de la sonde, 1 essai sur 4 avait dépassé le délai de détection de visibilité à l'écran alors que le processus et le log iPod étaient bien démarrés ; sur la série finale de 4 essais avec détection stabilisée, 4/4 ont abouti normalement.)*

### Mode sans panneau d'animation (`IPPM_NO_LAUNCH_PANEL=1`) — 4 essais

| Étape observée | 1er lancement | Médiane (4 essais) | Min – Max |
|---|---:|---:|---:|
| Fenêtre complète visible (`1100×700`) | 658,2 ms | **659,8 ms** | 656,1 – 663,8 ms |
| Détection initiale iPod (`[app] iPods:`) | 777,7 ms | **773,5 ms** | 744,2 – 782,3 ms |

La différence entre **~0,66 s** (sans animation) et **~2,17 s** (avec animation) correspond à l'animation d'ouverture volontaire (`MacLaunchTransition` : fondu du carré et de l'icône, pause, puis agrandissement de la fenêtre).

---

## 4. Ce qui n'a pas pu être mesuré ici

- **Démarrage sur une vraie bibliothèque chargée et un iPod réel** : interdit pendant cette campagne pour ne pas toucher au `Build/` du checkout principal ni lire/écrire sur un iPod physique. Les chiffres ci-dessus mesurent l'app sur le `Build/` neuf du worktree (bibliothèque vide, 1 iPod simulé vide).
- **Fin du fondu du voile de verre après agrandissement** : après que la fenêtre atteint `1100×700` (~2,17 s), `MacLaunchTransition` retire son voile en 0,35 s. Cet événement interne ne peut pas être observé de l'extérieur via `CGWindowListCopyWindowInfo` sans modifier le code source de l'app.
- **Lancement par `LAUNCHER.bat` / Finder (`open`)** : la sonde lance directement l'exécutable du bundle pour suivre son PID exact et n'arrêter que l'instance lancée par la mesure.
- **Build après modification d'un module partagé (`iPodKit`) ou build à froid sans réseau (`--keep-downloads`)** : seul l'impact d'une modification dans `iPodProMaxApp` a été mesuré en incrémental.
- **Builds Debug (`run-mac.sh`), Windows et Linux** : hors périmètre de cette référence V1 macOS.
