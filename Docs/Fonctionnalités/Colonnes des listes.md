# Colonnes des listes

Le catalogue est `trackColumns` (`Sources/Logic/Library/TrackColumn.swift`). Les identifiants sont stables : `settings.json` les utilise pour l’ordre, la visibilité et la largeur de chaque liste.

## Colonnes facultatives

`albumArtist`, `genre`, `composer`, `discNumber` et `rating` sont masquées partout tant que l’utilisateur ne les ajoute pas depuis le menu de l’en-tête.

- Les anciens réglages n’enregistrent que les colonnes masquées. Une colonne nouvelle y serait donc prise pour une colonne visible. Les colonnes facultatives affichées sont enregistrées à part, dans `shownTrackColumnsByList` ; sans cette mention, elles restent masquées.
- Une valeur absente reste vide et se trie en premier dans l’ordre croissant. Album Artist ne reprend jamais Artist.
- Disc et Rating se trient par valeur numérique. Rating va de 1 à 5 étoiles ; 0 signifie « pas de note » (`LibraryTrack.rating`, multiplié par 20 sur l’iPod).
- Les listes de l’onglet iPod et les podcasts ne remplissent pas encore ces colonnes. La base de l’iPod contient pourtant ces champs.
- Windows et Linux gardent les colonnes d’origine jusqu’à leur portage (`columns`, dans `TrackTable.swift`).

## Prochaines colonnes possibles sur `LibraryTrack`

| État | Champs |
|---|---|
| Lus dans le fichier, prêts à projeter | Comment, Grouping, BPM, Track Count, Disc Count, Compilation, Bit Rate, Size, Kind (extension et `isLossless`), Date Modified, Lyrics (`hasLyrics`), Section (`resolvedSection`) |
| Lu, avec une réserve | Sample Rate : la valeur par défaut du modèle est 44 100, impossible à distinguer d’une valeur inconnue |
| Saisis dans l’éditeur seulement, vides à l’import | Sort Title/Artist/Album/Album Artist/Composer, Equalizer, Volume Adjustment, Remember Position, Skip When Shuffling |
| Propres aux vidéos | Dimensions, Category |
| Présents dans le modèle, mais sans source | Play Count et Last Played (`SyncEngine` les lit dans `trackStats`, que rien ne reporte dans la bibliothèque), ISRC, Start Time, Stop Time |
| Absents du modèle | Skip Count et Last Skipped, Release Date, Work et Movement |
