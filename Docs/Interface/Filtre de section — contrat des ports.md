# Filtre de section

Composant original de l’application : `SectionFilterSession` décrit son interaction, `SectionFilter` conserve le texte livré par `SectionScope`, `SectionControlsStyle` fournit les valeurs visuelles et `SectionControlsMac` adapte AppKit. La recherche de fenêtre reste indépendante.

| Événement | État et effets |
|---|---|
| Activation | Ouvre et demande le focus |
| Frappe | Garde le brouillon ; annule puis planifie une livraison à 60 ms |
| Composition IME | Garde le brouillon sans livraison intermédiaire |
| Collage, vidage, Entrée | Annule puis livre immédiatement |
| Échap ou Commande-point | Annule, vide, livre, rend le focus et ferme |
| Croix native | Vide, livre et garde le focus ; ne le redemande pas si le champ l’a déjà |
| Perte de focus | Reste ouvert si le texte est non vide, espaces compris ; sinon ferme |
| Nouveau scope | Annule, retire le focus sans retour à l’ancien répondant et charge le texte du scope |
| Rafraîchissement ordinaire | Préserve une frappe en attente |
| Rafraîchissement préparé avant la dernière livraison | Ignoré, jusqu’à ce que la page renvoie le texte livré |
| Nouvelle révision de reset | Annule le brouillon et recharge la valeur autoritaire |
| Callback différé | Ignore les générations et scopes périmés |

La session ne connaît ni horloge, ni vue, ni répondant natif. Les effets expriment annulation, planification, livraison et focus. L’adaptateur garde une référence faible au répondant précédent ; il décide des animations et exécute les effets sur la fenêtre concernée. Les révisions de reset sont transmises par les pages, y compris les fiches Album/Playlist et Games ; un reset des fiches préserve la grille derrière elles.

## Géométrie et mouvement

`SectionControlsLayout` (MacTheme) donne les deux états, fermé et ouvert, avec des `x` mesurés depuis le bord droit du contrôle.

- Le bord droit ne bouge jamais. Il est 6 pt en retrait de celui de Search, pour le survol de la loupe fermée (22 × 20 pt, rayon 3) comme pour le champ ouvert (150 × 20 pt).
- Le contrôle est centré dans une bande de 28 pt : la barre d’une grille, ou le rang au-dessus des titres d’une liste.
- Le champ naît du rectangle de la loupe. Une seule distance (`travel`) et une seule courbe déplacent son bord gauche, la loupe et le texte : le retrait entre eux est constant. Le contour est élargi, jamais étiré. Seul le texte est coupé au bord droit, par un fondu.
- L’ouverture dure 0,38 s et la fermeture 0,46 s, avec une courbe amortie sans rebond (`fieldCurve`). Le focus est pris tout de suite. Dès la fermeture, le bouton reprend les clics ; son survol n’est dessiné qu’à la fin.
- « Filter » occupe la place du texte saisi. Dans le champ vide, le curseur recule de 1 pt pour ne pas le toucher.
- La place finale est posée tout de suite ; un reclic repart de ce qui est visible.
- Le contour est celui de Search (`SearchFieldStyle`) : filet au repos, fond et anneau système avec le focus, fond dans une fenêtre inactive. Search n’a pas d’état de survol propre, le champ non plus.
- Avec Reduce Motion, un fondu remplace le glissement.

## Vérifications

Les tests de session couvrent brouillon, reset, scope, callbacks périmés, composition, collage et focus. Les tests Mac couvrent ouverture, saisie, Échap, dessin natif et perte de focus. À reprendre à l’écran : croix native réelle, reclic puis Échap, IME, modes clair/sombre, Reduce Motion, transitions inverses, grille derrière fiche et recherche fenêtre indépendante. Les valeurs visuelles restent des choix de conception à valider par captures, sans mesure comparative revendiquée.
