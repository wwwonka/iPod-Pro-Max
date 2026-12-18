# Plug-ins : architecture et guide pour les agents

Décision : [[0008-Plug-ins hors processus]]. Contrat de référence : [[feature-plugins]].

Chaque service externe (Spotify, Soulseek, yt-dlp, YouTube Music, Deezer…) est un exécutable séparé qui dialogue avec l'application en **JSON-RPC 2.0** (un message JSON UTF-8 par ligne) sur `stdin`/`stdout`. L'application n'embarque aucune logique propre à un service : le cœur (`PluginKit` et les moteurs applicatifs) ne connaît que des **rôles** indépendants.

## Composants dans `Sources/Kits/PluginKit/`

| Fichier | Rôle |
|---|---|
| `Types.swift` | Rôles (`PluginRole`), `TrackRef`, `Playlist`, `Candidate`, `Availability`, `QualityPolicy`, `ShareIndexEntry`, erreurs et valeurs JSON. |
| `Protocols.swift` | Protocoles Swift par rôle (`PlaylistSource`, `PlaylistReorderable`, `PlaylistEditable`, `PlaylistBrowsable`, `Resolver`, `Downloader`, `ShareProvider`, `MetadataLookupProvider`, `LyricsLookupProvider`) et protocoles optionnels (`PluginConfigurable`, `PluginAccountHandling`, `PluginActionHandling`). |
| `MetadataFinder.swift`, `LyricsProvider.swift` | Fournisseurs intégrés déplacés de MediaKit (MusicBrainz, AcoustID, iTunes, LRCLIB, Musixmatch). |
| `SHA1.swift`, `SHA256.swift` | Hashes portables en Swift pur (`PluginSHA1`, `SHA256`) utilisables par les plug-ins (révision déterministe, signature `SAPISIDHASH` YouTube Music) sans `CryptoKit`. |
| `PluginMain.swift` | Boucle JSON-RPC côté plug-in (`PluginMain.run(roles:)`), gestion de `$/cancelRequest`, limitation de `$/progress` (≤ 4/s), arrêt automatique à la fermeture de `stdin`. |
| `ExternalPlugin.swift` | Adaptateur côté app, conforme à tous les protocoles de rôle, avec partage de processus entre opérations concurrentes, `shutdown` sans minuteur d'inactivité et suivi des plantages (3 en 60 s → état Error). |
| `Manifest.swift`, `SVGPath.swift` | Lecture et validation de `plugin.json`, sélection de l'exécutable par OS/architecture, validation du badge SVG à un seul tracé (`M`, `L`, `C`, `Z`). |
| `PluginPackage.swift`, `ZipArchive.swift` | Vérification et création de paquets `.ippmplugin` (archive ZIP + `SHA256SUMS` en Swift pur). |
| `PluginRegistry.swift`, `SafeStorage.swift` | Découverte dans `Plug-ins/` et dossiers non empaquetés, `plugins.json`, réglages/secrets atomiques avec `.bak`, installation et suppression atomiques. |
| `PluginCLI.swift` | Moteur des commandes `ipodpromax plugin new|test|pack|install`. |

## Règles de portabilité (obligatoires)

Un plug-in compile et tourne sur **macOS, Windows et Linux** :
- importer uniquement `Foundation` et `PluginKit` (plus éventuellement une cible C portable isolée pour le réseau bas niveau) ;
- **interdits** : `Network.framework`, `Combine`, `os.Logger`, `CryptoKit` (utiliser `PluginKit.SHA256`), `Compression`, `AppKit` ;
- écrire les journaux bruts uniquement sur `stderr` ou via `$/log` — **jamais sur `stdout`**, réservé aux messages JSON-RPC ;
- `PluginMain.run(roles:)` s'arrête dès que `stdin` se ferme (EOF) pour ne laisser aucun processus orphelin.

## Marche à suivre pour ajouter un plug-in

Un agent qui écrit un nouveau plug-in ne touche **ni au moteur d'abonnements, ni aux Préférences, ni aux autres plug-ins**.

Partir du modèle exécutable **`Plugins/Template/`** (ou de `swift run ipodpromax plugin new <Nom> --role <rôle>`), dont le guide pas à pas dans `Plugins/Template/README.md` détaille la copie, le renommage, le choix des rôles, la compilation, la vérification de conformité (`ipodpromax plugin test`), l'empaquetage `.ippmplugin` et l'installation.

Règles d'architecture à respecter dans ce dépôt :
- pour un `PlaylistSource` réel, s'inspirer de `Plugins/Spotify/` et `Plugins/YouTubeMusic/` (calcul déterministe de `Playlist.revision`, `urlPatterns`, `badge.svg` à un seul `<path>` monochrome carré) ;
- tout plug-in livré avec l'app déclare sa cible exécutable dans le `Package.swift` racine (dépendante uniquement de `"PluginKit"`), et `Tools/Build/` l'empaquette automatiquement dans `Build/iPod Pro Max/Plug-ins/` — seul `Plugins/Template/` en est explicitement exclu ;
- chaque nouveau plug-in est couvert par des tests dans `Tests/PluginKitTests/`.

## Annexe A : protocole JSON-RPC 2.0

Transport : **une ligne JSON UTF-8 terminée par `\n` par message**, sur `stdin` (app → plug-in) et `stdout` (plug-in → app). Taille maximale d'une ligne : **16 Mio** (`messageTooLarge` au-delà).

