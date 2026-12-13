# Section Musique et interactions natives macOS

Notes d'architecture et de comportement pour la section Musique complète, la sidebar macOS et l'éditeur de métadonnées.

## Modèle et persistance portable
- `LibraryTrack` (`Sources/iPodKit/LibraryModels.swift`) stocke les champs étendus de métadonnées (paroles, champs de tri, temps de début/fin, mémorisation de position, exclusion de la lecture aléatoire, réglage de volume, préréglage EQ).
- `LibraryPlaylist` supporte les dossiers (`isFolder`, `parentID`) et l'ordre personnalisé de la sidebar est persisté dans `settings.json` (`sidebarOrder`).
- `ListAppearance` (`iPod Pro Max/Library/ListAppearance.swift`) centralise de façon événementielle l'icône de favori (`heart` / `star`) et les colonnes visibles des tableaux sans re-rendre l'arbre SwiftCrossUI ni réindexer la bibliothèque.

## Vues Musique et éditeur de métadonnées
- `TrackTable`, `AlbumBrowser`, `ArtistTrackList`, `ArtistDetail`, `MusicShell` et `Sidebar` complètent la navigation Albums, Artistes, Morceaux, Favoris, Récents et Playlists (avec dossiers imbriqués).
- `MetadataEditorMac` (`iPod Pro Max/UI/MetadataEditorMac.swift`) fournit la fenêtre native d'édition des métadonnées et pochettes sur macOS.
- `SettingsView` ajoute l'onglet `Library` et le choix d'icône de favori dans `General`.

## Sidebar macOS (`SidebarMac.swift`)
- **Glisser-déposer et réordonnancement** : l'annulation (`Escape`) ou le dépôt hors cible valide coupe immédiatement sans animation ; pendant le glisser d'un élément sélectionné, la sélection visuelle est temporairement masquée dans `NSOutlineView` sans changer la section active.
- **Force Click** : configuré via `NSPressureConfiguration(pressureBehavior: .primaryDeepDrag)` ; l'appui profond met la ligne cible en surbrillance tout en supprimant le flash de sélection précédente, bloque le drag, et bascule de section au relâchement (`leftMouseUp`).
- **Renommage en ligne façon Finder** : boîte flottante (`renameBox` à coins arrondis `5 pt` semi-transparents) contenant `innerBox` à coins carrés, bordure intérieure de `1 px` physique semi-translucide (`PassthroughView` au-dessus du `NSScrollView`), `RenameTextView` avec `UndoManager` local (évite le crash AppKit après fermeture) et dessin de sélection bord-à-bord via `layoutManager.enumerateEnclosingRects` sans double alpha.

## Album page et transitions

L'Album page est une superposition au-dessus de la grille, qui conserve sa position de défilement. L'ancien footer `AlbumExpansion` et le découpage de la grille en deux sections ont été retirés. L'identité de l'album ouvert pilote l'état accessible de la tuile ; sa pochette reste masquée pendant le vol, la consultation et les rechargements de la grille.

Le fond commence sous la toolbar. Un `NSVisualEffectView` en mode `withinWindow`, dans un conteneur limité à cette zone, révèle le flou en fondu ; le voile et les couleurs de la pochette arrivent séparément. Le filtre `backgroundFilters` Core Image ne produisait pas le flou attendu à l'écran et n'est plus utilisé. La pochette floue remplit toute la zone sous la toolbar en aspect fill. Son masque multiplie un fondu haut/bas et un fondu vers la droite. Le layout ajuste immédiatement l'image et les masques à la taille de la fenêtre, sans relancer le flou ni animer la géométrie.

Chaque `SongCell` possède un contenu dédié (`SongContent`) : la carte entre en fondu et en petite montée verticale, puis son texte et ses boutons suivent avec une avance de carte de 35 ms. AppKit conserve la gestion du layer de la ligne et de la cellule. L'animation est posée sur le contenu avec un début différé et `fillMode = backwards`, sans changer l'opacité de la ligne pendant l'attente. Les notifications de défilement regroupent les révélations sur le prochain passage de la boucle UI ; seules les pistes réellement visibles sont marquées comme déjà montrées. Aucun timer ni travail périodique au repos.

