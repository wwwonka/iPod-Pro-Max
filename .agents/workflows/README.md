# Workflows d’équipe

Circuits courts pour itérer vite avec les rôles définis dans [../team/README.md](../team/README.md). En fin de lot, clôturer avec [wrap-up](../skills/wrap-up/SKILL.md).

## Index

| Workflow | Quand l’utiliser | Fiche |
|---|---|---|
| **Petite retouche** | Bug isolé, ajustement simple, petite doc/commentaire | [petite-retouche.md](petite-retouche.md) |
| **Changement visible** | Écran, thème, LCD (`PlayerActivityController`), interaction Mac | [changement-visible.md](changement-visible.md) |
| **Données ou sync** | `iPodKit`, FAT32, bibliothèque, manifeste, migrations, bench | [donnees-ou-sync.md](donnees-ou-sync.md) |
| **Recherche puis construction** | Choix technique, API/format inconnu, prototype avant code | [recherche-puis-construction.md](recherche-puis-construction.md) |
| **Reverse engineering** | Firmware/protocole iPod avec IDA Pro 9.4 (**iPod Pro Max** & **iPod Firmware Reverse Engineering**) | [reverse-engineering.md](reverse-engineering.md) |

## Règles de vitesse (toujours actives)

1. **Boucle debug d’abord.** Tester en debug mono-architecture sur le `Build` du checkout principal :
   `swift package resolve && Tools/Build/patch-dependencies.sh .build && IPPM_PORTABLE_ROOT=/Users/julien/Desktop/Coding/iPod-Pro-Max/Build swift run iPodProMaxApp`
   *(ou `Tools/Build/run-mac.sh` depuis un checkout contenant `Build/`)*.
2. **Build universel seulement avant fusion.** `Tools/Build/build.sh mac --run` tourne uniquement avant PR/fusion ou si le lot touche packaging, plug-ins ou helpers.
3. **Un seul build Swift à la fois sur le Mac.** Sérialiser `swift build`, `swift test` et `build.sh` (jamais deux compilations Swift simultanées sur la machine).
4. **Un worktree et des fichiers par agent qui écrit.** Zéro édition concurrente du même fichier ou du même worktree.
5. **Briefs courts.** 5 à 10 lignes : rôle (`.agents/team/<role>.md`), worktree, objectif, fichiers autorisés, preuve attendue, autorisation.
6. **4 à 6 agents au plus** par chantier.
7. **Deux allers-retours de correction maximum.** Au 3e tour, stop et arbitrage par Julien (ou `Project Captain`).
8. **Repli sur quota.** Commit local ou note de reprise claire dans `"$TMPDIR"`, puis bascule sur le remplaçant indiqué dans [../team/README.md](../team/README.md).
