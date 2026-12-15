# Workflow : Petite retouche

Pour un bug isolé, un correctif ciblé ou une petite mise à jour de doc (2 à 3 agents max).

## Étapes et qui fait quoi

1. **Cadrage rapide** (`Project Captain` ou coordinateur) : ouvre 1 worktree, fixe le périmètre et les fichiers autorisés.
2. **Correction** (`Core Engineer`, `Rendering Engineer` ou `Technical Writer`) : applique la retouche minimale + test unitaire si logique. *Option : pour une retouche triviale ou courte doc, `opencode / meta/muse-glimmer` (à l’essai) ou `qwen-code` peut dépanner.*
3. **Vérification** (`Code Reviewer` + `App Tester` si comportement runtime/UI) : relit le diff sur le SHA courant et vérifie en boucle debug mono-architecture.
4. **Clôture** (`wrap-up`) : commit local, puis push/PR/fusion avec accord de Julien.

## Parallélisme

- **Autorisé** : lecture de code et préparation de la doc/notes en parallèle du code, sur des fichiers distincts.
- **Sérialisé** : un seul écrivain par fichier ; **un seul build Swift à la fois** sur le Mac.

## Preuve à fournir

- `swift test` (cible touchée) ou lancement debug sur `/Users/julien/Desktop/Coding/iPod-Pro-Max/Build` exécuté **après** la dernière édition, + avis `Code Reviewer`.

## Points où Julien décide

- Push / PR / fusion ; arbitrage si la retouche touche au comportement produit ou à `Docs/Décisions/`.

## Plafond et repli quota

- **2 allers-retours de correction maximum** entre auteur et `Code Reviewer` / `App Tester` ; sinon escalade à Julien.
- **Repli quota** : commit local + passage au remplaçant du rôle dans [../team/README.md](../team/README.md) (`dsh`, `cursor`, `qwen-code`, ou `opencode / meta/muse-glimmer` à l’essai pour petite tâche).