Le chemin de fondu court (Réduire les animations, ou tuile source indisponible) révèle aussi les pistes et masque la pochette de la tuile. Le bouton Favori des pistes passe par la même action de bibliothèque que les autres listes ; son icône suit `ListAppearance`.

Le changement de groupe du Browse view utilise `BrowseGroupTransition` sur le détail complet, en-tête compris. L'identité vient du groupe partagé (`artist.id`) ; le renderer macOS applique `ViewTransitionTiming.groupFade` et `groupRise`. Une mise à jour dans le même groupe ne relance rien. Réduire les animations conserve seulement le fondu court. Artists, Soundtracks et Classical utilisent ce même détail.

### Vérifications ciblées

- `IPPM_CHECK_ALBUM_PAGE=1 <exécutable> --portable-root <iPod simulé>` : contrôle natif de la grille et de la page (pochette conservée, tri/filtrage, géométrie sous la toolbar, redimensionnement vertical, fondu court et routage du favori), puis du changement de groupe Browse.
- `swift test --filter 'ViewTransitionTimingTests|SidebarEntriesTests'` : cinq tests ciblés. Une fois le bundle de tests lié, le même filtre fonctionne avec `--skip-build`.
- `IPPM_QA_SLOWMO=4` permet l'inspection des transitions au ralenti. Les captures de l'Album page ont confirmé le flou et l'arrivée des pistes dans l'ordre, du haut vers le bas.

La nouvelle référence Apple Music fournie le 2026-12-03 fixe une composition plus aérée : marges de 40 pt, pochette jusqu'à 270 pt à 36 pt sous la toolbar, écart de 34 pt avant le texte, boutons de 100 × 28 pt et lignes de 46 pt. Les tailles typographiques restent indépendantes de ces espacements. Le bloc de texte remonte légèrement lorsque la largeur disponible réduit la pochette, pour éviter les collisions avec les boutons.

### Réglage temporaire de la vitesse Album

Un slider placé juste à gauche de Search règle les transitions grille ↔ Album page de `0,01×` à `1×`, sur une course logarithmique. La valeur affichée est la vitesse réelle ; `1×` retrouve les timings de référence. La session démarre à `0,02×` (50 fois plus lent), ou à l'inverse de `IPPM_QA_SLOWMO` quand cette variable est fournie. Ce réglage temporaire reste en mémoire, sans écrire dans les préférences.

`AlbumTransitionPlayback` porte l'état partagé. Le renderer `AlbumTransitionClock` ne change que l'horloge du host d'albums. Il conserve le temps local courant lorsqu'on déplace le slider, ce qui permet d'accélérer ou ralentir un vol déjà commencé sans saut. Pochette, fond, en-tête, pistes et retour utilisent cette même horloge. Les révélations différées et les fins de transition utilisent des marqueurs Core Animation sur cette horloge, à la place des attentes en temps réel ; aucun timer ni polling n'est ajouté. Le player et les transitions Browse gardent leur vitesse propre.

### Rejouer et interrompre la transition

Les vols et les marqueurs de fin utilisent un début explicite dans le temps local du layer et un délégué `CAAnimationDelegate`. Ils ne dépendent plus des blocs de fin de transaction, qui laissaient le coordinateur bloqué après une ouverture au ralenti. Le contrôle natif enchaîne plusieurs ouvertures/retours, dont un cycle ralenti, puis accélère une transition déjà commencée.

La pochette volante possède un layer extérieur pour son ombre et un enfant qui découpe l'image aux coins arrondis. Opacité, rayon et décalage de l'ombre évoluent dans le même groupe que le zoom et le déplacement. Elle accompagne ainsi la pochette dès le départ et s'accentue vers le détail, puis diminue au retour.

Le scroll de l'Album page est enregistré auprès de `ContentReflectionView` avec `includesToolbar`, comme celui de la page iPod : le contenu original est masqué sous la toolbar et seule sa version floutée apparaît dans le cadre, y compris pendant le rebond élastique.

