# Conteneur arrondi et persistance de la sidebar (macOS)

Date : 2026-11-07. Voir aussi [[Séparateur de sidebar natif macOS]], [[Refonte verre macOS]] et [[Rail de médias macOS]].

## Un seul masque pour sidebar et vue principale
- **Problème** : chaque vue décidait de ses propres coins (sidebar arrondie à gauche, vue principale arrondie à droite, puis à gauche si la sidebar était fermée). Pendant l'ouverture ou la fermeture, des coins apparaissaient ou disparaissaient en route.
- **Solution** : `ContainerMask` (`WindowChromeMac.swift`) pose un seul `CAShapeLayer` en masque sur le split view natif. Le masque est un rectangle arrondi (sous les 44 pt de la barre de titre, à l'intérieur des marges de 3 pt, rayon `floatingPanelRadius`) plus la bande de la barre de titre entière. Les pages à l'intérieur sont carrées : les coins ne dépendent plus de l'état de la sidebar.
- Le masque suit la taille du split (`frameDidChangeNotification`, sans animation implicite).
- Le flou de verre reste visible avec ce masque (vérifié sur capture), contrairement à ce que laissait craindre `SidebarGlassView`, qui découpe encore par `maskImage`.
- Le mode `IPPM_LEGACY_SPLIT` garde ses anciens arrondis.

## Séparateur
- Le séparateur du `NSSplitView` est transparent (`dividerColor`), il ne traverse plus la barre de titre.
- Son bord ne se saisit plus dans les 44 pt du haut (`dividerTopInset`), ni sur la page iPod, où la sidebar n'existe pas (`dividerDragEnabled`). Le curseur de redimensionnement suit la même zone (`addCursorRect`).
- Ces réglages ne sont réappliqués que s'ils changent : les invalider à chaque passe de mise à jour ralentissait l'agrandissement de la fenêtre. Le masque de la sidebar n'est aussi recalculé que si la taille change, sans animation implicite.
- Patch : `Tools/Build/Patches/appkit-backend.patch` (`NSCustomSplitView`).

## Persistance
`settings.json` (dossier Persistent Data) contient maintenant `sidebarWidth` (points, bornée à 180–400) et `lastTab` (`music`, `artists`, `albums`, `playlist:<id>`, etc.).
- La largeur est enregistrée à la fin d'un drag du bord (`NSCustomSplitView.onDragEnd`) et restaurée au chargement des réglages (`MacChrome.setUpSidebarPersistence`).
- Le dernier onglet est enregistré à chaque changement et à la fermeture ou l'éjection ; une playlist supprimée retombe sur Music. Une page iPod n'est pas mémorisée.
- `PortablePreferences` fusionne les changements en attente (mode, largeur, onglet) et les écrit après 500 ms, ou à la fermeture.
- Pas encore fait sur Windows et Linux.

## Autres retouches du jour
- Les pastilles de noms du rail et le menu des extras sont décalés de 1 px vers la droite (`floatingPanelOffset` = 2) ; les pastilles s'effacent en fondu (0,18 s) quand le curseur quitte le rail.


## Scrollbar principale au-dessus des coins — 29 novembre 2026

À la demande du propriétaire, seule la scrollbar du **contenu principal** est extraite visuellement de la découpe arrondie ; la sidebar n’est pas modifiée. Le masque et le rendu arrondi du contenu restent en place.

`FloatingScrollerMac.swift` conserve le scroll et son scroller d’origine pour la géométrie, les insets et l’espace du gutter. Il masque seulement le rendu du scroller d’origine et héberge un petit scroll natif transparent au-dessus du masque, dans la racine de la fenêtre. Ce second contrôle garde la proportion et la fraction du premier, les actions natives du pouce et l’automasquage AppKit. La roulette est transmise au scroll d’origine ; le déplacement du pouce est ramené à la plage contrainte de son clip view.

La hauteur suit la partie effectivement visible du scroll, jusqu’au bord inférieur de la toolbar, et non le bord courbe qui coupait le contrôle. Les changements de taille des ancêtres sont suivis pour garder le gutter au bord du viewport quand une page retenue est temporairement recadrée pendant un redimensionnement. Les listes s’enregistrent via `UnderToolbarHost`, et la page iPod via son ancre native.

Les notifications sont regroupées par tour de boucle ; aucune minuterie ni capture bitmap n’est ajoutée. Le document transparent du contrôle ne crée pas de contenu bitmap de la hauteur de la bibliothèque. Les styles et cadres ne sont réaffectés que s’ils changent. Le contrôle natif vérifie la position hors du masque, la hauteur visible, la fraction de défilement et le recadrage par un ancêtre. Les mesures de synchronisation concernent cette géométrie seule, pas le dessin GPU ni le scroll complet d’une bibliothèque.

Relevé sur la fixture native de la version optimisée : 80 synchronisations donnent une médiane de **0,012 ms**, maximum **0,051 ms**. Ce relevé exclut le scroll du document source et le rendu GPU.

## Redimensionnement de la page iPod — 29 novembre 2026

`RetainedPage` ne gèle plus l’arbre de la page pendant `NSWindow.inLiveResize`. La page visible est mesurée et engagée à la taille demandée dès le redimensionnement, au lieu d’attendre le relâchement pour replacer son contenu et ses retours à la ligne. La rétention des pages inactives et le chemin de gel réservé à l’animation de sidebar sont conservés. Aucun délai ou timer n’est ajouté ; la notification de fin de redimensionnement règle seulement la géométrie finale.

`IPPM_NO_LAUNCH_PANEL=1 IPPM_CHECK_DEVICE_RESIZE=1` contrôle une page iPod simulée avec une bibliothèque vide : son nom se recentre dans le même appel à 1 200 puis 1 400 pt, puis revient à sa position précédente. Le scénario appelle le changement de taille natif, force le règlement de taille SwiftCrossUI et parcourt la mise en page native ; sur le build optimisé, les quatre opérations donnent une médiane de **89,81 ms**, maximum **92,08 ms**. Ce coût inclut ces passes forcées sur toute la fenêtre ; il ne mesure pas la cadence d’un geste de souris réel ni le seul déplacement du nom. Le panneau animé de lancement est désactivé pour ce contrôle, afin de ne pas redimensionner une fenêtre encore verrouillée à sa taille de lancement.
