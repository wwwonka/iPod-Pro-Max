# 0016-Filtrage des pistes non officielles par plug-in et liste de lecture

- **Statut** : acceptée, le 2026-12-17, décision du propriétaire.
- **Contexte** : les playlists YouTube Music mêlent les titres audio officiels, les clips officiels et des vidéos ou des envois de particuliers. Le plug-in écrasait les deux derniers dans un seul `isVideo`, et ces envois entraient dans la bibliothèque comme le reste. L'utilisateur veut les écouter depuis ses playlists sans qu'ils encombrent sa bibliothèque.
- **Décision** :
  - `TrackRef.authenticity` (`PluginKit`) dit d'où vient une entrée : `officialAudio`, `officialVideo` ou `unofficial`. Absent, c'est inconnu, et traité comme officiel. YouTube Music y traduit `MUSIC_VIDEO_TYPE_ATV` (audio officiel), `OMV` et `OFFICIAL_SOURCE_MUSIC` (vidéo officielle), tout autre type vidéo (dont `UGC`) ou, sans type ni album, une miniature vidéo (non officiel) ;
  - un plug-in déclare `playlistFeatures.identifiesUnofficialTracks` dans son manifeste. L'app ne nomme aucun service ;
  - chaque abonnement d'un tel plug-in porte l'option « Keep unofficial tracks out of library », cochée à la création, réversible depuis le clic droit de la sidebar, le menu `…` de la playlist, la fiche *Edit Playlist* (case affichée uniquement si l'abonnement vient d'un plug-in compatible ou a déjà l'option cochée) et le clic droit sur une tuile dans `All Playlists` (y compris lorsque la playlist est vide). Les abonnements antérieurs restent sans l'option ;
  - une piste est hors bibliothèque si elle a été apportée par un plug-in (`sourcePluginID`), qu'une playlist la déclare non listée, et qu'aucune autre playlist ne la contient sans cette réserve. Les fichiers de l'utilisateur ne sont donc jamais masqués ;
  - hors bibliothèque, elle quitte Songs, Recently Added, Albums, Artists, Soundtracks, Classical, les compteurs et la recherche de la bibliothèque. Elle reste dans ses playlists (jouable, téléchargeable, synchronisée sur l'iPod avec elles) et dans Favorites ;
  - la règle est enregistrée dans `library.json` (`unlistedTrackIDs` de chaque playlist) : elle vaut dès le lancement et suit les modifications de playlists, sans attendre `subscriptions.json` ;
  - un rafraîchissement complète l'`authenticity` des entrées déjà là, même quand la `revision` de la playlist n'a pas changé. Cocher l'option relit la playlist (sans rien télécharger) si des entrées ne la connaissent pas ; si une activité est en cours sur la playlist, la relecture attend sa fin ;
  - l'option n'est montrée que si le plug-in déclare la capacité, sauf si elle est déjà cochée (plug-in remplacé ou retiré), pour rester décochable ;
  - `sourcePluginID` et `sourceTrackID` ne sont pas dans les tags : un rescan de dossier les reprend de la piste connue.
- **Conséquences** :
  - une piste retirée de la playlist abonnée, ou dont l'abonnement est quitté en gardant la musique, réapparaît dans la bibliothèque : une piste gardée n'est jamais invisible partout ;
  - le choix d'un iPod « Entire library » envoie aussi ces pistes, puisqu'il envoie les playlists ;
  - `Library.allRows` ne contient que la bibliothèque listée ; `Library.songRows` sert à retrouver n'importe quelle piste par son identifiant ;
  - `LibraryTrack.isVideoSound`, qui regroupe les sons de vidéos sans album, n'est pas changé ici.
