## Résumé

- Closes #...
- Changements principaux :

## Vérifications V1 macOS

- [ ] `Tools/Build/build.sh mac` passe sur macOS.
- [ ] `swift test` passe.
- [ ] Fonctionnalité vérifiée au lancement avec `Tools/Build/build.sh mac --run`.
- [ ] Aucun timer, sondage ou accès disque inutile au repos.
- [ ] Aucun chemin local personnel, secret ou donnée privée dans le diff.
- [ ] Documentation publique et captures mises à jour si nécessaire.

## Compatibilité

- [ ] Aucun changement volontaire hors périmètre macOS.
- [ ] Les fichiers partagés restent compatibles avec la future portabilité Windows/Linux.
- [ ] La page LCD/player utilise `PlayerActivityController` pour les messages utilisateur.

## Captures ou mesures

<!-- Ajoutez uniquement des captures et mesures réelles. -->
