---
name: wrap-up
description: Clôturer proprement un worktree Orca d’iPod Pro Max (revue par le Code Reviewer, corrections, preuves par l’App Tester, doc par le Technical Writer, puis commit, push, PR, fusion et nettoyage), avec reprise fiable après interruption et accord obligatoire de Julien avant push et fusion. Déclencher explicitement en fin de chantier.
disable-model-invocation: true
---

# Clôturer un worktree Orca

Procédure complète pour amener un worktree d’**iPod Pro Max** de la fin du développement jusqu’à la fusion et au rangement, **reprenable à tout moment après une interruption**.

Utiliser ce skill uniquement sur demande explicite (fin de chantier ou reprise d’une clôture interrompue). Le commit, la PR et la fusion restent ici, en lien avec les rôles définis dans [`.agents/team/README.md`](../../team/README.md).

---

## Règles non négociables

1. **Aucun `git push` et aucune fusion sans l’accord explicite de Julien.** Si l’autorisation n’a pas déjà été donnée pour ce lot précis, s’arrêter avant le push (Étape 8) et avant la fusion (Étape 9) et lui demander en français simple avec les preuves.
2. **Séparation des rôles.** Le **Code Reviewer** ne relit jamais son propre travail ; l’**App Tester** ne corrige pas le code qu’il teste.
3. **Ne jamais toucher aux autres worktrees actifs** ni aux fichiers réservés à un chantier parallèle (vérifier avec `git worktree list`).
4. **Un seul responsable du commit final.** Si le skill `implement` vient déjà de commiter le lot, ne pas créer de doublon inutile : inspecter le dernier commit et amender ou compléter uniquement si des corrections ou docs viennent d’être ajoutées.
5. **Ne jamais inventer une preuve.** N’annoncer un test, un build, une mesure ou une capture que s’ils ont été exécutés **après la dernière modification du code**.

---

## Protocole de reprise après interruption

Si ce skill reprend après un arrêt, un plantage ou un changement d’agent, **ne rien supposer** à partir de la mémoire d’une session passée. Reconstituer d’abord l’état exact du dépôt et de GitHub :

```sh
git status
git branch --show-current
git log -n 5 --oneline
git worktree list
gh pr view --json number,url,state,headRefOid,mergeStateStatus,statusCheckRollup 2>/dev/null || echo "Aucune PR"
gh project item-list 5 --owner wwwonka --limit 50
```

Si un fichier de suivi temporaire existe dans le répertoire temporaire système (`"$TMPDIR/ippm-wrap-up-<branche>.md"` ou `/tmp/ippm-wrap-up-<branche>.md`), le lire pour retrouver le dernier SHA vérifié et le numéro de carte/Issue, puis **recouper chaque information avec les commandes ci-dessus**.

### Où reprendre selon l’état constaté

| État observé | Reprendre à |
|---|---|
| Modifications locales non commités ou corrections en cours | **Étape 1** (ou **Étape 4** si la revue est déjà faite et que seules des corrections viennent d’être appliquées) |
| Lot commité localement sur la branche, aucune PR ouverte, dernier SHA pas encore vérifié | **Étape 2** |
| Lot commité et vérifié sur le dernier SHA, pas encore poussé | **Étape 8** (demander l’accord de Julien si absent) |
| PR ouverte, checks/revue à relancer après de nouveaux commits | **Étape 4 → 8** (pousser le nouveau SHA avec accord, puis actualiser la PR) |
| PR ouverte sur le dernier SHA validé, checks verts, en attente de feu vert | **Étape 9** (demander l’accord de fusion à Julien) |
| PR déjà fusionnée sur `main`, worktree encore présent ou carte non clôturée | **Étape 9** (vérifier la fusion, clôturer la carte et ranger le worktree) |

En cas de pause volontaire avant la fin, enregistrer un court état de reprise dans `"$TMPDIR/ippm-wrap-up-<branche>.md"` (jamais dans le dépôt git) avec : branche, dernier SHA vérifié, étapes déjà passées, PR/carte liées et prochaine action attendue.

---

## Étapes de clôture

### 1. État des lieux et périmètre

