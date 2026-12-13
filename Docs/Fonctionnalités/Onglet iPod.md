# Onglet iPod

Comme dans iTunes : sous l'iPod dans la sidebar, on voit **tout ce qui est réellement sur l'appareil**, quel que soit l'ordi qui l'y a mis, et on peut le gérer.

## Ce qu'on voit
- Musique, Vidéos, Podcasts, Livres audio et Playlists de l'iPod. On réutilise **les mêmes vues** que la bibliothèque (par artiste ou tableau triable), alimentées par le DB de l'iPod plutôt que par `library.json`.
- Pour chaque piste, une pastille de provenance : « cet ordi », « MacBook de Julien » (un autre ordi, d'après le [[Manifeste et propriété des pistes]]) ou « inconnu ».
- Les compteurs de lecture, la note et la date du dernier passage lus sur l'iPod.

## Ce qu'on peut faire
- **Modifier les tags** : on réécrit seulement l'iTunesDB, le fichier audio n'est pas touché.
- **Supprimer** des pistes ou des playlists, y compris celles d'un autre ordi. C'est explicite, avec confirmation.
- **Copier vers la bibliothèque de cet ordi** : on récupère le fichier depuis l'iPod et on l'importe. Comme on ne gère que des iPod sans DRM, c'est possible.
- Glisser des pistes de la bibliothèque vers l'onglet iPod : c'est le glisser-vers-l'iPod existant.

## Comment
- Lecture : `ITunesDBReader` (existant) et `ArtworkDB` pour les pochettes. Le chargement se fait au montage, en arrière-plan, et le résultat est gardé en mémoire.
- Écriture : `ITunesDBWriter` et `Hash58` (existants), mis en file avec les syncs dans `SyncCoordinator`. On n'écrit jamais deux fois en même temps sur le DB.
- Les modifications sont groupées : plusieurs modifications rapides donnent une seule réécriture du DB.

Livré en phase 2, **dans l'app SwiftUI actuelle**, avant toute la partie multiplateforme. Voir [[Phases]].

## État au 29 novembre 2026
- La page iPod a des onglets **Summary | Music**. Music liste toutes les chansons de l'iPod (sans podcasts, vidéos ni livres audio) dans la `TrackTable` native.
- **Supprimer** : sélection, puis touche Supprimer ou menu « Delete from iPod », après confirmation. `DeviceTrackRemoval` (iPodKit) efface les fichiers, retire les pistes de l'iTunesDB et de ses playlists, et réécrit la base. Il retire aussi les mêmes positions du fichier *Play Counts* (ses entrées suivent l'ordre de la base) et du `manifest.json`. La base est écrite en premier : si l'écriture échoue, l'iPod reste tel quel. La suppression « tient » l'iPod dans `MusicTransfer` (`beginEdit`/`endEdit`) : aucun transfert ne démarre pendant ce temps, et les chansons glissées entre-temps partent ensuite. Progression et résultat s'affichent sur l'écran du lecteur.
- Pas encore : édition des tags, pastille de provenance, copie vers la bibliothèque, autres onglets. Confirmation pas encore faite sous Windows et Linux (rien n'y est supprimé).

## État au 12 décembre 2026
- **On This iPod (`Music` sur la page iPod)** : lit l'`iTunesDB` et l'`ArtworkDB` de l'appareil sans modifier la base pendant la lecture (avec préchargement de la piste suivante), propose le filtre **Only songs not in this library** et l'action **Import Songs from iPod…** (`OnDeviceMusicService`).
- **Sync & sélection par appareil** : panneau **Sync** sur la page de l'iPod (sélection automatique ou manuelle dans `SyncSelectionStore`, retour à `Automatic` après confirmation, synchronisation miroir préservant les pistes des autres hôtes sauf si `Remove songs that aren't in this library` est coché, progression et annulation dans `PlayerActivityController` sur le LCD).
