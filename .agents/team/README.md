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
| **Project Captain** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `cursor / claude-opus-5-5` |
| **UI Designer** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `cursor / claude-opus-5-5` |
| **Tech Artist** | `claude / claude-opus-5-5 / high` | `agy / gemini-4-neon / high` ; `codex / gpt-6.3-astra / high` ; `cursor / claude-opus-5-5` |
| **Reverse Engineer** | `claude / claude-opus-5-5 / high` | `codex / gpt-6.3-astra / high` ; `agy / gemini-4-neon / high` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `grok / grok-4.7` |
| **Core Engineer** | `claude / claude-sonnet-5-5 / high` *(`claude-opus-5-5` pour données et sync)* | `codex / gpt-6.1-sol / medium` ; `agy / gemini-4-neon / high` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `cursor / composer-2.5` ; `qwen-code` *(petites retouches)* |
| **Rendering Engineer** | `claude / claude-sonnet-5-5 / high` *(`claude-opus-5-5` pour le moteur de rendu)* | `codex / gpt-6.1-sol / medium` ; `agy / gemini-4-neon / high` ; `dsh / ["deepseek-account","deepseek-v4-pro"]` ; `cursor / composer-2.5` |
| **Code Reviewer** | `codex / gpt-6.3-astra / high` *(autre famille que l’auteur si possible)* | `claude / claude-opus-5-5 / high` ; `grok / grok-4.7` ; `cursor / gpt-6.3-astra` |
| **App Tester** | `agy / gemini-4-carbon / medium` | `claude / claude-sonnet-5-5 / medium` ; `dsh / ["deepseek-account","deepseek-flash"]` |
| **Technical Writer** | `agy / gemini-4-carbon / low` | `dsh / ["deepseek-account","deepseek-flash"]` ; `opencode / meta/muse-glimmer` *(LM Studio, à l’essai, petites tâches)* ; `qwen-code` |
| **Web Researcher** | `agy / gemini-4-neon / high` | `claude / claude-sonnet-5-5 / high` ; `grok / grok-4.7` |
| **Assistant GitHub** | `copilot` *(modèle `auto`, cantonné à GitHub)* | — |

### Règles de longues phases et lancement Orca

- **Lancement Orca.** Passer `--agent`, `--model` et `--effort` quand supportés (`agy` correspond à `--agent antigravity` ; `qwen-code` et `opencode` n’acceptent pas `--effort`).
- **DeepSeek natif (`dsh`).** DeepSeek se lance directement avec `--agent dsh` et les modèles `["deepseek-account","deepseek-v4-pro"]` ou `["deepseek-account","deepseek-flash"]` (`orca agent models --agent dsh`), jamais via OpenCode.
- **Autres agents installés.** `cursor`, `grok` (`grok-4.7`) et `qwen-code` servent uniquement de remplaçants quand un quota principal tombe ; `copilot` reste cantonné à GitHub.
- **Modèle local (à l’essai).** **Muse Glimmer** (`meta/muse-glimmer` via LM Studio, prévu via `opencode`) est **à l’essai** et réservé aux **petites tâches** (retouche isolée, courte doc, petit script) ; ne pas l’utiliser pour l’architecture, la revue critique ou les données/sync.
- **Fin de lot fiable.** Faire un **commit** local ou laisser une **note de reprise** claire à la fin de chaque lot pour ne rien perdre si un quota tombe ou si une session s’arrête.
- **Basculer sur quota atteint.** Quand le quota d’un agent ou modèle tombe, passer au **remplaçant** suivant dans l’ordre du tableau.
- **Sobriété sur le raisonnement.** Réserver `high` au cadrage, données/sync, moteur de rendu, reverse engineering, revue critique et recherche complexe.
- **Coût et confidentialité OpenCode.** Les modèles API `anthropic/`, `openai/`, `google/` via OpenCode sont facturés à l’usage. Les modèles gratuits `opencode/*` **ne reçoivent pas de code privé**.
- **Point de départ non mesuré.** Ces choix d’agents, modèles et niveaux sont une base initiale à ajuster selon les résultats réels et la tenue des quotas.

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
