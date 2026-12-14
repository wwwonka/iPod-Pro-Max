# iPod Pro Max

**L’application macOS moderne pour retrouver les classiques d’iTunes sur les iPod classiques.**

iPod Pro Max découvre les iPod connectés, parcourt votre bibliothèque, synchronise les chansons et playlists, et conserve les données importantes sur l’appareil. Son interface en verre native est conçue pour macOS.

<p align="center">
  <img src="Refs/Site/public/img/music.png" alt="Bibliothèque musicale dans iPod Pro Max" width="880">
</p>

<p align="center">
  <img src="Refs/Site/public/img/device.png" alt="Page de synchronisation d’un iPod" width="880">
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

La racine du dépôt contient un `Package.swift` Swift partagé. Les sources publiques sont organisées ainsi :

| Emplacement | Rôle |
|---|---|
| `iPod Pro Max/` | Entrée de l’app macOS et vues SwiftCrossUI |
| `Sources/` | iPodKit, MediaKit, DeviceKit, PluginKit et la CLI |
| `Tests/` | Tests des modules Swift |
| `Tools/Build/` | Compilation et lancement macOS |
| `Tools/DbTest/` | Benchmarks et diagnostics de bibliothèque |
| `Docs/` | Architecture, décisions, spécifications et feuille de route |

Compiler et tester :

```sh
swift build --product iPodProMaxApp
swift build --product ipodpromax
swift test
Tools/Build/build.sh mac --run
```

La documentation développeur vit dans [Docs](Docs/) et sera progressivement mise à disposition dans le Wiki GitHub.

## Fonctionnement

iPod Pro Max utilise les formats iTunesDB et les structures de données nécessaires aux iPod classiques. Le noyau est écrit en Swift et les intégrations système restent séparées de la logique métier.

Le travail lourd est parallèle, les mises à jour d’interface sont regroupées et l’application ne lance aucun timer ni sondage lorsque rien ne lui est demandé.

## Licence

Le projet est distribué sous licence MIT. Voir [LICENSE](LICENSE).

iPod est une marque d’Apple. iPod Pro Max n’est ni affilié à Apple ni approuvé par Apple.