Échap, reçu par la table ou par la page, désélectionne d'abord les pistes si la sélection n'est pas vide. Sans sélection, il interrompt l'ouverture en cours et lance un vol retour depuis le rectangle réellement présenté à l'écran. Les opacités courantes sont conservées avant de remplacer les animations. Les marqueurs de l'ouverture sont supprimés et une génération empêche une ancienne fin d'animation d'agir sur le retour. Le bouton Retour partage ce comportement ; le nettoyage immédiat est réservé au retrait de la page, pas au geste Échap.

### Chorégraphie et interactions Album

Au départ, le titre et l'artiste de la tuile disparaissent pendant le vol. La grille se floute, puis son fondu commence après 0,18 s de temps d'animation, pendant que les couleurs agrandies de la pochette arrivent après 0,20 s. La grille est complètement invisible une fois le détail ouvert. Le fond coloré reste subtil : opacité de 0,18 en sombre et de 0,14 en clair. L'ombre du détail et du vol est plus ample (rayon final32 pt, décalage14 pt, opacité0,55). La tuile conserve un état de transition pour que ses événements de survol ne rétablissent ni sa pochette ni ses légendes.

La piste en lecture affiche `pause.fill` en couleur d’accentuation tant qu’elle est survolée. Hors survol, quatre barres accentuées oscillent doucement en continu pendant la lecture et reçoivent une modulation légère des bandes graves, médiums et aiguës du spectre stéréo déjà analysé, à la position exacte du lecteur. À la pause, l’icône passe à `play.fill` sous le pointeur et à `speaker.fill` hors survol (toujours en couleur d’accentuation) au lieu de rétablir le numéro de piste. Les transitions entre indicateurs (`bars`, `play.fill`, `pause.fill`, `speaker.fill`) utilisent un fondu `CATransition` de `0,15 s`, à l’exception du basculement `numéro <-> play.fill` au survol d’une piste non courante qui reste instantané. Un seul display link est utilisé par la table, uniquement si la piste courante est visible, en lecture et non survolée ; pause, masquage et retrait de la fenêtre l’arrêtent. Le survol d’une ligne anime une couche GPU dédiée (`hoverLayer`, fondu entrant `0,07 s`, sortant `0,13 s`). Aucun nouveau décodage ni timer par piste.

Toutes les listes et vues de détail (`TrackTable`, `ArtistList`, `AlbumPageMac`, `ArtistTrackList`) partagent `trackSelectionColor(emphasized:)` : couleur d’accentuation à `85 %` lorsque la liste est active, et gris translucide uniforme `NSColor.labelColor.withAlphaComponent(0.11)` lorsque la fenêtre passe en arrière-plan ou perd le focus.

Les menus « … » de l'album et des pistes ont leurs propres cibles : ils ne modifient pas la sélection du tableau. Un menu de piste agit sur la sélection existante si cette piste en fait partie, sinon sur cette piste seule. Les pistes sélectionnées contiguës partagent leurs bords intérieurs ; seuls les coins extérieurs du groupe sont arrondis.

La grille utilise les règles partagées `AlbumSelectionRules` : un rectangle simple remplace la sélection, Shift-rectangle ajoute et Cmd-rectangle bascule les albums touchés par rapport à la sélection au début du geste. Cmd-clic bascule un album ; Shift-clic ajoute toute la plage depuis l'ancre, dans les deux sens ; Cmd-A sélectionne tous les albums filtrés. Le premier album sélectionné par rectangle ou modificateur possède déjà son anneau. Les tests couvrent ces opérations et la stabilité du rectangle Cmd lorsqu'on réduit la zone du geste.

### Rythme calme et fiabilité des pistes

Le vol utilise une prise brève puis une décélération prolongée, sans rebond. Sa durée dépend légèrement de la distance : 0,50–0,78 s à l'ouverture, 0,42–0,62 s au retour. Position, échelle et ombre ont explicitement la durée du vol complet. Les titres arrivent d’abord ; les pistes commencent à56% du vol et terminent leur entrée avant Play et Shuffle. Le bouton « … » suit ces commandes avec un léger décalage. Les légendes de la tuile repartent de transparent au retour, puis reviennent en fondu dans les derniers16% du trajet.