- Identifier la branche courante, la branche de base (`main` sauf consigne contraire), l’Issue ou la carte GitHub Project liée (`gh project item-list 5 --owner wwwonka`) et le périmètre attendu du lot.
- Inspecter les fichiers modifiés : `git diff --stat main...HEAD` et `git status`.
- Vérifier avec `git worktree list` s’il existe d’autres chantiers actifs susceptibles de toucher aux mêmes fichiers (comme une restructuration en cours) et noter tout chevauchement avant d’éditer quoi que ce soit.

### 2. Revue du diff *(rôle : **Code Reviewer**)*

Faire relire le diff complet (`git diff main...HEAD` + fichiers non commités) par un **Code Reviewer** distinct de l’auteur (skill `code-review`). **Il ne relit jamais son propre travail.**

Vérifier en priorité :
- **Conformité au besoin** : le lot répond exactement à la demande fixée par le **Project Captain**, sans dérive hors périmètre ni fichiers parasites.
- **Règles d’architecture iPod Pro Max** :
  - aucune logique métier, décision d’état ou texte produit caché dans `*Mac.swift` (éviter la future triple écriture) ;
  - messages utilisateur visibles acheminés via le lecteur LCD (`PlayerActivityController`), sans bandeaux dispersés ;
  - respect de la stratégie « macOS d’abord » sans casser les modules partagés.
- **Qualité et performance** : pas de code dupliqué, fonctions courtes, zéro polling ou timer au repos, travail lourd hors du thread principal, verrouillage propre (`OSAllocatedUnfairLock` / acteur).
- **Propreté** : pas de fichiers temporaires, secrets, logs de debug oubliés ou commentaires décrivant *ce que* fait la ligne.

### 3. Corrections *(rôle : auteur du lot — `Core Engineer` / `Rendering Engineer` / `UI Designer` / `Tech Artist`)*

- Corriger les problèmes bloquants ou importants repérés pendant la revue (et uniquement ceux du lot).
- Si des corrections significatives ont été apportées, les faire relire par un autre agent que celui qui les a écrites.
- Garder en tête que **toute édition de code invalide les tests, builds et captures précédents** : ils devront être rejoués à l’étape suivante.

### 4. Tests, build, budget et preuves *(rôle : **App Tester**)*

Confier à l’**App Tester** (ou exécuter selon son protocole) les vérifications adaptées au périmètre réel du lot, puis relever les résultats exacts :

- **Tests Swift** : `swift test` (ou les cibles concernées ; préciser si un filtre a été utilisé).
- **Build et lancement macOS** : itérer d’abord en debug mono-architecture sur le `Build` du checkout principal (`IPPM_PORTABLE_ROOT=/Users/julien/Desktop/Coding/iPod-Pro-Max/Build swift run iPodProMaxApp`), puis lancer le build universel `Tools/Build/build.sh mac --run` **seulement avant fusion** (ou si le lot touche packaging, plug-ins ou helpers). **Un seul build Swift à la fois sur le Mac.**
- **Parcours réels et preuves visuelles** : refaire les parcours utilisateur concernés à l’écran (et vérifier clavier, modes clair/sombre, *Reduce Motion* si UI) et joindre des captures avant/après ou une courte vidéo des gestes pour que Julien puisse juger sur pièce.
- **Budget de taille** : si le lot ajoute des ressources, dépendances ou binaires, mesurer la taille du `.app` et vérifier qu’aucun doublon d’asset n’est embarqué.
- **Mesures de performance** : si un chemin chaud est touché (import, scan, liste, rendu), comparer avant/après (par ex. `Tools/DbTest/run.sh <dossier musique> <scratch> --import-bench`).

### 5. Documentation, ADR, glossaire et commentaires *(rôle : **Technical Writer**)*

Avec le **Technical Writer**, mettre à jour ce qui doit suivre le code sur ce lot :

- **Docs comportementales** : mettre à jour `Docs/` si un comportement visible, une règle ou un flux change.
- **Décision d’architecture** : créer ou mettre à jour une ADR dans `Docs/Décisions/` si un choix durable a changé.
- **Glossaire** : mettre à jour `GLOSSARY.md` seulement si un nouveau terme métier stable est introduit (vérifier qu’aucun autre worktree n’a la main exclusive sur ce fichier).
- **Commentaires de code** : ajouter ou ajuster les commentaires qui expliquent une raison durable (*pourquoi* une contrainte existe), sans jamais supprimer de docstrings utiles existantes.
- **Journal** : entrée facultative dans `Journal/` (si ce dossier existe dans la branche) uniquement si le chantier a dégagé une leçon vraiment réutilisable.

