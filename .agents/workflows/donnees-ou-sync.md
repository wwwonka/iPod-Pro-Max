# Workflow : Données ou sync

Pour tout lot touchant `iPodKit`, FAT32, bibliothèque, manifeste, cache multi-hôte, transcodage ou performance (4 à 5 agents max).

## Étapes et qui fait quoi

1. **Cadrage et invariants** (`Project Captain` + `Core Engineer`) : identifie format, cas de coupure/migration, fichiers autorisés et budget perf.
2. **Code et tests** (`Core Engineer` en `claude-opus-5-5` / `high`) : écrit la logique + tests unitaires d’idempotence/pannes.
3. **Revue et mesures** (`Code Reviewer` + `App Tester`) : vérifie verrous (`OSAllocatedUnfairLock`/acteur), zéro I/O sur le thread principal, `swift test`, puis benchmark (`Tools/DbTest/run.sh <musique> <scratch> --import-bench`) et test debug sur `Build/` simulé (jamais un vrai iPod sans accord).
4. **Doc et pré-fusion** (`Technical Writer` + `App Tester`) : met à jour `Docs/` / ADR / `GLOSSARY.md`, puis build universel `Tools/Build/build.sh mac --run` avant fusion.

## Parallélisme

- **Autorisé** : préparation de fixtures/docs (`Technical Writer` ou `Web Researcher`) en parallèle du code, sur fichiers distincts.
- **Sérialisé** : un seul agent écrit dans `iPodKit`/`Logic` ; **un seul build Swift ou benchmark lourd à la fois** sur le Mac (pour ne pas fausser les mesures).

## Preuve à fournir

- `swift test` complet vert sur le dernier SHA, mesure avant/après (`--import-bench` si chemin chaud), revue `Code Reviewer` sans point bloquant.

## Points où Julien décide

- Tout changement de format durable ou de migration ;
- Tout test sur un **vrai iPod** de Julien ;
- Accord avant push et fusion.

## Plafond et repli quota

- **2 allers-retours de correction maximum** ; au 3e tour, arrêt et point avec `Project Captain` et Julien.
- **Repli quota** : commit local ou note de reprise, bascule sur `codex / gpt-6.1-sol` ou `dsh / ["deepseek-account","deepseek-v4-pro"]` (ne jamais utiliser `meta/muse-glimmer` ici).