Les cartes de pistes montent de5 pt, sans dépassement, en0,32 s ; leur texte suit35 ms après et termine en même temps. Les nouvelles pistes révélées par le scroll ont la même entrée. Les opacités du modèle restent toujours à1, y compris pour les cellules créées tardivement ou réutilisées pendant l'ouverture : seules des animations de présentation finies peuvent les masquer temporairement. Le layout résout d'abord le viewport du scroll, puis les lignes visibles ; les événements de scroll et de redimensionnement déclenchent une révélation coalescée. Le contrôle natif parcourt120 pistes dans un viewport court pendant une ouverture pour vérifier leur visibilité.

Pendant un drag multiple de la grille, les pochettes peuvent être atténuées, mais leurs titres et artistes conservent leur opacité.

### Horloge des cellules avant leur rattachement

AppKit peut fournir une cellule avant que son layer rejoigne celui de la table. Dans cet état, `convertTime(from: nil)` correspond encore à l'horloge générale. Après du ralenti, l'horloge de l'album a accumulé un décalage : un début calculé sur la cellule détachée pouvait ainsi rester longtemps dans le futur et garder la piste transparente via le remplissage arrière de l'animation.

`AlbumTransitionClock.animationTime` utilise l'horloge du host pour les layers encore détachés, puis la conversion locale habituelle une fois la hiérarchie en place. Les cartes et leur texte reçoivent explicitement la référence de la page ; titres, boutons et autres fondus retrouvent le host via leur hiérarchie de vues. Le contrôle natif simule vingt secondes de décalage, vérifie les débuts des animations de cellules détachées et contrôle les opacités de présentation après chaque ouverture, y compris celles des parents. Une opacité du modèle à1 ne suffit plus à valider la visibilité.

Les titres et les contrôles entrent désormais par une légère montée avec un fondu en ease-out :3 pt pour le titre et « … »,4 pt pour Play et Shuffle. Les délais relatifs restent conservés. Réduire les animations supprime le déplacement et conserve un fondu court.


### Dépôt de la pochette et révélation protégée du texte

Le vol utilise une courbe Bézier `(0.24, 0, 0.16, 1)` : une prise brève puis une longue décélération, sans ressort ni dépassement, à l’aller et au retour. Les légendes de la tuile reviennent dans les derniers 16 % du retour. À l’ouverture, un masque horizontal à bord dégradé de 28 pt ne révèle les textes et commandes qu’à droite du bord droit de la pochette ; son bord suit la même interpolation de position et d’échelle que le vol. Il est retiré à l’arrivée ou lors de l’interruption. Ces animations utilisent l’horloge locale Album et suivent donc le slider sans travail par frame sur le main thread.

Les pistes présentes dans le viewport apparaissent ensemble ; les nouveaux groupes visibles au scroll font de même. La carte conserve sa très légère avance sur le texte. L’indicateur de lecture comporte quatre barres, alimentées par quatre groupes des bandes stéréo déjà analysées, avec l’oscillation continue et la réaction audio discrète existantes.


### Pochettes non carrées et hauteur des scrollbars

La tuile, le vol et le détail conservent tous le ratio de l’image (aspect fit). La limite du masque est le bord droit de l’image effectivement visible, avec son éventuel centrage dans le carré ; le dégradé commence à ce bord et s’étend vers la droite. Le retour et les changements de vitesse utilisent toujours la même horloge locale. Le bouton Retour garde son entrée indépendante du masque du texte.

Les pistes visibles terminent leur apparition avant celle des commandes Play/Shuffle, puis le menu arrive légèrement après. Les scrollbars utilisent uniquement `contentInsets.top` pour commencer sous la toolbar : AppKit l’ajoute déjà à `scrollerInsets.top`, qui reste donc nul dans le conteneur partagé, la sidebar et l’Album page. Cela évite une seconde marge de la hauteur de la toolbar tout en conservant le contenu défilant sous son flou.

