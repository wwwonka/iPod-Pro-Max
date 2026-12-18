# Filtre de section

Composant original de l’application : `SectionFilterSession` décrit son interaction, `SectionFilter` conserve le texte livré par `SectionScope`, `SectionControlsStyle` fournit les valeurs visuelles et `SectionControlsMac` adapte AppKit. La recherche de fenêtre reste indépendante.

| Événement | État et effets |
|---|---|
| Activation | Ouvre et demande le focus |
| Frappe | Garde le brouillon ; annule puis planifie une livraison à 60 ms |
| Composition IME | Garde le brouillon sans livraison intermédiaire |
| Collage, vidage, Entrée | Annule puis livre immédiatement |
| Échap ou Commande-point | Annule, vide, livre, rend le focus et ferme |
| Croix native | Vide, livre et demande le focus |
| Perte de focus | Reste ouvert si le texte est non vide, espaces compris ; sinon ferme |
| Nouveau scope | Annule, retire le focus sans retour à l’ancien répondant et charge le texte du scope |
| Rafraîchissement ordinaire | Préserve une frappe en attente |
| Nouvelle révision de reset | Annule le brouillon et recharge la valeur autoritaire |
| Callback différé | Ignore les générations et scopes périmés |

La session ne connaît ni horloge, ni vue, ni répondant natif. Les effets expriment annulation, planification, livraison et focus. L’adaptateur garde une référence faible au répondant précédent ; il décide des animations et exécute les effets sur la fenêtre concernée. Les révisions de reset sont transmises par les pages, y compris les fiches Album/Playlist et Games ; un reset des fiches préserve la grille derrière elles.

## Géométrie et mouvement

`SectionControlsLayout` (MacTheme) donne les deux états, fermé et ouvert, avec des `x` mesurés depuis le bord droit du contrôle, qui ne bouge jamais.

- Une seule loupe existe. Elle glisse de sa place dans le bouton à sa place dans le champ ; elle n’est ni remplacée ni redessinée. Le bouton Filter et le champ natif n’en dessinent pas.
- Le champ reste à sa place. Il est découvert à droite de la loupe à mesure qu’elle avance, et recouvert au retour. Il disparaît à la fin de la fermeture et ne prend plus de clic dès qu’elle commence.
- La place finale est posée tout de suite ; l’animation est un décalage horizontal qui part de la position vue à l’écran (`offset(seenAt:restingAt:)`) et finit à zéro. Un reclic repart donc de l’endroit visible, sans correction finale.
- Avec Reduce Motion, un fondu remplace le glissement.

## Vérifications

Les tests de session couvrent brouillon, reset, scope, callbacks périmés, composition, collage et focus. Les tests Mac couvrent ouverture, saisie, Échap, dessin natif et perte de focus. À reprendre à l’écran : croix native réelle, reclic puis Échap, IME, modes clair/sombre, Reduce Motion, transitions inverses, grille derrière fiche et recherche fenêtre indépendante. Les valeurs visuelles restent des choix de conception à valider par captures, sans mesure comparative revendiquée.
