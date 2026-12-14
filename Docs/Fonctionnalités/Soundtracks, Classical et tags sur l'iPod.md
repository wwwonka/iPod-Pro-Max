# Soundtracks, Classical et tags sur l'iPod

Le firmware patché (RepriseOS, `osos-cfw.bin`) a trois règles :
1. Artists ignore tout morceau dont le genre vaut exactement `Classical` (sensible à la casse).
2. Le menu Classical (ancien Composers) liste par champ Composer.
3. Cover Flow et Albums affichent sous l'album le champ Artist du morceau et regroupent par (Album, Artist). Les compilations vont dans Soundtracks.

## Au sync : `DeviceTrackFields` (iPodKit)
Une seule fonction calcule les champs écrits dans l'iTunesDB, toujours à partir de la bibliothèque (jamais de ce qui est lu sur l'iPod) : deux syncs donnent le même résultat. La bibliothèque et ses fichiers ne changent pas.

Cas courant, « Use Album Artist for Grouping » activé :

| Tag d'origine | Morceau normal | Morceau classique (genre « classical », toute casse, + compositeur) |
|---|---|---|
| Artist | Album Artist, sinon « Various Artists » pour une compilation, sinon Artist | le compositeur |
| Album Artist | Album Artist (ou « Various Artists ») | le compositeur |
| Album | inchangé | « Album — interprète » (Album Artist, sinon Artist ; rien si vide ou égal au compositeur) |
| Composer | inchangé | le compositeur |
| Genre | inchangé | `Classical` exactement |
| Compilation | inchangé | toujours retiré |
| Sort Artist / Sort Album Artist | recalculés (« The Beatles » → « Beatles ») | recalculés depuis le compositeur |
| Sort Album | vide (les anciennes clés « 7998 Album » sont effacées à chaque écriture) | vide |
| Paroles | indicateur seulement pour de vraies paroles | pareil |

## Ordre des index de la base
- 0x05 (Artists) : artiste, puis **année de l'album décroissante** (année la plus fréquente parmi ses morceaux, calculée dans `ITunesDBWriter`), albums sans année à la fin, puis album, disque, piste, titre.
- 0x04 (Albums) et 0x12 (Composers) : alphabétiques.

## Dans l'éditeur : la ligne « section »
`MusicSection` (LibraryKit) écrit dans le fichier :

| Section | Tags écrits |
|---|---|
| Soundtrack | genre `Soundtrack` + compilation |
| Classical | genre `Classical`, sans compilation |
| None | retire seulement le genre de section (et la compilation d'une soundtrack) |

Les étagères Soundtracks et Classical de l'app suivent le genre (`AlbumShelf`).

## Paroles
Un texte vide ou fait seulement de blancs n'est pas des paroles (`LyricsText.isReal`) : un tag de paroles vide fait afficher « paroles non disponibles » à l'iPod.
- `TagWriter` n'écrit jamais de tag de paroles vide. Paroles tapées : elles remplacent celles du fichier. Sinon c'est **le fichier lui-même** qui décide (pas le `hasLyrics` de la bibliothèque, qui peut être périmé) : ses vraies paroles restent, un tag vide est retiré (MP3 et m4a).
- Au sync, un MP3 dont la bibliothèque dit qu'il n'a pas de paroles est copié sans ses frames USLT **vides** (`LyricsTagFixup.withoutLyrics`, copie temporaire effacée après le transfert) ; de vraies paroles ne sont jamais retirées. Un MP3 avec paroles passe en ID3v2.3, seule version que l'iPod lit.
- Limite : un m4a avec un tag de paroles vide n'est nettoyé qu'en l'enregistrant depuis l'éditeur.

## Pendant un transfert
L'écran du lecteur montre seulement « Synchronizing iPod », la progression et un bouton `xmark.circle.fill` qui arrête sans confirmation (rien n'est écrit dans la base, les fichiers du lot sont effacés). Le total « n of x » compte les chansons glissées pendant le transfert (`TransferProgressText`).

## Options par iPod

Les règles ci-dessus sont réglables pour chaque iPod, dans la page de l'iPod, section **iPod Firmware**. Elles sont enregistrées sur l'iPod, dans `device.json` sous la clé `tagRules` (`DeviceTagRules` dans iPodKit) :

| Option | RepriseOS | Apple |
|---|---|---|
| Classical : le compositeur devient l'artiste | oui | non |
| Classical : l'interprète est ajouté au titre de l'album | oui | non |
| Compilations dans Soundtracks (le drapeau compilation est écrit) | oui | oui |
| Artists : albums par année, du plus récent au plus ancien | oui | non (ordre alphabétique) |

- Choisir un firmware remet toutes les options à leur valeur par défaut pour ce firmware.
- Un iPod sans réglage enregistré est traité comme RepriseOS, ce qui était le comportement avant cette option.
- Les changements s'appliquent à la sync suivante ; les fichiers de la bibliothèque ne sont jamais modifiés.
- Quelques comportements ne sont pas réglables, parce que ce sont des corrections : pas de tag de paroles vide, effacement des anciennes clés de tri « 7998 Album », tags calculés depuis la bibliothèque.

## Révision décidée le 2026-12-07

Ce qui est décrit ci-dessus est ce qui est **implémenté**. Les décisions suivantes le remplacent ; voir [[0011-Canal de métadonnées privé entre l'app et l'iPod]] et [[0012-Extension RVX comme livrable séparé]].

- La **Section** (Pop, Soundtrack, Classical) devient un champ à elle : un tag dédié `IPPM_SECTION` dans le fichier, un type de `mhod` privé sur l'iPod. `MusicSection.none` est renommé `pop`. Le genre cesse de porter la section et redevient libre (Baroque, Opera, Film Score…).
- Un sync écrit **les deux encodages** : le `mhod` privé pour l'extension, et la traduction actuelle (genre `Classical`, compilation) pour un iPod sans extension — c'est ce que règlent les options de `DeviceTagRules`.
- Pour un iPod à extension, **l'Artist n'est plus écrasé par le compositeur** et le titre d'album perd son suffixe `« — interprète »` : l'interprète redevient l'Artist, donc il est visible dans Now Playing, et le compositeur n'existe que comme niveau du menu Classical, écrit `Nom, Prénom` pour être rangé à la bonne lettre.
- Le **compositeur n'est écrit que pour la Section Classical**, vide partout ailleurs : le menu reste pur, et les compositeurs de bandes originales (Zimmer, Uematsu) restent dans Soundtracks, où le propriétaire les veut.
- La hiérarchie du menu Classical est **Compositeur → Albums → Pistes**. Les tags Work / Movement (`©wrk`, `MVNM`, `MVIN`) sont écartés : le niveau « œuvre » reste l'album.
- Écartés aussi : le drapeau `skipWhenShuffling`, les playlists par section, le renommage de Compilations depuis l'extension (le script de patch du propriétaire le fait), et le compositeur dans Now Playing.
