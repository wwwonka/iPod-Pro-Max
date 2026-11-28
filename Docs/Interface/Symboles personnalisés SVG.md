# Symboles personnalisés (SVG)

Créé le 7 novembre 2026, complété le 27 novembre pour Soundtracks. Code dans `UI/CustomSymbols.swift`, `UI/Symbols.swift` et `UI/SoundtrackSymbolMac.swift` ; la source de l'illustration est `iPod Pro Max/Resources/Symbols/<nom>.svg`.

## But

Utiliser une illustration qui n'existe pas dans SF Symbols (Apple Music, `apple-music`, et Podcasts, `podcasts`) exactement comme un SF Symbol : par son nom, avec la teinte, le survol, l'appui et la sélection de n'importe quel autre glyphe du rail.

## Fonctionnement (macOS)

- `CustomSymbol(svgPath:strokeWidth:)` lit un tracé SVG (commandes `M`, `L`, `l`, `C`, `Z`, les seules utilisées par les illustrations) en une liste d'étapes. Le registre `customSymbols` associe un nom à son tracé. Les points de contrôle des courbes participent aux bornes pour empêcher un dessin courbe d'être cadré trop grand.
- `systemSymbol(name, pointSize:)` regarde d'abord ce registre : un nom personnalisé donne une `NSImage` dessinée à la volée dans un `NSBezierPath`, **marquée modèle** (`isTemplate`), centrée dans un carré. Sans `strokeWidth`, le chemin est rempli ; avec une épaisseur, il est tracé avec extrémités et jointures rondes. Le reste du code (`RailButton`, `Symbol`, la sidebar) ne voit aucune différence avec un vrai symbole.
- Taille : hauteur du glyphe = 1,15 × la taille de police demandée (le glyphe est étroit et paraissait petit à 0,92) ; carré de 1,4 × la taille.
- Le tracé est **copié dans le code**, pas lu au lancement (`Package.swift` exclut `Resources`, et l'exécutable portatif ne porte pas de ressources). Si le SVG change, il faut recopier son attribut `d` dans `customSymbols`.

## Utilisation actuelle

- `SidebarItem.music.icon` vaut `apple-music` : icône du bouton Music du rail et de la ligne Music quand elle est affichée ailleurs.
- `SidebarItem.podcasts.icon` vaut `podcasts`. La source est un tracé de contour : 15 pt dans le rail et `strokeWidth` de 1,35 unité SVG, choisis visuellement pour retrouver la taille et le poids du SF Symbol `book` voisin.
- Dans la liste de la sidebar, la ligne « All Songs » prend le vrai symbole `music.quarternote.3` (voulu ainsi : l'icône Apple Music est réservée au rail).

## Windows et Linux

Ils dessinent les symboles avec une police de glyphes, sans équivalent pour ces SVG. `customSymbolFontStandIns` renvoie vers les glyphes les plus proches (`apple-music` → `music.note`, `podcasts` → `antenna.radiowaves.left.and.right` ; `music.quarternote.3` → `music.note`, absent de la police). **Reste à faire** : dessiner les tracés (GTK : zone de dessin Cairo ; WinUI : élément `Path`), non essayé faute de pouvoir compiler et vérifier là-bas depuis le Mac.

## Soundtracks : même taille affichée que Film — 27 novembre 2026

Le dessin retenu est le SVG fourni par le propriétaire depuis `Downloads/soundtrack.svg`, copié sans modification dans `iPod Pro Max/Resources/Symbols/soundtrack.svg`. Il représente un cadre de film et une note double, sans séparation centrale. Il remplace les essais précédents de composition d’une note dans Film ; le SVG livré est la référence finale, plutôt qu’une approximation à partir d’un autre symbole musical.

`systemSymbol("film.music", ...)` appelle `filmWithNote` dans `SoundtrackSymbolMac.swift`. Ce cas ne suit pas la règle générale du carré de 1,4 × la taille : il reprend le canevas et le rectangle d’alignement du SF Symbol `film` configuré à la même taille. Les deux tracés du SVG (viewBox `47.3302 × 36.8207`) sont copiés dans ce fichier et remplis en pair/impair à 85 % d’opacité, comme dans la source. Toute nouvelle version du SVG doit donc aussi actualiser ces tracés.

Le rendu mesure les limites alpha visibles de Film, puis y ajuste le SVG en conservant ses proportions. La petite analyse de pixels et le dessin ont lieu à la création de l’image ; un `NSCache` réutilise ensuite le résultat par taille et description. Aucun fichier SVG n’est lu pendant le rendu. L’image est un modèle teintable et conserve le rectangle d’alignement de Film ; `SidebarCell.colored` préserve également ce rectangle.

### Pourquoi les premières images comparées ne suffisaient pas

AppKit agrandit un SF Symbol natif dans une `NSOutlineView` de style `.sourceList` selon la taille effective des lignes. Il ne fait pas ce réglage sur une image personnalisée. Les images seules pouvaient donc avoir des limites identiques à 13 pt tout en apparaissant différentes dans la sidebar. Les captures Soundtracks/Movies du propriétaire ont permis d’identifier ce second redimensionnement.

`SidebarMac.swift` utilise désormais `outlineView.effectiveRowSizeStyle` pour donner à Soundtracks la taille appliquée implicitement à Film :

| Style effectif des lignes | Taille du symbole Soundtracks |
|---|---:|
| Petit | 11 pt |
| Moyen | 13 pt |
| Grand | 15 pt |

Le contrôle final utilise une vraie source list avec la même colonne d’icône de 22 pt et le passage par la coloration, puis compare les limites des pixels rendus. Les positions et dimensions sont strictement égales pour Film et Soundtracks dans les trois styles. Sur le contrôle Retina, les dimensions visibles sont respectivement `26 × 20`, `30 × 24` et `35 × 27` pixels. Le contrôle préalable à 13 et 25 pt reste utile pour le renderer, mais ne remplace pas celui de la sidebar.

Voir [[LCD du lecteur#Reflet du contenu et verre du cadre — 27 novembre 2026]] pour le contexte du polissage et la portée des validations.

## Rail : largeur normalisée

Les glyphes SF diffèrent beaucoup en largeur à 17 pt. Dans `makeButton`, un glyphe SF plus large que `MediaRailMetrics.glyphMaxWidth` (21 pt) est dessiné à une taille réduite pour tenir dans cette largeur. Photos et Games ont un traitement optique distinct : 17,5 pt et une limite de 22 pt, afin de ne pas annuler leur léger agrandissement. Les glyphes personnalisés sont exclus de cette normalisation et reçoivent leur propre taille. Voir [[Rail de médias macOS]].
