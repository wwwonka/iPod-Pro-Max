# iPod Pro Max — portable et multiplateforme

Plan directeur pour faire d'iPod Pro Max une app qui **vit sur l'iPod**, se lance depuis **n'importe quel Mac, PC Windows ou Linux**, garde un **look Mac partout**, et reste aussi rapide qu'aujourd'hui. Une seule base de code Swift qui sait se compiler pour les trois OS.

> Statut au 2026-10-30 : SwiftCrossUI est l’application principale dans `iPod Pro Max/`, compilée depuis le package racine. L’ancienne application SwiftUI a été retirée du dépôt (dernière version dans le commit `9461a18`). La vision finale et le prochain GitHub Project restent à définir avec le propriétaire. Les phases ci-dessous conservent le plan historique.

> Noyau portable et CLI en place (voir [[Package Swift]]). Avancement : [GitHub Project](https://github.com/users/wwwonka/projects/5). Ce vault s'ouvre dans Obsidian via « Open folder as vault » sur `Docs/`.

## Commencer ici
- [[Vision]] : objectifs, contraintes, principes de performance
- [[Phases]] : la feuille de route, avec estimation et critères de sortie
- [[Risques]] : ce qui peut faire dérailler le projet
- [[Historique des décisions]] : du plan d'origine au plan actuel, et les options écartées

## Architecture

- [[Lecteur et session média]] : PLR1–19, responsabilités, file, analyse/cache et intégrations système
- [[Corrections de revue du lecteur]] : résolutions, carte du code, mesures et protocole de validation
- [[Revue du lecteur novembre 2026]] : constats sourcés, reproductions et limites des vérifications
- [[Modules]] : découpage du code en packages
- [[Plug-ins]] : architecture des plug-ins hors processus et protocole JSON-RPC 2.0
- [[YouTube Music et import de comptes]] : InnerTube, import multi-playlists, vidéos vs albums et persistance de session Web
- [[Compilation multiplateforme]] : un `Package.swift`, trois OS
- [[MediaKit]] : tags, pochettes, transcodage (rapide sur Mac, portable ailleurs)
- [[DeviceKit]] : détection d'iPod, numéro de série USB, éjection
- [[Renommer un volume FAT32]] : résultats des essais et piste de renommage différé à l’éjection
- [[Package Swift]] : ce qui est en place, comment compiler et tester sur les 3 OS, mesures
- [[CLI ipodpromax]] : synchroniser un iPod en ligne de commande, sur les 3 OS
- [[Sync musicale portable]] : sélection par iPod, transfert miroir multi-hôtes, lots et reprise
- [[feature-lyrics]] : pipeline paroles, chaîne de fournisseurs, validation, cache négatif et séparation LRC/texte

## Données
- [[Sur l'hôte]] : la bibliothèque et les caches restent sur l'ordi
- [[Sur l'iPod]] : l'app, ses outils, les réglages et le manifeste voyagent avec l'iPod
- [[Migration]] : passage depuis Application Support et UserDefaults

## Multi-hôte
- [[Manifeste et propriété des pistes]] : un iPod, plusieurs ordis, aucune piste perdue
- [[Empreinte audio]] : reconnaître la même chanson d'un ordi à l'autre

## Fonctionnalités
- [[Colonnes des listes]] : catalogue, colonnes facultatives et champs disponibles
- [[Onglet iPod]] : parcourir, modifier, supprimer ce qui est sur l'iPod, façon iTunes
- [[Soundtracks, Classical et tags sur l'iPod]] : champ `Section`, `IPPM_SECTION`, `mhod` privé et compatibilité firmware

## Interface

- [[LCD du lecteur]] : géométrie actuelle, interactions, plein écran et mesures du lecteur
- [[Un code, look Mac partout]] : SwiftCrossUI avec AppKit sur Mac et GTK4 ailleurs
- [[Thème GTK Mac]] : la feuille de style qui donne le look Mac sur Windows et Linux
- [[Manques SwiftCrossUI]] : ce qu'il faut ajouter au framework, et ce que le prototype a découvert
- [[Composants natifs par plateforme]] : tableau, sidebar, icônes et fenêtre natifs, derrière une même vue Swift
- [[Refonte verre macOS]] : cadre de verre, rail, sidebar redimensionnable, recherche native, mesures de mise en page
- [[Séparateur de sidebar natif macOS]] : `NSSplitView` natif, glisser, zoom et page iPod sans saut, causes des oscillations
- [[Barre de titre 44 pt macOS]] : barre de 44 pt, recentrage des boutons, tailles des contrôles de la barre d'outils
- [[Symboles personnalisés SVG]] : icônes hors SF Symbols (Apple Music) traitées comme des symboles, largeur du rail normalisée
- [[Fenêtre des préférences]] : ⌘,, verre de la fenêtre principale, onglets natifs, dossiers de la bibliothèque et cohérence
- [[Réglages - doctrine et emplacements]] : répartition stricte entre `settings.json`, `known_hosts.json`, `device.json` et l'iPod
- [[Captures d'écran en développement]] : variables de capture, mesures sur image, et ce qu'une capture ne montre pas
- [[Sidebar translucide sous Linux]] : verre (compositeur), teinte du fond d'écran (GNOME) ou opaque, sans rien installer
- [[Section Musique et interactions natives macOS]] : dossiers/ordre de playlists, éditeur de métadonnées, `ListAppearance`, Force Click et renommage en ligne façon Finder

## Distribution
- [[Lancement portatif par OS]] : lanceur « shadow copy », Gatekeeper, FAT32
- [[CI et packaging]] : GitHub Actions et assemblage du dossier pour l'iPod
- [[ffmpeg embarqué]] : notre ffmpeg minimal (5 à 12 Mo), livré avec l'app, jamais à installer

## Décisions
- [[0001-Bibliothèque sur l'hôte, données de l'iPod sur l'iPod]]
- [[0002-SwiftCrossUI comme code d'interface unique]]
- [[0003-GTK et thème Mac sur Windows et Linux]]
- [[0004-Caches sur l'hôte]]
- [[0005-FAT32 en mode portatif]]
- [[0006-Noyau portable sans dépendance Apple]]
- [[0007-Application entièrement portable]]
- [[0008-Plug-ins hors processus]]
- [[0009-Comptes, sections et plug-ins]]
- [[0010-Sync selection stockée sur chaque iPod]]
- [[0011-Canal de métadonnées privé entre l'app et l'iPod]]
- [[0012-Extension RVX comme livrable séparé]]
- [[0013-Organisation des fichiers de la bibliothèque]]
