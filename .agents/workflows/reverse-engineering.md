# Workflow : Reverse engineering

Analyse de firmwares, binaires et protocoles iPod avec `/Applications/IDA Professional 9.4.app` pour **iPod Pro Max** et **iPod Firmware Reverse Engineering** (3 à 5 agents max).

## Étapes et qui fait quoi

1. **Cible et cadre** (`Project Captain` + `Reverse Engineer`) : définit la question d’interopérabilité, l’empreinte du binaire analysé (stocké **hors du dépôt**) et le critère d’arrêt.
2. **Analyse scriptée IDA** (`Reverse Engineer`) : exécute `idat -A -S"<script.py>"` ou `idalib` (pas de serveur MCP supposé) ; recoupe avec `Web Researcher` (docs publiques uniquement, sans exposer de binaire privé).
3. **Synthèse factuelle** (`Reverse Engineer` + `Technical Writer`) : produit une spec d’interopérabilité propre séparant **faits observés** et **hypothèses**, sans aucun code ni ressource Apple.
4. **Implémentation optionnelle** (`Core Engineer` + `Code Reviewer` + `App Tester`) : traduit la spec validée dans `iPodKit`/`DeviceKit`, revue et tests sur fixture (boucle debug puis build universel avant fusion).

## Parallélisme

- **Autorisé** : `Reverse Engineer` (analyse statique locale IDA) et `Web Researcher` (sources publiques open source) en parallèle ; puis `Technical Writer` sur `Docs/` pendant la revue si périmètres séparés.
- **Sérialisé** : un seul écrivain par fichier ; **un seul build Swift à la fois** si une phase d’implémentation suit.

## Preuve à fournir

- Rapport daté distinguant **faits observés** (version/hash binaire, adresses, chaînes, xrefs) et **hypothèses**, scripts IDAPython/`idalib` reproductibles et commandes `idat` exactes ; zéro `.idb`/`.i64`/binaire dans `git status`.

## Points où Julien décide

- Autorisation d’analyser un nouveau binaire ou dump ;
- **Accord explicite obligatoire avant tout test matériel ou flash d’un appareil réel** ;
- Passage vers l’implémentation dans iPod Pro Max et accord avant push/fusion.

## Plafond et repli quota

- **2 allers-retours de correction maximum** sur la spec ou son implémentation ; si un verrou matériel/binaire bloque, arrêt et point avec Julien.
- **Repli quota** : conserver scripts et note de faits/hypothèses dans le worktree (hors binaires/bases IDA), puis basculer sur `codex / gpt-6.3-astra`, `agy / gemini-4-neon`, `dsh / ["deepseek-account","deepseek-v4-pro"]` ou `grok / grok-4.7`.
