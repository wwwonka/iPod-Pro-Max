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

## Inventaire exact de la liste validée

### Livrées ou déjà disponibles

- Album
- Album Artist
- Rating
- Artist
- Beats Per Minute
- Bit Rate
- Comments
- Composer
- Date Added
- Date Modified
- Disc Number
- Favorite
- Genre
- Grouping
- Kind
- Size
- Time
- Track Number
- Year

Ces colonnes sont alimentées par `LibraryTrack`/`TrackRow`; Track Number utilise `number` et Date Added est déjà affichée et triée par date.

### Livrées après le lot, sans compteur iPod ajouté

- Last Played et Plays : aucune colonne ajoutée dans ce lot. `SyncEngine` lit Play Counts iPod dans `SyncResult.trackStats`, avec compteurs, date de dernière lecture et note, mais rien ne reporte `trackStats` vers `LibraryTrack.playCount`/`lastPlayed`. Ce fonctionnement reste donc constaté sans branchement nouveau.

### Champs demandés restant sans colonne sûre

| Champ(s) | Raisons exactes |
|---|---|
| Album Rating | `LibraryTrack.rating` couvre la note du morceau (0 à 5 étoiles), pas une note distincte d’album. Aucun champ Album Rating confirmé n’est disponible. |
| Category | `LibraryTrack.videoCategory` existe pour les vidéos, mais n’est pas projeté dans `TrackRow` avec une source vérifiée pour toutes les listes. |
| Cloud Download, Cloud Status | Aucun état fiable vérifié dans le modèle des listes; les sources de téléchargement ne fournissent pas ces colonnes. |
| Description | Aucun champ de description vérifié dans `LibraryTrack` ou `TrackRow`. |
| Equalizer, Volume Adjustment | Ces champs peuvent exister dans l’éditeur ou sur l’iPod, mais ne sont pas alimentés de manière fiable depuis les fichiers importés. |
| Last Skipped, Skips | Aucun champ ni événement de saut disponible dans le modèle ou le résultat de sync. |
| Movement Name, Movement Number, Work | Absents du modèle vérifié. |
| Purchase Date, Release Date | Absents du modèle vérifié; aucune métadonnée importée confirmée. |
| Sample Rate | L’import lit une valeur réelle depuis les fichiers, mais `LibraryTrack.sampleRate` vaut aussi 44 100 par défaut. La valeur ne permet pas de distinguer une mesure fiable d’une inconnue, donc aucune colonne sûre n’a été ajoutée. |
| Sort Album, Sort Album Artist, Sort Artist, Sort Composer, Sort Title | Les champs existent dans `LibraryTrack`, mais sont saisis dans l’éditeur ou absents de l’import vérifié. |
