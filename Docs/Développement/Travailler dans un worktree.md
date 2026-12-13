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

Depuis le worktree, lancer le build debug sur le `Build/` du checkout principal :

```sh
IPPM_PORTABLE_ROOT='/Users/julien/Desktop/Coding/iPod-Pro-Max/Build' Tools/Build/run-mac.sh
```

Le script compile dans le worktree en debug pour l'architecture du Mac et utilise la bibliothèque et l'iPod simulé de cette racine. Une racine explicitement fournie doit être un dossier contenant `iPod_Control` ; sinon le script s'arrête avant de compiler. Mettre le chemin entre guillemets s'il contient des espaces. Sans `IPPM_PORTABLE_ROOT` (ou si elle est vide), le script utilise le `Build/` du worktree. `build.sh mac --run` utilise également le `Build/` du worktree ; c'est un build de distribution distinct du lancement debug.

## Ramener le travail sur main

1. Commiter dans le worktree.
2. Dans le checkout principal, commiter ou mettre de côté (`git stash -u`) ce qui n'est pas commité.
3. `git merge wwwonka/<nom>` (en avance rapide si `main` n'a pas bougé), puis `git stash pop` s'il y a lieu, et résoudre les conflits.
4. Compiler, lancer, puis supprimer le worktree. Sa branche reste.

Plusieurs worktrees en parallèle touchent souvent les mêmes fichiers (`App.swift`, `PlayerLCDContentMac.swift`, `DeviceView.swift`…). Les fusionner tôt et souvent limite les conflits.