### 6. Porte « dépôt impeccable »

Avant de commiter, vérifier point par point **sur ce que le lot a touché** (`git diff --name-only main...HEAD` et `git status`) ; tout écart bloque le commit :

- [ ] **Emplacement** : chaque fichier au bon endroit selon l’ADR d’architecture (`Docs/Décisions/` et `Docs/Architecture/Modules.md`).
- [ ] **Vocabulaire** : noms conformes à `GLOSSARY.md`.
- [ ] **Propreté** : aucun fichier mort, temporaire, doublon ni artefact.
- [ ] **Commentaires** : disent *pourquoi*, sans bavardage.
- [ ] **Documentation** : docs courtes, mises à jour plutôt qu’ajoutées.
- [ ] **README et commandes** *(si le lot les touche)* : marchent réellement depuis un clone neuf.
- [ ] **Confidentialité** : aucun secret, chemin personnel ni donnée privée.
- [ ] **Actifs Apple** : aucun asset, icône ni police d’Apple ajouté à ce qui serait redistribué *(sinon, le signaler à Julien)*.

### 7. Commit propre

- Vérifier `git status` : ne stager **que** les fichiers du lot (jamais de fichiers temporaires, caches, `Build/` ni de fichiers hors périmètre).
- Rédiger un message de commit clair résumant *quoi* et *pourquoi*.
- Si des fichiers de suivi temporaires existaient dans le workspace par erreur, les retirer avant de commiter.

### 8. Push et Pull Request *(accord de Julien obligatoire)*

1. **Vérifier l’autorisation de pousser.** Si Julien n’a pas explicitement autorisé le push pour ce lot, **s’arrêter ici** et lui présenter en français simple :
   - ce qui a été fait et vérifié (SHA local, revue du **Code Reviewer**, preuves et captures de l’**App Tester**, mises à jour du **Technical Writer**, porte « dépôt impeccable ») ;
   - la liste des fichiers modifiés ;
   - la demande explicite d’autorisation pour pousser et ouvrir/actualiser la PR.
2. **Une fois autorisé** :
   - Pousser la branche : `git push -u origin <branche>`.
   - Ouvrir une PR (`gh pr create`) ou actualiser la PR existante (`gh pr edit`) en français simple (contexte, résumé des changements, preuves vérifiées, lien vers l’Issue/carte, points à inspecter par Julien — skill `pr`).
   - Mettre à jour la carte du GitHub Project 5 (`gh project item-edit 5 --owner wwwonka ...`) avec le lien de la PR et le SHA courant.
   - Attendre la fin des checks CI et l’éventuelle relecture automatique de l’**Assistant GitHub (Copilot)** sur le **dernier SHA poussé**, puis faire trier ces retours par le **Code Reviewer**.
   - Signaler à Julien : **« Prête à fusionner »**, accompagné du lien PR et des preuves finales.

### 9. Fusion et nettoyage du worktree *(accord de Julien obligatoire)*

1. **Vérifier l’autorisation de fusionner.** Sans accord explicite de Julien (ou délégation écrite pour ce lot), **ne pas fusionner**.
2. **Une fois autorisé** :
   - Vérifier que la PR est propre, à jour sur le dernier SHA et avec checks verts.
   - Fusionner via GitHub (`gh pr merge` selon la stratégie du dépôt), puis vérifier sur `main` que le commit est bien intégré.
   - Passer la carte du GitHub Project 5 à `Done` en notant le lien de la PR et le hash du commit de fusion dans son corps ; vérifier que l’Issue liée est fermée (en lien avec le **Project Captain**).
   - Vérifier qu’il ne reste aucun fichier non suivi précieux dans le worktree, puis nettoyer/archiver le worktree proprement (en préservant les autres worktrees actifs).
   - Supprimer l’éventuel fichier temporaire `"$TMPDIR/ippm-wrap-up-<branche>.md"`.

#### Cas particulier : exploration abandonnée

Si Julien décide d’abandonner la piste du worktree au lieu de la livrer (par exemple une expérience du **Tech Artist** qui reste dans le tiroir du labo) :
- faire rédiger par le **Technical Writer** une courte note de décision (pourquoi on abandonne et ce qu’on en retient) ;
- conserver ou supprimer la branche/worktree selon la consigne explicite de Julien, sans ouvrir de PR de livraison.