| Méthode | Sens | Paramètres → résultat |
| --- | --- | --- |
| `initialize` | app → plug-in | `{apiVersion, host:{os, arch, appVersion, onIPod}, paths:{data, cache, temp, ffmpeg}, settings, config}` → `{roles, version}` |
| `shutdown` | app → plug-in | `{}` → `{}` |
| `settings/changed` | notification app → plug-in | `{settings}` |
| `account/login` | app → plug-in | `{key, fields}` → `{status, displayName}` ou `{openURL}` (OAuth ; résultat final via `account/status`) |
| `account/logout`, `account/status` | app → plug-in | `{}` → `{status, displayName?}` |
| `action/<key>` | app → plug-in | `{}` → `{message?}` |
| `source/fetch` | app → plug-in | `{url}` → `{playlist: Playlist, tracks: [TrackRef]}` |
| `source/reorder` | app → plug-in | `PlaylistReorderRequest` → `{}` (optionnel, `PlaylistReorderable`) |
| `source/addTracks` | app → plug-in | `PlaylistAddTracksRequest` → `{added, notFoundTitles}` (optionnel, `PlaylistEditable`) |
| `source/removeTracks` | app → plug-in | `PlaylistRemoveTracksRequest` (`playlistID`, `trackIDs`, `itemUIDs`) → `{}` (optionnel, `PlaylistEditable`) |
| `source/rename` | app → plug-in | `PlaylistRenameRequest` (`playlistID`, `name`) → `{}` (optionnel, `PlaylistEditable`) |
| `source/createPlaylist` | app → plug-in | `PlaylistCreateRequest` (`name`, `description?`) → `PlaylistCreateResult` (`playlist`, `url`) (optionnel, `PlaylistEditable`) |
| `source/setArtwork` | app → plug-in | `PlaylistArtworkRequest` (`playlistID`, `jpegData?`) → `{}` (optionnel, `PlaylistEditable`) |
| `source/listUserPlaylists` | app → plug-in | `{}` → `SourceListPlaylistsResult` (`playlists: [RemotePlaylistSummary]`) (optionnel, `PlaylistBrowsable`) |
| `resolver/search` | app → plug-in | `{track: TrackRef, policy}` → `{candidates}` (liste finale) ; partiels via notification `resolver/candidates` `{requestID, candidates}` |
| `downloader/download` | app → plug-in | `{candidate, destinationDir}` → `{path}` |
| `share/setIndex` | app → plug-in | `{part, lastPart, entries:[{virtualPath, realPath, size, bitrateKbps?, durationMs?}], uploadSlots}` → `{}` |
| `share/stop` | app → plug-in | `{}` → `{}` |
| `metadata/search` | app → plug-in | `MetadataQuery` → `{matches: [MetadataMatch]}` |
| `lyrics/fetch` | app → plug-in | `LyricsQuery` → `{match: LyricsMatch?}` |
| `$/cancelRequest` | notification app → plug-in | `{id}` |
| `$/progress` | notification plug-in → app | `{requestID, done, total?, message?}` (au plus 4/s par requête) |
| `$/log` | notification plug-in → app | `{level: "debug"/"info"/"warning"/"error", message}` |
| `$/status` | notification plug-in → app | `{state: "connecting"/"ready"/"error", message?}` |

- `share/setIndex` est découpé en morceaux d'au plus **5 000 entrées** (`part` numéroté à partir de 0, `lastPart: true` sur le dernier).
- Suppression rapide côté Spotify (`SpotifySource.removeTracks`) : évite le scraping à chaud des bundles JS lorsque le hash Pathfinder `removeItemsFromPlaylist` n'est pas encore en cache (`.spotify-hashes.json`), en basculant directement sur une unique requête `spclient` (`REM`) ; côté hôte (`OnlinePlaylistEdits`), le rafraîchissement complet distant après suppression est ignoré s'il ne reste aucun doublon du même identifiant dans la playlist.

Codes d'erreur (`error.data.code`) :
`cancelled`, `notFound`, `unauthorized`, `rateLimited` (avec `retryAfterSeconds`), `network`, `apiChanged`, `unsupported`, `wrongResolver`, `internal`.
Le champ `error.message` est en anglais et peut être affiché tel quel dans l'interface.

## Annexe B : manifeste `plugin.json` et paquet `.ippmplugin`

Champs obligatoires : `id` (`[a-z0-9-]+`, identique au nom du dossier installé), `name`, `version`, `apiVersion` (`1`), `description`, `roles`, `executable` (`macos`, `windows-x64`, `windows-arm64`, `linux-x86_64`, `linux-aarch64`).

`playlistFeatures.identifiesUnofficialTracks` déclare que la source renseigne `TrackRef.authenticity` (`officialAudio`, `officialVideo`, `unofficial` ; absent = inconnu, traité comme officiel) : l'app propose alors « Keep unofficial tracks out of library » ([[0016-Filtrage des pistes non officielles par plug-in et liste de lecture]]).

Champs optionnels : `author`, `license`, `serviceName`, `urlPatterns`, `badge`, `requiresConsent` (`"p2p"` ou `"scraping"`), `settings`, `config`.

Types de réglages supportés par les Préférences : `bool`, `string`, `secret`, `int` (`min`, `max`, `unit`), `enum` (`options: [{value, label}]`), `orderedList` (`options`), `folder` (`default: "downloads"`), `account` (`fields`, `oauth`, `autoIdentity`), `action` (`label`), `note` (`text`). Chaque réglage accepte `help` et `visibleIf: {key, equals}`.

Un fichier `.ippmplugin` est une archive ZIP contenant `plugin.json`, `bin/`, `SHA256SUMS` (couvrant tous les autres fichiers) et optionnellement `vendor/`, `badge.svg`, `LICENSE`, `README.md`.
