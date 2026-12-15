# Workflow : Changement visible

Pour une évolution d’interface, de `Theme`, de `PlayerActivityController` (LCD) ou d’interaction macOS (4 à 5 agents max).

## Étapes et qui fait quoi

1. **Spec visuelle** (`UI Designer`) : fige les états (clair/sombre, focus clavier, vide/erreur, *Reduce Motion*) et jetons `Theme`.
2. **Implémentation** (`Rendering Engineer`, aidé du `Core Engineer` si un état manque dans `Logic`) : code partagé `UI`/`Logic` d’abord, adaptateur `*Mac.swift` fin, messages sur le LCD.
3. **Vérification** (`Code Reviewer` + `App Tester`) : revue d’architecture (zéro logique métier dans `*Mac.swift`) puis lancement **debug mono-architecture** sur le `Build` du checkout principal avec captures (`IPPM_SNAPSHOT` / parcours réels).
4. **Validation finale** (`App Tester` + `Technical Writer`) : build universel `Tools/Build/build.sh mac --run` **seulement avant fusion** + doc `Docs/` si flux modifié.

## Parallélisme

- **Autorisé** : `Core Engineer` (`Logic`) et `Rendering Engineer` (`UI`/`*Mac.swift`) sur fichiers disjoints une fois le contrat d’état posé ; `Code Reviewer` peut relire pendant que `Technical Writer` prépare `Docs/`.
- **Sérialisé** : **un seul build Swift à la fois** sur le Mac ; jamais `App Tester` avant la dernière édition.

## Preuve à fournir

- Captures avant/après (ou courte vidéo), vérif clavier + *Reduce Motion*, résultat du lancement debug puis du build universel pré-fusion sur le dernier SHA.

## Points où Julien décide

- Validation du prototype/spec `UI Designer` si nouvelle direction visuelle ;
- Validation visuelle sur les captures de l’`App Tester` ;
- Accord avant push et fusion.

## Plafond et repli quota

- **2 allers-retours de correction maximum** ; au-delà, Julien arbitre entre simplification et ajustement visuel.
- **Repli quota** : note de reprise + commit local, bascule sur `codex / gpt-6.3-astra`, `cursor` ou `dsh / ["deepseek-account","deepseek-v4-pro"]` selon [../team/README.md](../team/README.md).
