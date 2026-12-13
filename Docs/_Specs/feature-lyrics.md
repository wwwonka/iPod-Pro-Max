# Paroles : fournisseurs, filtres et conversion

Décisions associées : [[0009-Comptes, sections et plug-ins]], [[feature-plugins]], [[Sync musicale portable]], [[Soundtracks, Classical et tags sur l'iPod]], [[LCD du lecteur]].

## Cadre

- **Périmètre** : récupération en ligne des paroles (unitaire dans le Metadata Editor et en lot dans la bibliothèque), filtrage de qualité, stockage du LRC synchronisé sur l'iPod pour l'application, écriture du texte simple dans les tags et préparation pour l'iPod classique.
- **Plateformes** : logique entièrement dans les modules partagés (`PluginKit`, `MediaKit`, `iPodKit`), Foundation et `URLSession` uniquement. Aucune dépendance Apple ou d'interface dans le traitement.
- **Performance (AGENTS.md)** : zéro requête réseau au repos et zéro requête réseau automatique pendant la lecture depuis le LCD. Les lots bornent leur parallélisme aux quotas des services, jamais au nombre de cœurs CPU.

---

## 1. Chaîne de fournisseurs

Conformément à [[0009-Comptes, sections et plug-ins]], les fournisseurs de paroles sont interrogés dans un ordre fixe, du plus riche au plus universel :

1. **Spotify** (plug-in externe `spotify`, rôle `lyricsProvider` — actif uniquement si le plug-in est activé et connecté).
2. **Musixmatch** (fournisseur anonyme ou avec clé personnelle via `MusixmatchProvider`, rôle `lyricsProvider`).
3. **LRCLIB** (`LRCLIBProvider`, intégré, gratuit, sans compte ni clé d'API ; interroge `/api/get` avec titre, artiste, album et durée, puis `/api/search` en secours).
4. **YouTube Music** (plug-in externe `youtube-music`, rôle `lyricsProvider` — actif uniquement si le plug-in est activé et connecté).

### Règles de résolution

- **Arrêt au premier résultat valide** : dès qu'un fournisseur retourne des paroles qui passent les filtres de script et de validation (sections 2 et 3), la chaîne s'arrête.
- **Priorité au synchronisé (LRC)** : lorsqu'un fournisseur renvoie à la fois `syncedLyrics` et `plainLyrics`, on conserve les deux (le LRC pour l'app, le texte simple pour le tag du fichier) ; si `syncedLyrics` seul est fourni, le texte simple en est dérivé (section 4).
- **Piste instrumentale** : si un fournisseur retourne `instrumental == true` et que la piste n'a pas de paroles validées ailleurs, le résultat est considéré résolu comme **instrumental** : la chaîne s'arrête sans écrire de tag de paroles.

---

## 2. Filtre de script CJK

Les agrégateurs publics (notamment LRCLIB et Musixmatch) renvoient fréquemment des homonymes ou des traductions dans une écriture sans rapport avec le morceau (par exemple des paroles en chinois, japonais ou coréen pour un titre anglais court ou générique).

### Règles

- **Plages Unicode CJK surveillées** : idéogrammes CJK unifiés (`U+4E00…U+9FFF`, extensions A/B), hiragana (`U+3040…U+309F`), katakana (`U+30A0…U+30FF`), hangul (`U+AC00…U+D7AF`, jamo `U+1100…U+11FF`).
- **Requête non-CJK → réponse CJK** : si ni le titre, ni l'artiste, ni l'album de la requête ne contiennent de caractère CJK, toute réponse dont une part significative (par exemple ≥ 20 % des caractères lettres/idéographiques, hors ponctuation et espaces) appartient aux scripts CJK est **rejetée**.
- **Requête CJK → réponse purement non-CJK** : si le titre ou l'artiste de la requête contient du script CJK et que les paroles retournées ne contiennent **aucun** caractère CJK (uniquement du texte latin/romanisé), elles sont rejetées comme correspondance douteuse (sauf validation manuelle dans le Metadata Editor unitaire).
- **Effet d'un rejet** : le candidat est ignoré et la recherche passe au fournisseur suivant dans la chaîne ; rien n'est écrit dans le fichier ni dans le dossier `Lyrics/`.

---

## 3. Filtre de validation

Avant toute acceptation (et avant toute écriture dans le fichier ou dans `Lyrics/`), un résultat passe ces contrôles :

1. **Non-vide (`LyricsText.isReal`)** : un texte vide, composé uniquement de blancs, de sauts de ligne ou d'octets `\0` est rejeté.
2. **Instrumental strict** :
   - si `match.instrumental == true`, **aucun tag de paroles n'est écrit** dans le fichier audio ;
   - les textes qui ne contiennent qu'une mention de type `[Instrumental]`, `Instrumental` ou `(Instrumental)` (une seule ligne sans vrai texte chanté) sont également traités comme signal d'instrumental et **ne doivent jamais être écrits** comme tag de paroles ;
   - si le fichier contenait auparavant une frame `USLT` vide ou blanche, celle-ci est supprimée (`TagWriter` / `LyricsTagFixup`).
3. **Intégrité du LRC synchronisé** :
   - les horodatages sont analysés par `SynchronizedLyrics.parse` (format `[mm:ss.xx]` valide, ordre chronologique croissant, secondes `< 60`) ;
   - si la durée du morceau est connue (`durationMs > 0`), les horodatages ne doivent pas dépasser la durée réelle de façon aberrante (tolérance de +15 s pour les différences de master) ;
   - si le LRC échoue au contrôle temporel, il est écarté (on retombe sur `plainLyrics` s'il est valide, sinon le candidat est rejeté).
4. **Messages tronqués ou bannières** : les réponses contenant uniquement un avertissement commercial tronqué (ex. bannière de licence Musixmatch sans contenu exploitable ou longueur utile trop faible, < 2 lignes réelles hors mentions légales) sont rejetées afin de laisser la chance aux fournisseurs suivants.

---

## 4. Conversion LRC → texte

Conformément à [[Sync musicale portable]] (section « Décidé le 2026-12-07 ») et [[Soundtracks, Classical et tags sur l'iPod]] :

- **Pour l'application (affichage synchronisé dans le LCD)** :
  - le contenu LRC brut est enregistré à part sur l'iPod dans `Persistent Data/Hosts/<hostID>/Lyrics/<empreinte>.lrc`, indexé par l'empreinte du morceau ;
  - le lecteur LCD (`PlayerLCDModel` / `SynchronizedLyrics`) lit ce fichier localement sur tâche `.utility` annulable sans jamais interroger le réseau.
- **Pour le fichier audio et pour l'iPod (texte simple uniquement)** :
  - le tag du fichier (`USLT` sur MP3, `©lyr` sur MP4/M4A, `LYRICS` sur FLAC/Ogg) reçoit **toujours du texte simple**, jamais de balises LRC ni de frame `SYLT` ;
  - lors de la conversion LRC → texte simple :
    1. supprimer les lignes d'en-tête métadonnées LRC (`[ti:...]`, `[ar:...]`, `[al:...]`, `[au:...]`, `[by:...]`, `[offset:...]`, `[length:...]`, `[re:...]`, `[ve:...]`) ;
    2. supprimer tous les marqueurs d'horodatage (`[mm:ss]`, `[mm:ss.xx]`, `[mm:ss.xxx]` et les balises karaoké inline `<mm:ss.xx>`) ;
    3. supprimer les espaces superflus en début et fin de ligne et limiter les suites de lignes vides à une seule séparation de strophe ;
    4. vérifier `LyricsText.isReal` sur le résultat final avant toute écriture.
- **Compatibilité iPod classique au sync** :
  - sur l'iPod classique, seule la frame **ID3v2.3 `USLT`** est lue ([[Soundtracks, Classical et tags sur l'iPod]]) ;
  - `LyricsTagFixup.ensureID3v23` convertit les MP3 dotés de vraies paroles vers ID3v2.3 lors du transfert vers l'iPod ;
  - si un fichier contenait déjà des paroles LRC dans son tag avant passage par l'éditeur, la copie synchronisée sur l'iPod reçoit le texte converti sans horodatages, et `LyricsTagFixup.withoutLyrics` retire toute frame `USLT` vide.

---

## 5. Cache négatif et politesse

### Cache négatif

- **Emplacement** : `Persistent Data/Hosts/<hostID>/Lyrics/negative-cache.json` (écriture sûre atomique + `.bak` via `DeviceDataFolder`, groupée à la fin d'un lot ou d'une opération).
- **Clé** : empreinte du morceau accompagnée d'un condensat normalisé `(title, artist, album)` pour invalider automatiquement l'entrée si l'utilisateur corrige les tags.
- **Contenu** : date de vérification, statut (`notFound` ou `instrumental`), et fournisseurs interrogés.
- **Durée et contournement** :
  - en traitement **en lot**, une entrée négative récente (TTL par défaut : 30 jours) évite de ré-interroger inutilement les API ;
  - une action manuelle explicite sur un morceau (`Fetch Lyrics` dans le Metadata Editor) ignore le cache négatif et le met à jour avec le nouveau résultat.

### Politesse réseau

- **Concurrence bornée par service** : les appels réseau utilisent une fenêtre bornée adaptée aux quotas de chaque service (par exemple 2 requêtes concurrentes maximum vers LRCLIB / MusicBrainz-like, séquencement ou délai entre requêtes), jamais `activeProcessorCount`.
- **Identification** : chaque requête HTTP envoie un `User-Agent` explicite (`iPodProMax/1.0 (https://github.com/wwwonka/iPod-Pro-Max)`).
- **Respect des limites (`429` / `Retry-After`)** : en cas de réponse `429` ou d'erreur `rateLimited` renvoyée par un plug-in, le service est mis en pause le temps indiqué par `retryAfterSeconds` (ou un délai de repli borné) sans boucle agressive d'essais.
- **Zéro travail à vide** : aucune tâche périodique ni rafraîchissement automatique en arrière-plan.

---

## 6. Partage cœur / plug-in

Selon le principe de [[feature-plugins]] (« **les plug-ins rapportent des faits, le cœur décide** ») :

| Responsabilité | Côté plug-in (`lyricsProvider` dans `PluginKit` / processus externe) | Côté cœur (`MediaKit`, `iPodKit`, app) |
| --- | --- | --- |
| Requête réseau / auth compte | Appelle le service distant (Spotify, Musixmatch, LRCLIB, YouTube Music) avec un `LyricsQuery` | Enchaîne les fournisseurs dans l'ordre défini |
| Résultat brut | Retourne `LyricsMatch(source, plainLyrics, syncedLyrics, instrumental)` ou une erreur (`notFound`, `rateLimited`, `network`, `unauthorized`) | Applique le filtre de script CJK et le filtre de validation |
| Paroles LRC | Renvoie `syncedLyrics` tel que reçu | Sauvegarde `<empreinte>.lrc` dans `Hosts/<hostID>/Lyrics/` et convertit LRC → texte |
| Cache & quotas | Signale `rateLimited(retryAfterSeconds)` | Gère le cache négatif, le rythme du lot et la file |
| Écriture des tags & bibliothèque | **Jamais** (n'accède ni aux fichiers audio ni à `library.json`) | Écrit le texte simple via `TagWriter`, met à jour `PortableLibraryCache` et prépare l'ID3v2.3 au sync |
