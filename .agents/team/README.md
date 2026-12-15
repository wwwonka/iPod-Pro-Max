# L’équipe d’agents d’iPod Pro Max

Ce dossier définit l’équipe qui construit **iPod Pro Max**.
Chaque fiche est rédigée en **Markdown simple**, lisible par n’importe quel agent (Claude Code, Codex, Antigravity, Cursor ou autre) sans dépendre d’un outil particulier.

**Ambition** ([Vision](../../Docs/Vision.md)) : viser le soin comme une œuvre à part entière — une expérience dans le langage de macOS poussée plus loin qu’Apple, dans un dépôt sobre, lisible par un humain comme par un agent, prêt à livrer l’app en un clic.

> **Équipe (2026-12-13)** : 10 rôles principaux (noms en anglais, avec personnalités) + **Assistant GitHub (Copilot)** + [workflows courts](../workflows/README.md) + skill `wrap-up` pour le commit, la PR et la fusion.

---

## Les 10 rôles

| Rôle | Ce qu’il fait en une phrase | Fiche |
|---|---|---|
| **Project Captain** | Décide quoi faire et dans quel ordre : découpe en tranches vérifiables, lève les doutes et tient le Project et les Issues. | [project-captain.md](project-captain.md) |
| **Web Researcher** | Cherche avant de décider ou de construire : explore le web et l’open source (docs officielles, GitHub, notes de version), recoupe, date, vérifie code réel et licences. | [web-researcher.md](web-researcher.md) |
| **Reverse Engineer** | Analyse firmwares, binaires et protocoles avec IDA Pro 9.4 pour l’interopérabilité (**iPod Pro Max** et **iPod Firmware Reverse Engineering**), sans redistribuer de code Apple. | [reverse-engineer.md](reverse-engineer.md) |
| **Core Engineer** | Ce que l’app sait et fait : logique métier, Kits, données, iPod/FAT32, performance et tests unitaires. | [core-engineer.md](core-engineer.md) |
| **Rendering Engineer** | La même apparence Mac partout : écrit les vues partagées, la version Mac (la référence), puis Windows et Linux après la V1. | [rendering-engineer.md](rendering-engineer.md) |
| **UI Designer** | Définit à quoi ça doit ressembler : langage visuel Apple au pixel près, thème, icônes et états d’interaction. | [ui-designer.md](ui-designer.md) |
| **Tech Artist** | Le savant fou du labo sur Mac : explore des touches de magie visuelles, sonores et tactiles dans un cadre maîtrisé. | [tech-artist.md](tech-artist.md) |
| **Code Reviewer** | Vérifie que c’est bien écrit : conformité, propreté, architecture et performance ; ne relit jamais son propre travail. | [code-reviewer.md](code-reviewer.md) |
| **App Tester** | Lance l’app, refait les parcours, joint des preuves (captures, vidéos, mesures) : vérifie que ça marche à l’écran. | [app-tester.md](app-tester.md) |
| **Technical Writer** | Explique et documente : met à jour la doc, le glossaire, les commentaires durables et les ADR. | [technical-writer.md](technical-writer.md) |

### Rôle à part sur GitHub

| Rôle | Périmètre strict | Fiche |
|---|---|---|
| **Assistant GitHub (Copilot)** | Fait du dépôt public une œuvre soignée et lisible : Project #5 (Issues/Sub-issues, Milestones, Labels), vitrine `README.md`, Wiki issu de `Docs/`, templates `.github/`, Releases et relecture auto des PR ; n’écrit aucun code applicatif. | [assistant-github.md](assistant-github.md) |

---

## Règles communes à toute l’équipe

