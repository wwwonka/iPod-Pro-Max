# Travailler dans un worktree

Un worktree permet de mener un chantier (la section Music, la vague du LCD…) dans un dossier à part, sur sa propre branche, sans toucher au checkout principal.

## Ce qu'un worktree contient, et ce qu'il ne contient pas

- **Il part d'un commit**, jamais de l'état du dossier principal. Tout ce qui n'est pas commité sur `main` (fichiers modifiés comme nouveaux) **n'y est pas**. C'est ce qui a fait « disparaître » la vague Siri le 2026-12-03 : elle n'existait que dans des fichiers non commités.
- **Le dossier `Build/` est ignoré par git** : un worktree neuf a un `Build/` vide. Il n'y a donc ni la bibliothèque de test (`Build/iPod Pro Max/Persistent Data/`), ni l'iPod simulé (`Build/iPod_Control/`, environ 1 Go), ni les réglages (`settings.json`, `rail-order.json`, `rail-hidden.json`…).

## Avant de créer un worktree

1. Dans le checkout principal, vérifier qu'il ne reste rien à commiter : `git status` doit être propre.
2. Commiter ce qui traîne sur `main`, sinon le worktree ne l'aura pas.
3. Créer le worktree depuis `main` (Orca, ou `git worktree add ../<nom> -b wwwonka/<nom> main`).

## Lancer l'app d'un worktree avec la bibliothèque de test

Compiler dans le worktree, puis lancer ce binaire sur le `Build/` du checkout principal :

```sh
Tools/Build/build.sh mac
pkill -x iPodProMaxApp
"Build/iPod Pro Max/Applications/macOS/iPod Pro Max.app/Contents/MacOS/iPodProMaxApp" \
    --portable-root /Users/julien/Desktop/Coding/iPod-Pro-Max/Build
```

`build.sh mac --run`, lancé dans un worktree, ouvre au contraire l'app sur le `Build/` vide du worktree.

## Ramener le travail sur main

1. Commiter dans le worktree.
2. Dans le checkout principal, commiter ou mettre de côté (`git stash -u`) ce qui n'est pas commité.
3. `git merge wwwonka/<nom>` (en avance rapide si `main` n'a pas bougé), puis `git stash pop` s'il y a lieu, et résoudre les conflits.
4. Compiler, lancer, puis supprimer le worktree. Sa branche reste.

Plusieurs worktrees en parallèle touchent souvent les mêmes fichiers (`App.swift`, `PlayerLCDContentMac.swift`, `DeviceView.swift`…). Les fusionner tôt et souvent limite les conflits.
