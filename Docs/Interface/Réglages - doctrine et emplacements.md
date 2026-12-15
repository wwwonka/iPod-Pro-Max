# Réglages : doctrine et emplacements

Décisions associées : [[0001-Bibliothèque sur l'hôte, données de l'iPod sur l'iPod]], [[0007-Application entièrement portable]], [[0009-Comptes, sections et plug-ins]], [[0010-Sync selection stockée sur chaque iPod]], [[0013-Organisation des fichiers de la bibliothèque]].
Specs et références liées : [[Sur l'iPod]], [[Sur l'hôte]], [[Fenêtre des préférences]], [[Onglet iPod]], [[feature-plugins]].

---

## 1. Doctrine

Quatre principes gouvernent où vit chaque réglage et où l'utilisateur le trouve :

1. **Application entièrement portable (ADR 0007)** : aucun réglage ni cache durable de l'app n'est écrit dans `~/Library/Application Support` ou `UserDefaults`. Tout l'état persistant voyage sur l'iPod sous `<iPod>/iPod Pro Max/Persistent Data/` (et sous `Build/iPod Pro Max/Persistent Data/` en développement). Seul le cache média jetable (`TemporaryMediaCache` : spectre, waveforms, scratch) réside dans le dossier temporaire de l'OS.
2. **Séparation par portée (ce qui suit l'iPod vs la bibliothèque vs l'hôte)** :
   - **Réglages globaux de l'app** (apparence, lecture, choix de pochettes au sync, politique de téléchargement) → `settings.json`, partagés entre les trois OS.
   - **Réglages liés à un ordinateur précis (hôte)** (dossiers sources de la bibliothèque, dossier d'organisation, dossier de téléchargement, réglages `folder` de plug-ins, plug-ins non empaquetés, géométrie de fenêtre) → `known_hosts.json`, stockés sur l'iPod mais indexés par `hostID`.
   - **Réglages propres à un iPod précis** (Sync selection, mode automatique/manuel, playlists sélectionnées, catégories à synchroniser, `Remove songs that aren't in this library`, `Use Album Artist for Grouping`, règles de firmware `DeviceTagRules`) → stockés sur **cet iPod** dans sa page de détail.
3. **Plug-ins décrits par leur manifeste (ADR 0008 / 0009)** : l'application ne code pas d'écran propre à un service. Les réglages d'un plug-in sont déclarés dans `plugin.json` et rendus génériquement dans **Settings → Plug-ins** ; les secrets restent isolés dans `Plug-ins/<id>/secrets.json`, et seuls les comptes/capacités actifs alimentent l'app.
4. **Zéro travail au repos et écritures groupées** : aucune surveillance périodique ni écriture immédiate à chaque frappe. Les modifications sont regroupées (~500 ms pour `settings.json` via `PortablePreferences`, ~2 s pour `device.json` via `DevicePageCache`), écrites atomiquement avec copie `.bak` (`DeviceDataFolder`), et purgées avant une synchronisation, une éjection ou la fermeture de l'app.

---

## 2. Emplacements dans l'interface

### A. Fenêtre Settings (`⌘,` / `Settings…`)

Contient uniquement ce qui concerne l'application, la bibliothèque de l'hôte courant, les comptes/plug-ins et le cache local :

| Onglet (`SettingsTab`) | Contenu et doctrine |
| --- | --- |
| **General** | Préférences générales de présentation (ex. icône des favoris : cœur ou étoile). |
| **Library** | Dossiers sources de l'hôte courant (`Music`, `Audiobooks`, `Videos` en 4 sous-types, `Photos`), et réglages des **Organized folders** (`[[0013-Organisation des fichiers de la bibliothèque]]`) : bascule d'activation (désactivée par défaut), choix/rappel des trois dossiers (`Music`, `Soundtracks`, `Classical`), déclenchement de l'aperçu complet avant premier déplacement et accès au journal des déplacements. |
| **Playback** | Préférences de lecture et de sortie audio de l'app. |
| **Syncing** | Préférences transverses à toute synchronisation (ex. `Sync album artwork`, valable quel que soit l'iPod). Ne contient pas la sélection par appareil ni les options propres à un iPod. |
| **Devices** | Vue récapitulative ou réglages transverses des iPods (sans dupliquer les options détaillées propres à la page d'un iPod). |
| **Plug-ins** | Activation et consentement des plug-ins, rendu générique des réglages de chaque `plugin.json`, comptes (`Sign In` / `Sign Out` / OAuth), ordre des `Download Sources`, politique de qualité et `Download folder` de l'hôte (`[[feature-plugins]]` § 4). |
| **Advanced** | Gestion de `TemporaryMediaCache` (conservation/suppression spectre et waveforms à la sortie, plafond en Mio, vidage immédiat), et réglages avancés éventuels (ordre des fournisseurs de paroles, sources sensibles selon [[0009-Comptes, sections et plug-ins]]). |

### B. Page de détail de l'iPod (`DeviceView`)

Contient tout ce qui règle **cet iPod précis** et ce qui se trouve dessus :

| Zone | Contenu et doctrine |
| --- | --- |
| **En-tête & Capacité** | Nom de l'iPod (renommage direct dans `iTunesDB`), modèle, numéro de série, répartition de l'espace utilisé/libre. |
| **Panneau Sync** | Résumé du plan de sync, état de la Sync selection (`Automatic` ou sélection manuelle, avec bouton de retour à `Automatic` après confirmation), et bouton **Sync** (progression et annulation affichées sur le LCD via `PlayerActivityController`, jamais dans une bannière). |
| **Sync Options** | Choix Musique (bibliothèque entière / playlists sélectionnées / sélection manuelle), bascules `Sync podcasts`, `Sync videos`, `Sync audiobooks`, `Sync photos`, `Remove songs that aren't in this library` (préserve les autres hôtes si décoché), `Use Album Artist for Grouping`. |
| **iPod Firmware (`DeviceTagRules`)** | Sélecteur de firmware (`RepriseOS` / `Apple`) et réglages par iPod de compatibilité tags/tri. |
| **Onglet `Music` (On This iPod)** | Liste des morceaux lus directement depuis l'`iTunesDB` de cet iPod (pochettes via `ArtworkDB`, lecture directe sans écriture dans l'`iTunesDB`), filtre `Only songs not in this library`, actions `Import Songs from iPod…` et suppression explicite `Delete from iPod`. |

### C. Vues de bibliothèque & Éditeur de métadonnées

- **Coches de Sync selection** (bord droit des listes `TrackTable`) : reflètent la sélection de l'iPod branché en icône monochrome `checkmark.circle` / `checkmark.circle.fill`. **Masquées lorsqu'aucun iPod n'est branché** (`[[0010-Sync selection stockée sur chaque iPod]]`).
- **Metadata Editor (`⌘I`)** : édite les tags du fichier, la **Section** (`Pop`, `Soundtrack`, `Classical` → tag `IPPM_SECTION`), et lance les recherches unitaires (jamais de devinette automatique de la Section). Le remplissage par lot (`Fetch Metadata & Album Art`) ne complète que les champs vides et les paroles manquantes.

---

## 3. Emplacements sur le disque

Tous les fichiers persistants se trouvent sous `<iPod>/iPod Pro Max/Persistent Data/` :

| Fichier / Dossier | Portée | Contenu principal | Module responsable |
| --- | --- | --- | --- |
| `settings.json` | Globale (3 OS) | Vue courante, `syncArtwork`, `favoriteIcon`, colonnes cachées, ordre sidebar, mode LCD, politique qualité téléchargements | `PortablePreferences` / `PortableSettings` (`iPodKit`) |
| `known_hosts.json` | Par hôte (`hostID`) | Nom de l'hôte, dossiers sources (`KnownSource`), dossiers organisés / activation organisation, `downloadFolder`, `pluginFolders`, `unpackedPlugins`, `windowFrame` | `PortableLibraryStore` / `KnownHosts` (`iPodKit`) |
| `device.json` | Par iPod | `DeviceOptions` (`syncAllMusic`, `selectedPlaylistIDs`, bascules médias, `removeUnknownTracks`, `useAlbumArtistForGrouping`, `tagRules`, état mode manuel/auto de Sync selection) | `DevicePageCache` / `DeviceOptions` (`iPodKit`) |
| `sync-selection.json` *(ou registre dédié sur l'iPod)* | Par iPod (tous hôtes) | Liste des morceaux inclus/exclus pour cet iPod, identifiés par empreinte audio (avec titre, artiste, chemin relatif en secours) | `SyncSelectionStore` (`iPodKit`) |
| `manifest.json` | Par iPod (tous hôtes) | Propriété des pistes par hôte (`owner`, `sourceID`, `fingerprint` audio + empreinte fichier entier, `references`, `dbid`) | `TransferManifest` / `PortableMusicTransfer` |
| `plugins.json` | Globale (par iPod) | Plug-ins activés, ordre des résolveurs, consentements par type de risque et plug-in | `PluginRegistry` (`PluginKit`) |
| `Plug-ins/<id>/settings.json` | Par plug-in | Valeurs des réglages non sensibles du manifeste, `_accountDisplayName` | `PluginSettings` / `PluginRegistry` |
| `Plug-ins/<id>/secrets.json` | Par plug-in | Mots de passe, jetons, identité P2P (non chiffré sur l'iPod, mention explicite dans l'UI) | `PluginRegistry` |
| `Hosts/<hostID>/library.json` | Par hôte | Cache des pistes (`LibraryTrack`), playlists, favoris hors ligne, historique des racines | `PortableLibraryCache` (`LibraryKit`) |
| `Hosts/<hostID>/Lyrics/` | Par hôte | Fichiers `.lrc` indexés par empreinte et cache négatif des recherches de paroles | `LyricsCache` (`MediaKit`) |
| `Hosts/<hostID>/Artwork/` | Par hôte | Pochettes extraites dédupliquées | `ArtworkStore` (`MediaKit`) |
| `Hosts/<hostID>/Transcodes/` | Par hôte | Conversions audio réutilisables vers l'iPod | `MediaKit` |
| `Hosts/<hostID>/Logs/` *(ou journal dédié)* | Par hôte | Journal des déplacements de l'organisation des dossiers (pour traçabilité et retour arrière) | Organiseur de bibliothèque (`MediaKit`) |
| OS Temp (`TemporaryMediaCache`) | Hôte, éphémère | `Spectrum/`, `Waveforms/`, `Scratch/` (plafonné par `temporaryCacheLimitMB`, jamais sur l'iPod) | `TemporaryMediaCache` (`MediaKit`) |