Le contrôle natif échantillonne les couches de présentation du vol et du masque sur un trajet diagonal bas-droite, en portrait et paysage, avec les horloges à0,01×,0,25× et1×. Leur bord droit reste aligné à moins de1,5 pt. Les contrôles de scrollbars vérifient leur départ immédiatement sous la toolbar, sans marge doublée ; les styles legacy et overlay ont la même géométrie.


### Surface commune des pochettes

`AlbumArtworkStyle` définit un rayon proportionnel à la largeur (10/270), conservé pendant tout le zoom. Les masques de la tuile, du vol et du détail utilisent une courbe circulaire identique. Le vol ajuste aussi le flou et le décalage de son ombre selon son échelle pour raccorder les ombres fixes sans changement à l’arrivée ; une interruption repart de l’ombre actuellement présentée. Les conteneurs de pochette et de tuile ne découpent plus leur ombre portée.

La grille Albums a une taille nominale par défaut de160 pt, des gouttières de18 pt, des légendes sur42 pt et des marges de24 pt. Les rangées répartissent l’espace disponible dans les pochettes plutôt que dans de grandes gouttières. Le zoom enregistré reste prioritaire sur le défaut. Les dimensions des jeux restent distinctes.

Les albums sans image utilisent la même pochette de remplacement en grille, pendant le vol, dans le détail, dans le drag et dans l’éditeur de métadonnées (`AlbumArtwork.placeholder`) : une surface translucide adaptée à l’apparence (`placeholderBackgroundColor`), le symbole vectoriel `SidebarItem.music.icon` (`apple-music`) centré optiquement (`-0,022 × largeur` via `drawPlaceholderGlyph`), et une ombre extérieure découpée (`albumPlaceholderShadow` en règle pair-impair pour éviter tout assombrissement sous le verre). Dans la barre LCD, `LCDArtworkButton` ajoute un léger dégradé givré derrière ce même glyphe. Deux images de remplacement sont mises en cache en mémoire pour les apparences claire et sombre, sans décodage ou accès disque par tuile.

### Vue Artistes, grille interactive, LCD et métadonnées

- **Vue Artistes (`ArtistList`, `ArtistTrackList`)** : entrée `All Artists` (`microphone.dynamic.on.stand`) en tête de liste, avatars parfaitement circulaires, surbrillance pleine largeur, barre de défilement montant jusqu’en haut de la vue, en-tête collant translucide et fondu progressif sous le haut de zone. Chaque album affiche pochette réactive, `Play` centré et boutons `Shuffle` / `…`, durée sans « 0 min » (`formattedAlbumDuration`), bouton `···` toujours visible (gris secondaire au repos, couleur d’accentuation au survol), double-clic pour lire dans l’ordre et menu contextuel `Play` / `Shuffle` / `Track Info` (`CollectionContextMenu`).
- **Grille d’albums (`AlbumBrowser`, `GridPage`)** : plage de zoom partagée `GridSection.artworkSizeRange` (`96...280 pt`), sensibilité trackpad `1,35×`, rétention des pochettes visibles pendant le pincement sans chevaucher les animations `performBatchUpdates(nil)` (`0,14 s`), suivi exclusif d’une seule tuile survolée (`hoveredTile`) effacé pendant le zoom, fermeture instantanée du ring contextuel sur clic extérieur ou `Escape` (`menuDismissMonitor` + `didEndTrackingNotification` synchrone), et anneau gris neutre (`NSColor.labelColor.withAlphaComponent(0.24)`) lorsque la fenêtre est en arrière-plan ou perd le focus (`selectionRingEmphasized`).
- **Sidebar, Podcasts, LCD et métadonnées** : re-cliquer un onglet déjà actif de la sidebar redonne uniquement le focus clavier sans réinitialiser la sélection courante, tandis que le changement vers une section non réordonnable s’effectue dès `mouseDown` ; la vue vide Podcasts réutilise `SidebarItem.podcasts.icon` ; l’infobulle de timeline LCD est dimensionnée après mise en page complète, les métadonnées LCD conservent leur position de défilement en pause (`LCDMarquee.isPaused` via `speed = 0` / `timeOffset`), et la validation de `MetadataEditorWindowController` force le commit du champ actif, tolère l’absence de `ffmpeg` pour les tags fichier, met à jour la bibliothèque (y compris `IPPM_PREVIEW_LIBRARY` via `Library.updatingMetadata`) et rafraîchit `PlaybackController.shared.refreshMetadata`.

