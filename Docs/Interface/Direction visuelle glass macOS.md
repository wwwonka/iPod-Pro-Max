# iPod Pro Max Organisation de l’interface glass

## Objectifs et périmètre

Affiner le rendu de l’interface macOS existante, dont l’organisation générale est déjà définie. L’app doit évoquer une version augmentée de macOS, fidèle à ses usages, avec une profondeur subtile et une présence légèrement futuriste.

iPod Pro Max modernise l’expérience iTunes pour l’iPod classic : écoute, gestion musicale et synchronisation restent au cœur d’une application multifonctionnelle.

## Organisation de la fenêtre

La disposition existante reste la base. La hiérarchie de profondeur souhaitée comporte trois plans, du plus proche au plus éloigné :

1. Rail et toolbar sur un même plan.

2. Sidebar sur un plan intermédiaire.

3. Main content view au fond.

Le relief entre ces plans doit évoquer des plaques de verre fin superposées, avec des ombres de contact discrètes et des arêtes lumineuses suggérant leur épaisseur. Certains boutons et certaines pochettes pourront ensuite sembler flotter légèrement au-dessus de leur support ; cet effet reste secondaire et subtil. Les surfaces restent jointives et conservent leurs proportions actuelles. De fines arêtes et ombres aux jonctions doivent exprimer leur décalage. Des contours extérieurs pourront être ajoutés ; quelques pixels de marge supplémentaires autour des formes ne seront envisagés que si les effets manquent de place.

## Surfaces glass et hiérarchie visuelle

La première direction est un verre sombre, givré et frosted. La matière combine flou, transparence, gradients et bordures inspirées du neumorphisme pour donner une impression de volume et de couches superposées. Le fond transmet surtout ses couleurs et ses grandes masses ; ses détails restent fortement diffusés. Essayer des différences faibles de diffusion : rail et toolbar un peu plus cristallins, sidebar légèrement plus givrée, contenu plus calme pour la lecture. Préserver dans chaque plan la transmission des couleurs du fond.

La transparence actuelle est une base à préserver : l’app doit continuer à changer de couleur selon les applications ou le fond situés derrière la fenêtre, sans teinte définitive imposée. Le manque à combler concerne surtout la profondeur et la superposition en trois dimensions. Le rendu doit aussi rester raffiné sur un arrière-plan uniformément gris.

Les quatre références fournies servent à explorer : les ombres et lumières de bord du neumorphisme ; la transparence givrée et les contours lumineux ; la superposition de surfaces dans une interface musicale ; la matière gris fumé et les reflets sur fond neutre.

Un grain discret reste une piste expérimentale, sans décision de l’adopter. Son intérêt devra être jugé visuellement.

## Navigation et interactions

Conserver l’organisation fonctionnelle existante. La conception porte d’abord sur la matière, les contours, les gradients et la profondeur. Le LCD conserve son traitement actuel pendant la première passe ; son relief sera réévalué après les trois plans principaux.

## Décisions validées

- Travailler le rendu de l’existant.

- Exprimer trois niveaux de profondeur : rail et toolbar, sidebar, contenu principal.

- Valider d’abord la matière sombre et givrée, puis décliner le rendu clair.

- Employer des gradients et des bordures inspirées du neumorphisme. L’éclairage de référence vient du haut centre, de façon diffuse et fixe, en cohérence avec la position du LCD. Il sert à modeler les arêtes et les ombres ; éviter les reflets brillants de carrosserie ou les grandes bandes spéculaires.

- Obtenir un résultat élégant même sur un fond gris uniforme.

- Préserver la vocation de gestion musicale, d’écoute et de synchronisation de l’iPod classic.

## Réglages à valider visuellement

L’intensité exacte des arêtes, des ombres et des différences de givre sera réglée visuellement sur l’interface existante. Les proportions ne seront élargies que si cela devient nécessaire.

La première passe devra permettre de juger la profondeur sur un fond gris uniforme et la conservation de la transparence sur des fonds variés.

La direction générale a été validée par Julien le 7 décembre 2026. Elle constitue la référence du premier essai dans l’app.

- Essai comparatif facultatif avec et sans grain ; adoption non décidée.

Le relief des boutons et des pochettes, le réajustement éventuel du LCD et l’apparence claire viennent après la validation des trois plans principaux.

## Réalisation macOS

La matière existante reste fondée sur `NSVisualEffectView`, avec son arrière-plan natif et ses teintes de profondeur actuelles. Les ajouts de relief sont neutres : ils laissent les couleurs du bureau et des fenêtres derrière l’app traverser le verre.

`GlassReliefMac.swift` définit un cadre continu comprenant toolbar, rail et retours minces en bas et à droite. Le rectangle de son évidement est converti directement depuis celui du masque du panneau natif ; il n’existe plus de second calcul du bas du cadre. Le contour extérieur est exclusivement celui d’AppKit : aucun second trait gris ni masque de coins superposé ne tente de le reproduire.

