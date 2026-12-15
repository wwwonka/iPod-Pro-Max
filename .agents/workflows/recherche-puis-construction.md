# Workflow : Recherche puis construction

Quand une API, une contrainte système, une dépendance ou un format reste flou avant d’écrire du code (4 à 6 agents max).

## Étapes et qui fait quoi

1. **Question et critères** (`Project Captain`) : formule la question précise, l’appétit et les contraintes (V1 Mac d’abord, licence).
2. **Enquête** (`Web Researcher`, et/ou `UI Designer` pour un prototype jetable) : ouvre sources primaires, date, recoupe, vérifie la licence (MIT/BSD/Apache vs GPL) et livre une recommandation courte.
3. **Feu vert** (`Julien`) : choisit la piste ou valide l’ADR avant d’ouvrir le chantier code.
4. **Construction** (`Core Engineer` / `Rendering Engineer`) : implémente dans 1 worktree dédié (ou 2 lots sans recouvrement) en boucle debug.
5. **Revue, preuve et doc** (`Code Reviewer` + `App Tester` + `Technical Writer`) : revue, test debug puis build universel avant fusion, ADR dans `Docs/Décisions/`.

## Parallélisme

- **Autorisé** : `Web Researcher` + `UI Designer` (prototype) en parallèle en phase d’enquête ; puis `Core Engineer` et `Rendering Engineer` si leurs fichiers sont strictement séparés.
- **Sérialisé** : aucun code applicatif avant le feu vert de phase 3 ; **un seul build Swift à la fois** sur le Mac.

## Preuve à fournir

- Note de recherche sourcée/datée/licenciée (phase 2), puis preuves du lot construit (`swift test`, captures ou lancement debug, build universel pré-fusion).

## Points où Julien décide

- Choix de la piste retenue, ajout de dépendance ou arbitrage de licence (phase 3) ;
- Validation finale et accord avant push/fusion.

## Plafond et repli quota

- **2 allers-retours de correction maximum** après implémentation ; si la piste coince au-delà, retour au `Project Captain` et à Julien.
- **Repli quota** : `Web Researcher` → `claude / claude-sonnet-5-5` puis `grok / grok-4.7` ; construction → remplaçants `dsh` / `codex` / `cursor` selon [../team/README.md](../team/README.md).