### Éditeur de métadonnées (`MetadataEditorMac`) et coches de synchronisation

- **Fenêtre en verre deux tons et ouverture native** : fenêtre sans bordure ni feux tricolores reprenant l’en-tête sombre translucide et le corps médian translucide assortis à la fenêtre principale, ouverture par zoom depuis le centre (`ViewTransitionTiming.modalOpenDuration = 0.34`, `modalInitialScale = 0.93`, courbe `(0.16, 1.0, 0.3, 1.0)`), taille par défaut `560 × 776 pt` ajustée à la hauteur écran pour afficher tous les champs **Details** sans défilement (sauf redimensionnement manuel suivi par `userResizedWindow`), centrée horizontalement et placée légèrement au-dessus du centre vertical (`slackY * 0.64`). Réouverture systématique sur le premier onglet **Details** ; onglet **File** masqué en édition multiple.
- **Navigation clavier et préchargement paresseux des pochettes** : barre d’onglets (`MetadataTabBarView`) à espacements réguliers et pilule dynamique (`isAnimatingPill`), flèches `←`/`→` bouclées entre onglets (bloquées si un modificateur est enfoncé) et `↓` vers la pochette dans **Artwork** ; `⌘←`/`⌘→` change de piste en édition unitaire. Les pochettes et octets bruts des pistes voisines (`-1`, `+1`, `-2`, `+2`) sont préchargés hors main thread (`.utility`) dans `prefetchedArtworks` afin d’éviter tout flash de placeholder et de supprimer le fondu lorsque deux pistes partagent la même image (`isSameCover`).
- **En-tête, annulation et recherche rapide** : bouton Favoris parfaitement circulaire aligné sur l’icône choisie dans `ListAppearance`, pochette d’en-tête sélectionnable (`Backspace` pour retirer, double-clic pour choisir un fichier) et menu **Track** inséré juste après **Edit** (`AppMenuMac`). `⌘Z` / `⇧⌘Z` gèrent l’historique `UndoManager` de l’éditeur. En bas de fenêtre, les contrôles contextuels s’affichent par symboles SF sans tooltip natif (libellé glissant au survol via `SlidingHintActionControl`) et transitions d’apparition/disparition symétriques sans déplacer `Custom lyrics` ; `sparkle.magnifyingglass` lance le remplissage en un clic (et `Option` ou clic droit déclenche **Extended Lookup**), **Media kind** n’expose `Video` que pour les fichiers vidéo reconnus, les suggestions d’autocomplétion (`MetadataAutocompleteController`) montrent jusqu’à 10 entrées sans espace parasite, **Comments** (`MetadataCommentsBoxView`) s’adapte dynamiquement d’une à plusieurs lignes avec le même fond que les champs, **Rating** accepte le glisser sur 5 étoiles pleines, et **File** expose un `NSPathControl` interactif ouvrant le Finder.
- **Pochettes simples et secondaires (« Other Artworks »)** : le glisser-déposer sur le bord gauche de **Artwork** promeut la nouvelle image en pochette principale tout en rétrogradant l’existante vers **Other Artworks** ; le glisser sur la droite ouvre le tiroir secondaire avec seuils d’hystérésis stables (`0,58` entrée / `0,48` sortie de `bounds.width`), sans oscillation au tiers droit.
- **Coches Sync dans les listes** : la colonne de sélection par iPod (`checkmark.circle` / `checkmark.circle.fill` monochrome, sans fond d’accent au survol) est affichée sur le bord droit des vues listes (`TrackTable`) lorsqu’un iPod est connecté, la colonne `Time` est alignée à droite, et la vue détail Artiste (`ArtistTrackList`) désélectionne sur clic vide ou `Escape`.