La profondeur s’exprime par paliers : cadre supérieur, listes intermédiaires, grille ou détail au fond. Le cadre porte une ombre de contact de 18 points vers le bas et de 14 points côté rail. La sidebar porte une ombre de 26 points, et le bord des listes secondaires une ombre graduelle de 28 points sur le détail. Ces ombres sont neutres et transparentes, avec une légère lumière d’arête. Le contenu sombre utilise une teinte noire de 46 %, les listes intermédiaires de 22 %, sans couleur fixe ajoutée. Aucun voile lumineux rectangulaire ne couvre le contenu.

Les effets ne changent pas les dimensions des panneaux. Les séparateurs de sidebar et de listes secondaires partagent une cible de redimensionnement de 9 points. La poignée des listes est placée dans leur conteneur large pour rester accessible de part et d’autre du trait, même avec les wrappers SwiftCrossUI d’un point. Le trait reste fin en attendant le travail dédié sur son rendu 3D. Le LCD, les boutons et les pochettes conservent leur traitement. Aucun grain n’est ajouté à cette première passe.

Le dessin et les calques d’ombre réagissent aux changements de géométrie et d’apparence ; il n’ajoute aucun minuteur, capture d’écran ou animation continue. Le fond reste calculé par le matériau système. La version claire utilise une intensité atténuée, en attendant son travail visuel dédié.

### Vérification de la première passe

Le build macOS universel arm64 et x86_64 passe. Les vérifications natives de persistance, fermeture et redimensionnement de la sidebar passent. Le contrôle du layout du lecteur passe de 820 à 1600 points ; une mesure comparable donne 3,77 ms de médiane contre 3,96 ms sur la version précédente. Ces mesures de layout ne couvrent pas tout le coût du rendu.

Les captures de la fenêtre réelle ont été examinées dans les vues chansons et albums, avec la bibliothèque existante et l’iPod simulé. Le contrôle automatisé du survol du lecteur reste non évalué : il a perdu le focus de fenêtre lors de ses deux exécutions. Le dosage esthétique, le grain et une comparaison contrôlée des arrière-plans restent à apprécier visuellement.


### Vérification du cadre continu et des poignées

Le build macOS universel et les contrôles natifs de sidebar passent après les corrections. Les tests couvrent la poignée de liste au travers des wrappers étroits, ses déplacements, son masquage, la sauvegarde de largeur et son installation différée sans créer de panneau supplémentaire dans le split natif.

Dans la fenêtre réelle, un glissement commencé à trois points du trait de la liste d’artistes augmente sa largeur de 40 points sans changer celle de la sidebar ; le glissement inverse restaure la largeur de départ. Les captures confirment la suppression du rectangle supérieur, le contour intérieur continu et le recalage des coins du cadre.

### Alignement partagé et profondeur accrue

La vérification native du cadre passe dans les deux orientations de coordonnées AppKit et après redimensionnement : le haut, le bas et le côté droit utilisent exactement la découpe du panneau. Elle vérifie aussi l’absence de bordure extérieure synthétique. Les contrôles de sidebar et de poignées de listes passent avec les nouvelles ombres.

La capture du détail d’artiste confirme une liste intermédiaire plus élevée visuellement, grâce à son ombre graduelle sur le contenu arrière. Les dimensions et les cibles de redimensionnement de 9 points sont conservées. La différence entre paliers vient des ombres et des teintes neutres, sans animation permanente ni ajout de couleur fixe.

### Alignement des titres et barres de colonnes

Le haut des capitales du titre dans le détail d’artiste s’aligne sur celui du nom de section de la sidebar. La position du titre de sidebar reste inchangée ; la mesure utilise sa ligne de base et la hauteur des capitales, car les polices ont des tailles différentes.

La table du détail d’artiste utilise le style natif plain sans les marges implicites du style automatique. Les boutons des albums et ceux de l’en-tête partagent ainsi le même bord droit ; les cartes de pistes suivent ce bord. La liste d’artistes dispose de 5 points d’espace initial au-dessus de sa première ligne, tout en conservant son défilement sous la toolbar.

La barre des colonnes conserve son verre et ses interactions natives. Une arête claire très fine et une ombre de contact de 8 points sous la barre lui donnent un relief au-dessus des pistes. L’ombre ne reçoit pas les clics et reste indépendante du redimensionnement des colonnes.

La compilation macOS universelle passe. Le contrôle natif des vues Artists et des colonnes passe, ainsi que le défilement de 5 000 pistes sur 120 frames (médiane 6,33 ms, p95 9,75 ms). Les captures dédiées confirment les capitales alignées, les boutons d’albums sur les mêmes axes que ceux de l’en-tête, la marge initiale de la liste et le relief de la barre des colonnes.