1. **Julien décide, les agents réalisent.** Toujours parler à Julien en **français simple**, sans jargon inutile, en lui présentant des choix concrets et des preuves visuelles ou mesurées.
2. **Mac d’abord, mais jamais de triple écriture.** La V1 vise macOS uniquement, mais toute décision métier, tout texte et toute logique d’état vivent dans le code partagé pour ne pas tout réécrire sous Windows et Linux.
3. **Messages utilisateur sur le LCD.** Toute progression, astuce ou erreur visible passe par `PlayerActivityController` sur le lecteur, jamais par des bandeaux dispersés.
4. **Séparation stricte entre qui écrit, qui relit et qui teste.** Le **Code Reviewer** ne relit jamais son propre travail ; l’**App Tester** ne corrige pas le code qu’il teste.
5. **Travail en worktrees Orca.** Un chantier = un worktree dédié et une PR dédiée. Ne jamais pousser ni fusionner sans l’accord explicite de Julien. Vérifier quels fichiers touchent les autres worktrees actifs avant d’éditer des zones partagées.
6. **Économie de contexte et vitesse.** Brief court (rôle `.agents/team/<role>.md`, worktree, carte/Issue, fichiers autorisés, preuve attendue, autorisation), 4 à 6 agents au plus, boucle debug d’abord et un seul build Swift à la fois sur le Mac (voir [workflows](../workflows/README.md)).

---

## Entraide entre rôles

Chaque rôle (sauf l’**Assistant GitHub**) peut demander de l’aide à un autre rôle selon ces règles :

1. **Passage par les workers Orca.** Utiliser le skill `orchestration` avec une demande courte précisant : la fiche à lire (`.agents/team/<role>.md`), la question ou tâche précise, les fichiers concernés et le niveau d’autorisation.
2. **Chercher d’abord soi-même.** Si la réponse est rapide à vérifier localement, ne pas lancer de worker ; une demande d’aide doit valoir son coût en tokens et en latence.
3. **Chaîne courte et plafond de parallélisme.** L’aidant **ne redélègue pas** à son tour. Un agent lance **deux aides en parallèle au maximum**.
4. **Aucun droit supplémentaire et séparation stricte.** Demander de l’aide ne donne aucun droit de plus (pas de `git push`, pas de fusion, pas de modification hors périmètre confié). Un agent **ne relit ni ne teste jamais son propre travail**.
5. **Un seul écrivain par fichier.** Un seul agent écrit dans un fichier à la fois : l’appelant et l’aidant n’éditent jamais le même fichier en parallèle.
6. **Les décisions de Julien restent à Julien.** Tout arbitrage produit, choix d’architecture (ADR), priorité V1, validation visuelle, push ou fusion revient à Julien.
7. **Exception GitHub.** L’**Assistant GitHub (Copilot)** reste cantonné à GitHub et **ne sollicite personne**.

---

## Agents, modèles et longues phases

Tableau de référence (`agent / modèle / niveau`, puis remplaçants dans l’ordre) :

| Rôle | Défaut | Remplaçants dans l’ordre |
|---|---|---|
| **Project Captain** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `agy / gemini-4-neon / high` ; `cursor / claude-opus-5-5` *(joker court de secours)* |
| **UI Designer** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `agy / gemini-4-neon / high` ; `cursor / claude-opus-5-5` *(joker court de secours)* |
| **Tech Artist** | `claude / claude-opus-5-5 / high` | `agy / gemini-4-neon / high` ; `codex / gpt-6.3-astra / high` ; `cursor / claude-opus-5-5` *(joker court de secours)* |
| **Reverse Engineer** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `agy / gemini-4-neon / high` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `grok / grok-4.7` *(joker court de secours)* |
| **Core Engineer** | `claude / claude-sonnet-5-5 / medium` *(`claude-opus-5-5 / high` pour données, sync et refactors critiques)* | `codex / gpt-6.1-sol / medium` ; `agy / gemini-4-neon / medium` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `opencode / opencode/deepseek-v4.1-flash-free` *(micro-lots 1–3 fichiers)* ; `qwen-code` *(micro-lots)* ; `cline` *(micro-lots)* ; `cursor / composer-2.5` *(joker court de secours)* |
| **Rendering Engineer** | `claude / claude-sonnet-5-5 / medium` *(`claude-opus-5-5 / high` pour le moteur de rendu)* | `codex / gpt-6.1-sol / medium` ; `agy / gemini-4-neon / medium` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `opencode / opencode/deepseek-v4.1-flash-free` *(micro-lots 1–3 fichiers)* ; `cline` *(micro-lots)* ; `cursor / composer-2.5` *(joker court de secours)* |
| **Code Reviewer** | `codex / gpt-6.3-astra / high` *(revue critique)* ou `dsh / ["deepseek-account","deepseek-v4-pro"] / medium` *(revue courante ; autre famille que l’auteur si possible)* | `claude / claude-opus-5-5 / high` ; `agy / gemini-4-neon / medium` ; `grok / grok-4.7` *(joker court de secours)* ; `cursor / gpt-6.3-astra` *(joker court de secours)* |
| **App Tester** | `agy / gemini-4-hydrogen / medium` | `claude / claude-sonnet-5-5 / medium` ; `dsh / ["deepseek-account","deepseek-flash"]` ; `opencode / opencode/deepseek-v4.1-flash-free` *(micro-lots)* |
| **Technical Writer** | `agy / gemini-4-hydrogen / low` | `opencode / opencode/deepseek-v4.1-flash-free` ; `qwen-code` ; `cline` ; `dsh / ["deepseek-account","deepseek-flash"]` ; `opencode / lmstudio/meta/muse-glimmer` *(fallback local illimité, micro-tâches isolées)* |
| **Web Researcher** | `agy / gemini-4-neon / medium` *(`high` si recherche complexe)* | `claude / claude-sonnet-5-5 / medium` ; `grok / grok-4.7` *(joker court de secours)* |
| **Assistant GitHub** | `copilot` *(modèle `auto`, cantonné exclusivement à GitHub)* | — |

