# Recherche — look Mac sur Windows et Linux

Recherche du 13 décembre 2026, pour l'après-V1. Le moteur de rendu reste à choisir. Aucun projet cité n'a été compilé ni lancé : les constats viennent de la lecture du code et des captures publiées.

## Réponse courte

**Je n'ai trouvé personne qui ait prouvé le résultat complet** (fenêtre, menus, dialogues et contrôles Mac, identiques sur Windows et Linux, dans une app publiée comparable). Mais chaque morceau existe :

- **AppKitCross**, en Swift, fait tourner du code AppKit sur Windows et Linux. C'est le projet le plus proche de notre besoin, mais il est très jeune.
- **Des thèmes** redessinent les contrôles GTK et XAML avec des valeurs Mac.
- **GPUI**, le moteur de l'éditeur Zed, dessine toute son interface lui-même sur les trois OS.

**Ma recommandation : garder WinUI et GTK 4, avec nos vues décrites une fois et nos valeurs communes. Après la V1, comparer cette voie à AppKitCross sur un seul écran avant de s'engager.**

## Ce qui existe

« Lu » veut dire vu dans le code, à la version liée. « Annoncé » veut dire écrit par les auteurs, sans vérification de notre part.

| Projet, dernière activité vue | Lu dans le code | Annoncé seulement | Licence et usage |
|---|---|---|---|
| [AppKitCross](https://github.com/medcelerate/AppKitCross), 4 déc. 2026 | [Feux Mac](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Core/NSWindowButtons.swift), [menus dessinés par le projet](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Core/NSMenuPopUp.swift), [tableau qui ne crée que les lignes visibles](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Core/NSTableView.swift) | « Utilisable pour de vraies apps, avec des manques » | Apache 2.0 : reprise possible, avec licence, mentions et modifications signalées |
| [SwiftOpenUI](https://github.com/codelynx/SwiftOpenUI), 11 déc. 2026 | Boutons et [menus standards de Windows](https://github.com/codelynx/SwiftOpenUI/blob/be517e1c1b5a4e296ac1446ccfe319fe983b5ffe/Sources/Backend/Win32/Rendering/Win32Menu.swift), donc pas de look Mac. [Sa matrice](https://github.com/codelynx/SwiftOpenUI/blob/be517e1c1b5a4e296ac1446ccfe319fe983b5ffe/docs/architecture/swiftui-parity-matrix.md) indique une `List` sans sélection | Windows et Linux « stables » | MIT : reprise possible. Peu utile ici |
| [Shaft](https://github.com/ShaftUI/Shaft), 22 nov. 2025 | Swift qui dessine tout avec [Skia](https://github.com/ShaftUI/Shaft/blob/ea52999447248fcb91096392dc95e2f1afece8ef/Sources/ShaftSkia/SkiaRenderer.swift) dans des [fenêtres SDL](https://github.com/ShaftUI/Shaft/blob/ea52999447248fcb91096392dc95e2f1afece8ef/Sources/ShaftSDL3/SDLView.swift) | Haute performance | BSD 3 clauses : reprise possible. Aucun commit depuis plus d'un an |
| [GPUI](https://github.com/zed-industries/gpui), 13 déc. 2026 | En Rust : [Direct3D 11 sur Windows](https://github.com/zed-industries/gpui/blob/b0c463b31c2548c3387f92b499a9b180a73968be/crates/gpui_platform_windows/src/graphics.rs), wgpu sur Linux | 120 images/s, annoncé par [GPUI Kit](https://github.com/longbridge/gpui-kit) | Apache 2.0 : reprise possible, mais il faudrait relier Rust à Swift |
| [MacTahoe](https://github.com/vinceliuice/MacTahoe-gtk-theme), 28 sept. 2026, et [WhiteSur](https://github.com/vinceliuice/WhiteSur-gtk-theme) (code non lu) | [Feuille de style GTK 4](https://github.com/vinceliuice/MacTahoe-gtk-theme/blob/1e45e19f510edb8cde18fa84d6cd5319f60b086b/src/sass/gtk/_common-4.0.scss) : barre de titre, feux (images PNG), menus | Adaptation à libadwaita « pas parfaite » | MIT : reprise possible avec la mention |
| [Thème macOS de Devolutions](https://github.com/Devolutions/avalonia-extensions), 4 déc. 2026 | Contrôles redessinés en XAML, par exemple [le bouton](https://github.com/Devolutions/avalonia-extensions/blob/991d91f1eb47a9aeef1b1ae8400dd3e051c879cb/src/Devolutions.AvaloniaTheme.MacOS/Controls/Button.axaml), à partir de [valeurs communes](https://github.com/Devolutions/avalonia-extensions/blob/991d91f1eb47a9aeef1b1ae8400dd3e051c879cb/src/Devolutions.AvaloniaTheme.MacOS/Accents/ThemeResources.axaml) | « En cours ». Vise surtout les apps sur Mac | MIT : valeurs et méthode réutilisables, mais son XAML est pour Avalonia, pas WinUI |
| [Uno.Cupertino](https://github.com/unoplatform/Uno.Themes), 10 déc. 2026 | [Bouton XAML entièrement remplacé](https://github.com/unoplatform/Uno.Themes/blob/c9b7b9dfe37aec24023869b7b4a502540f9ce23b/src/library/Uno.Cupertino/Styles/Controls/Button.xaml), avec une syntaxe proche de WinUI. Style iPhone, pas Mac | — | Apache 2.0 : modèle de méthode |
| [macos_ui](https://github.com/macosui/macos_ui), 22 août 2026 | Contrôles Mac dessinés pour Flutter, avec [leurs mesures](https://github.com/macosui/macos_ui/blob/dec19cf6960721f80165ead6c9c19594030b292f/lib/src/buttons/push_button.dart) | Conseille d'autres bibliothèques sur Windows et Linux | MIT : mesures utiles, code Dart non |
| [Eau, pour GNUstep](https://github.com/gershwin-desktop/gershwin-eau-theme), 13 déc. 2026 | [Boutons de fenêtre](https://github.com/gershwin-desktop/gershwin-eau-theme/blob/8f7451305c2b21f2781dd780739debcc6f1f3ba1/EauTitleBarButtonCell.m) dessinés en Objective-C. Alertes, feuilles et menus ont leurs propres fichiers | Comportements Mac | LGPL 2.1 : s'inspirer ; reprendre du code impose ses conditions |

### Outils iPod

Aucun des deux ne vise le look Mac.

- [iOpenPod](https://github.com/TheRealSavi/iOpenPod) (7 déc. 2026, Python et Qt, GPL 3) : sa [règle de design](https://github.com/TheRealSavi/iOpenPod/blob/a03fa8d44f1d90c7281723aa54321c08608937fe/docs/gui-design-language.md) garde la fenêtre et les polices de chaque OS. Ses [cartes d'albums](https://github.com/TheRealSavi/iOpenPod/blob/a03fa8d44f1d90c7281723aa54321c08608937fe/src/iOpenPod/GUI/delegates/album_card_delegate.py) sont peintes à la demande, sans un widget par album : bonne idée à retenir.
- [ZenPod](https://github.com/ishiichan-dayo/ZenPod) (10 déc. 2026, Rust et interface web Tauri, GPL 3) : sa fenêtre [n'a pas de cadre sur Windows](https://github.com/ishiichan-dayo/ZenPod/blob/34a61a34c305489007e4ec4984567cbeb8ababd7/src-tauri/tauri.windows.conf.json). L'interface web ne correspond pas à notre choix d'un dessin natif.

## Ce qu'on peut reprendre

- **Méthode** : une seule table de valeurs (couleurs, tailles, rayons, espacements, états), lue par chaque moteur.
- **Valeurs et morceaux** : MacTahoe et Devolutions comme points de départ, sous MIT, à corriger en les comparant à notre app Mac. Redessiner nous-mêmes les images qui imitent Apple : la licence d'un thème ne donne pas les droits d'Apple.
- **Code Swift** : des parties d'AppKitCross, sous Apache 2.0, si l'essai réussit.

**GPL : aucun code repris d'iOpenPod ou de ZenPod.** Notre dépôt est sous MIT ; distribuer l'app avec ce code obligerait à distribuer l'ensemble sous GPL. On peut étudier leurs idées, sans copier ni traduire leur code.

### Polices et symboles d'Apple

- **San Francisco** : la [licence affichée par Apple](https://developer.apple.com/fonts/) interdit de l'inclure dans un logiciel, et même de s'en servir pour des maquettes destinées à un autre OS. Prendre **Inter** (licence OFL), déjà prévue dans [[Thème GTK Mac]].
- **SF Symbols** : le [contrat Xcode](https://www.apple.com/legal/sla/docs/xcode.pdf) (article 2.10, version du 8 juin 2026) limite les images fournies par le système aux apps pour produits Apple. Il faut un jeu libre, comme Lucide ou Phosphor, ou nos propres dessins. La police locale actuelle ne doit jamais être livrée (voir [[Risques]]).
- **Conséquence** : sans San Francisco, le texte ne sera pas identique au pixel près. Pour une identité stricte, il faudrait aussi Inter et les mêmes icônes sur Mac.

Ceci est une lecture des licences, pas un avis juridique.

## Les trois pistes

### 1. WinUI et GTK 4 avec nos valeurs — recommandée

On étend [[0014-Pages décrites une fois, rendues en natif]] : la vue est décrite une fois, et un moteur par OS la dessine. GTK reçoit notre CSS, WinUI nos modèles de contrôles.

- **Pour** : dessin natif, texte et accessibilité fournis par l'OS, listes rapides déjà essayées dans [[Prototypes phase 0]].
- **Contre** : deux moteurs à écrire et à garder alignés. Chaque nouveau type de contrôle s'ajoute dans chaque moteur. Menus et dialogues doivent aussi être redessinés.

### 2. AppKitCross — à essayer, sans s'engager

Nos fichiers `*Mac.swift` (environ 22 700 lignes) pourraient servir en partie sur les trois OS. C'est le plus gros gain possible, mais avec de vrais risques :

- **Projet fragile** : créé le 28 octobre 2026, un seul auteur, aucune étoile, aucune version publiée. Il faudrait pouvoir le maintenir nous-mêmes.
- **Incomplet** : 1 239 appels à `unimplemented()` dans son AppKit (surtout des fonctions rares, à vérifier contre les nôtres).
- **Adaptation** : [son guide](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/AGENTS.md) exclut `#selector` et `@objc` hors Mac ; nos fichiers Mac en contiennent 196 et 142. Il demande aussi macOS 14 quand on l'utilise sur Mac. Notre version Mac (10.15.4) doit donc continuer avec le vrai AppKit.
- **Look pas encore strict** : [Windows utilise par défaut ses propres boutons](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Platform/Win32/Win32Backend.swift) et Segoe UI. Les [captures](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/docs/comparisons.md) sont proches du Mac, pas identiques. Les sélecteurs de fichiers sont ceux de l'OS par défaut, avec une [version dessinée](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Core/NSSavePanel.swift) en option.
- **Vitesse à prouver** : sous Wayland, la fenêtre est [peinte par Cairo en mémoire](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/Sources/AppKit/Platform/Linux/WaylandWindow.swift), donc surtout par le processeur. Sur Windows, l'auteur [mesure](https://github.com/medcelerate/AppKitCross/blob/771ecfa0fd110ebcde2af693fff624fe90a19885/docs/decisions/ADR-0054-windows-paint-cost.md) environ 4 ms de dessin par image sur son PC ; rien ne dit que notre app ferait pareil.

### 3. Notre propre moteur de dessin — en réserve

Comme GPUI ou Shaft : un seul dessin, sur la carte graphique, pour les trois OS.

- **Pour** : la meilleure fidélité possible.
- **Contre** : texte, clavier, langues, accessibilité, menus hors de la fenêtre et défilement deviennent notre travail. À rouvrir seulement si les deux premières pistes échouent.

## Le premier essai après la V1

**Un seul écran, fait avec les pistes 1 et 2, sur Windows et Linux.** Limite proposée : une semaine par piste.

Contenu : fenêtre avec feux, sidebar, tableau de 5 000 pistes, menu contextuel, alerte et une page `PageSpec`. Mêmes données, même police Inter et mêmes icônes libres partout, y compris dans la capture Mac de référence.

On retient une piste si :

1. les captures comparées à la même échelle respectent les positions, tailles et couleurs à 1 point près, en clair et en sombre (hors lissage du texte) ;
2. le défilement et le redimensionnement tiennent 60 images/s sur une vraie machine, y compris en 4K, sans travail au repos ;
3. clavier, lecteur d'écran, texte agrandi et ancrage des fenêtres fonctionnent ;
4. ajouter une rangée à la page ne change que la description commune.

Si les deux réussissent, comparer le code à maintenir. Si AppKitCross échoue ou dépasse le temps prévu, on continue avec la piste 1.

**À décider par Julien avant l'essai** : le sélecteur de fichiers doit-il aussi imiter le Mac ? Je conseille de garder celui de l'OS, qui connaît déjà les favoris, les droits d'accès et les disques réseau. Ce serait la seule exception au look strict.

Voir aussi [[Un code, look Mac partout]] et [[0003-GTK et thème Mac sur Windows et Linux]].
