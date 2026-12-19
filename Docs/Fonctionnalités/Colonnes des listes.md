# Colonnes des listes

Le catalogue est `trackColumns` (`Sources/Logic/Library/TrackColumn.swift`). Les identifiants sont stables : `settings.json` les utilise pour l’ordre, la visibilité et la largeur de chaque liste.

## Colonnes facultatives

`albumArtist`, `genre`, `composer`, `discNumber`, `rating`, `comment`, `grouping`, `bpm`, `bitrate`, `size`, `kind` et `dateModified` sont masquées partout tant que l’utilisateur ne les ajoute pas depuis le menu de l’en-tête.

- Les anciens réglages n’enregistrent que les colonnes masquées. Une colonne nouvelle y serait donc prise pour une colonne visible. Les colonnes facultatives affichées sont enregistrées à part, dans `shownTrackColumnsByList` ; sans cette mention, elles restent masquées.
- Une valeur absente reste vide et se trie en premier dans l’ordre croissant. Album Artist ne reprend jamais Artist.
- Disc et Rating se trient par valeur numérique. Rating va de 1 à 5 étoiles ; 0 signifie « pas de note » (`LibraryTrack.rating`, multiplié par 20 sur l’iPod).
- Comments et Grouping affichent le texte du fichier ; BPM un entier, vide si la valeur est absente ou nulle ; Bit Rate `N kbps`, vide à zéro.
- Size s’affiche avec `ByteCountFormatter` (style fichier) et se trie sur la taille en octets.
- Kind affiche l’extension en majuscules, suivie de `(Lossless)` quand `isLossless` est vrai (`Lossless` seul si l’extension manque).
- Date Modified s’affiche comme Date Added (`AAAA-MM-JJ`) mais se trie sur `dateModified`.
- Les listes de l’onglet iPod et les podcasts ne remplissent pas encore ces colonnes : ils ne proposent aucune colonne facultative dans le menu et les gardent masqués même si une préférence enregistrée les mentionne. Changer une autre colonne dans ces listes conserve ces préférences intactes.
- Windows et Linux gardent les colonnes d’origine jusqu’à leur portage (`columns`, dans `TrackTable.swift`).

## Prochaines colonnes possibles sur `LibraryTrack`

| État | Champs |
|---|---|
| Lus dans le fichier, prêts à projeter | Track Count, Disc Count, Compilation, Lyrics (`hasLyrics`), Section (`resolvedSection`) |
| Lu, avec une réserve | Sample Rate : la valeur par défaut du modèle est 44 100, impossible à distinguer d’une valeur inconnue |
| Saisis dans l’éditeur seulement, vides à l’import | Sort Title/Artist/Album/Album Artist/Composer, Equalizer, Volume Adjustment, Remember Position, Skip When Shuffling |
| Propres aux vidéos | Dimensions, Category |
| Présents dans le modèle, mais sans source | Play Count et Last Played (`SyncEngine` les lit dans `trackStats`, que rien ne reporte dans la bibliothèque), ISRC, Start Time, Stop Time |
| Absents du modèle | Skip Count et Last Skipped, Release Date, Work et Movement |