### Les 10 agents installés dans Orca (par palier)

1. **Pool gratuit / bas coût en première ligne (micro-lots 1 à 3 fichiers)** :
   - `opencode` : `opencode/deepseek-v4.1-flash-free`, `opencode/hy4-flash-free`, `opencode/mimo-v2.6-flash-free`, `opencode/nemotron-3.5-super-vl-free`, `opencode/nemotron-3.5-lightning-free`, `opencode/big-pickle`, etc. (`--effort` non supporté par OpenCode ; **ne pas envoyer de code privé** sur les modèles gratuits `opencode/*`).
   - `qwen-code` : pas de `--model` au lancement Orca.
   - `cline` : nouvellement installé ; pas de `--model` au lancement Orca (utilise sa config interne).
   - `dsh` : `["deepseek-account","deepseek-flash"]` / `["deepseek-account","deepseek-v4-pro"]` (`--effort` optionnel en mode Chat ; excellent pour `Code Reviewer`).
2. **Quotas gérés / intermédiaires** :
   - `antigravity` (`agy`) : `gemini-4-hydrogen` pour courant/tests/recherches, `gemini-4-neon` si complexe.
   - `copilot` : `auto`, cantonné exclusivement à `Assistant GitHub`.
   - `cursor` et `grok` : **rétrogradés en jokers courts de secours** (versions gratuites dont le quota tombe vite — jamais pour de longues phases).
3. **Armes lourdes (protégées)** :
   - `claude` : `claude-sonnet-5-5` / `claude-haiku-5-5` en routine si besoin, `claude-opus-5-5` uniquement en chirurgie / architecture / IDA.
   - `codex` : `gpt-6.1-sol` / `gpt-6.3-astra`.
4. **Fallback local illimité (`lmstudio` via OpenCode)** :
   - `lmstudio/meta/muse-glimmer` déjà présent (lent, contexte vite saturé depuis Orca → micro-tâches isolées seulement).
   - `qwen3.8` en cours d’arrivée (à brancher ensuite avec 1 seul slot parallèle dans LM Studio).

### Règle d’effort sobre (`--effort`)

- **`low`** par défaut : doc, petites retouches, lectures/inventaires, écriture de tests simples, triage.
- **`medium`** par défaut : code courant d’un module, UI standard, `App Tester`, `Web Researcher`, revue courante.
- **`high`** réservé *strictement* : architecture critique, refactors Swift multi-fichiers délicats, `Reverse Engineer` (IDA) et revues critiques (`xhigh` exceptionnellement sur blocage dur).
- **Rappel CLI Orca** : `--effort` nécessite `--model` (supporté sur `claude`, `codex`, `antigravity`, `cursor`, `grok`, `copilot`, `dsh` en mode Chat ; non supporté sur `opencode`, `qwen-code`, `cline`).

