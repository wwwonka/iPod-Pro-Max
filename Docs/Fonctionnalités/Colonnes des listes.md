# Colonnes des listes

Le catalogue est `trackColumns` (`Sources/Logic/Library/TrackColumn.swift`). Les identifiants sont stables : `settings.json` les utilise pour l’ordre, la visibilité et la largeur de chaque liste.

## Colonnes facultatives

`albumArtist`, `genre`, `composer`, `discNumber`, `rating`, `comment`, `grouping`, `bpm`, `bitrate`, `size`, `kind`, `dateModified`, `trackCount`, `discCount`, `compilation`, `lyrics` et `section` sont masquées partout tant que l’utilisateur ne les ajoute pas depuis le menu de l’en-tête.

- Les anciens réglages n’enregistrent que les colonnes masquées. Une colonne nouvelle y serait donc prise pour une colonne visible. Les colonnes facultatives affichées sont enregistrées à part, dans `shownTrackColumnsByList` ; sans cette mention, elles restent masquées.
- Une valeur absente reste vide et se trie en premier dans l’ordre croissant. Album Artist ne reprend jamais Artist.
- Disc et Rating se trient par valeur numérique. Rating va de 1 à 5 étoiles ; 0 signifie « pas de note » (`LibraryTrack.rating`, multiplié par 20 sur l’iPod).
- Comments et Grouping affichent le texte du fichier ; BPM un entier, vide si la valeur est absente ou nulle ; Bit Rate `N kbps`, vide à zéro.
- Size s’affiche avec `ByteCountFormatter` (style fichier) et se trie sur la taille en octets.
- Kind affiche l’extension en majuscules, suivie de `(Lossless)` quand `isLossless` est vrai (`Lossless` seul si l’extension manque).
- Date Modified s’affiche comme Date Added (`AAAA-MM-JJ`) mais se trie sur `dateModified`.
- Track Count et Disc Count se lisent dans les métadonnées du fichier et se trient par valeur numérique.
- Compilation, Lyrics et Section affichent respectivement l’indicateur de compilation, la présence de paroles et la section résolue du morceau. Lyrics reste vide sans paroles fiables.
- Les listes de l’onglet iPod et les podcasts ne remplissent pas encore ces colonnes : ils ne proposent aucune colonne facultative dans le menu et les gardent masqués même si une préférence enregistrée les mentionne. Changer une autre colonne dans ces listes conserve ces préférences intactes.
- Windows et Linux gardent les colonnes d’origine jusqu’à leur portage (`columns`, dans `TrackTable.swift`).

## Inventaire final des colonnes demandées

| État | Champs | Motif |
|---|---|---|
| Déjà disponibles | Track Number, Date Added | `Track Number` est la colonne `number`; `Date Added` est déjà alimentée, affichée et triée par date. |
| Ajoutées | Track Count, Disc Count, Compilation, Lyrics, Section | Sources confirmées dans les métadonnées de fichier et/ou dans `LibraryTrack`; elles sont facultatives, masquées par défaut et refusées dans les listes Podcasts/iPod. |
| Valeur présente mais non alimentée | Play Count, Last Played | `LibraryTrack` les porte, mais `SyncEngine` remplit uniquement `SyncResult.trackStats`; aucun appel ne reporte ces compteurs dans la bibliothèque. |
| Métadonnées fichier à importer | Sample Rate | `LibraryTrack.sampleRate` est rempli par l’extracteur, mais sa valeur vaut 44 100 par défaut : elle ne permet pas de distinguer une mesure réelle d’une inconnue. |
| Métadonnées fichier à importer | Sort Title/Artist/Album/Album Artist/Composer | Les champs existent dans le modèle/éditeur, mais restent saisis dans l’éditeur ou absents de l’import actuel. |
| Métadonnées fichier à importer | ISRC | Le champ existe dans `LibraryTrack`, mais aucune source confirmée ne l’alimente actuellement. |
| Compteurs/événements manquants | Skip Count, Last Skipped | Aucun champ ni événement de lecture disponible dans le modèle actuel. |
| Compteurs/événements manquants | Remember Position, Skip When Shuffling | Champs Apple/iPod présents dans le modèle, mais sans compteur ni événement fiable à exposer comme colonne. |
| Champs spécifiques Apple Music | Equalizer, Volume Adjustment, Start Time, Stop Time | Pas de source vérifiée dans les métadonnées importées; ne sont pas simulés par une colonne. |
| Champs spécifiques Apple Music | Release Date, Work, Movement, Dimensions, Category | Pas de source vérifiée dans le modèle ou l’import actuel. |