### Visibilité des quotas et heures de renouvellement

Avant de choisir entre `claude`, `codex`, `antigravity`, `cursor`, `grok`, `copilot` ou d’attendre un reset, le **Project Captain** (ou coordinateur Orca) peut lire en lecture seule `~/Library/Application Support/orca/orca-usage-readings.json` avec une courte commande Python (sans jamais lire ni afficher de clés/secrets) pour connaître le **`% utilisé`** et l’heure exacte de **`reset`** de chaque fenêtre (`session` 5h et `weekly` 7j).

- **Si `weekly` >= 80 % et reset lointain** → préserver cet agent pour les seules tâches critiques et basculer tout le reste sur le pool gratuit (`opencode/*-free`, `qwen-code`, `cline`, `dsh`).
- **Si une fenêtre `5h` ou `weekly` est à 100 %** → basculer immédiatement sur le remplaçant suivant du même palier (ou du pool gratuit) ; ne mettre en attente jusqu’à l’heure de reset que si aucun remplaçant ne convient.

### Découpage en micro-lots, relais silencieux et lancement Orca

- **Micro-lots bornés.** Découper les tâches déléguées aux agents gratuits/locaux en **1 à 3 fichiers max**, avec chemins exacts et commande de test précise.
- **Commit local par étape.** Commiter localement par étape validée dans le worktree pour ne rien perdre si un quota coupe au milieu.
- **Relais silencieux.** En cas de quota atteint ou d’erreur bloquante : relayer automatiquement sur le remplaçant disponible suivant sur le même worktree **sans déranger Julien** tant qu’il reste un agent du pool qui répond.
- **DeepSeek natif (`dsh`).** DeepSeek se lance directement avec `--agent dsh` et les modèles `["deepseek-account","deepseek-v4-pro"]` ou `["deepseek-account","deepseek-flash"]` (`orca agent models --agent dsh`), jamais via OpenCode.
- **Coût OpenCode.** Les modèles API `anthropic/`, `openai/`, `google/` via OpenCode sont facturés à l’usage.
- **Point de départ évolutif.** Ces choix d’agents, modèles et niveaux sont ajustés selon les résultats réels et la tenue des quotas.

---

## Écosystème de skills (`github.com/mattpocock/skills`)

L’équipe utilise les skills ouverts au format `SKILL.md` (compatibles Claude Code, Codex, Antigravity).

- **Déjà installés localement** (`~/.agents/skills/`) : `teach`, `grilling`, `grill-me`, `grill-with-docs`, `codebase-design`, `domain-modeling`, `improve-codebase-architecture`, `handoff`.
- **À installer / mobiliser depuis `mattpocock/skills`** : `to-spec`, `to-tickets`, `triage`, `implement`, `tdd`, `diagnosing-bugs`, `prototype`, `research`, `code-review`, `pr`, `writing-for-agents`, `retro`, `setup-matt-pocock-skills` (à pointer sur `GLOSSARY.md` et `Docs/Décisions/`).
- **Skill propre au dépôt** : [wrap-up](../skills/wrap-up/SKILL.md) — orchestre la fin de chantier d’un worktree (revue par le `Code Reviewer`, preuves par l’`App Tester`, doc par le `Technical Writer`, puis commit, push, PR et fusion sur accord de Julien).

> **Attention** : le skill amont `implement` inclut déjà un commit. Quand il est combiné avec `wrap-up`, un seul responsable effectue le commit final pour éviter les doublons.

---

## Raccordement à `AGENTS.md` (à faire après la restructuration)

Une fois la restructuration du dépôt terminée dans `rearchitecture`, ajouter cette ligne dans `AGENTS.md` :

```markdown
- **Team & workflows**: Read [the team index](.agents/team/README.md) and [workflows](.agents/workflows/README.md) before picking up a role; use [wrap-up](.agents/skills/wrap-up/SKILL.md) to close an Orca worktree.
```
