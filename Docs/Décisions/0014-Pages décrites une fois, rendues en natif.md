# 0014-Pages décrites une fois, rendues en natif

> **Précisée par [[0015-Architecture cible]].** L'apparence de chaque partie est écrite une fois dans UI et utilise le contrat Rendering ; les décisions sont dans Logic et les valeurs dans MacTheme. Les vues AppKit directes restent admises sur Mac pendant la transition. Le mécanisme PageSpec décrit ici reste celui du code actuel, sans imposer une implémentation séparée de chaque vue par OS dans la cible.

- **Statut** : acceptée, le 2026-12-12, décision du propriétaire.
- **Contexte** : les pages faites de contrôles (page iPod, plus tard Réglages, réglages des plug-ins, fenêtres d'information) étaient écrites en SwiftCrossUI. Ses contrôles sont déjà natifs, mais son moteur recalcule l'arbre de vues et refait la mise en page à chaque changement d'état ou de taille. Sur la page iPod, un redimensionnement de fenêtre prenait environ 115 ms. Réécrire ces pages en AppKit seul aurait obligé à refaire chaque futur changement trois fois, une fois par plateforme.
- **Décision** :
  - une page de contrôles est **décrite une fois**, sous forme de données, dans le code partagé : `PageSpec` (`Sources/UI/Rendering/PageSpec.swift`). La description contient des blocs (en-tête, bannière, stockage, statut, carte, rangée de boutons) et des rangées (case à cocher, choix, légende, séparateur), chacun avec un identifiant stable. L'état, les textes, les règles et la réaction aux actions (`PageEvent`) restent dans le code partagé, par exemple `DeviceView.summarySpec` et `DeviceView.handle(_:)` ;
  - chaque plateforme a **un moteur de rendu natif**, écrit une seule fois. Sur Mac, c'est `NativePage` (`Sources/Platforms/Mac/Rendering/PageViewMac.swift`) : une `NSScrollView` AppKit qui garde chaque élément par son identifiant et le met à jour sur place. SwiftCrossUI ne place que cette vue ; AppKit fait la mise en page et le défilement ;
  - les vues spéciales (grilles de pochettes ou de photos, listes de pistes) restent des composants natifs par plateforme, alimentés par des données partagées.
- **Conséquences** :
  - ajouter, retirer ou reformuler une option, ou changer une règle qui la grise, ne touche que la description : le changement arrive sur les trois plateformes d'un coup ;
  - un nouveau **type** d'élément (par exemple un curseur) doit être ajouté à chaque moteur de rendu ;
  - le portage Windows et Linux devra écrire un moteur pour WinUI et un pour GTK. D'ici là, ces plateformes gardent l'ancienne page SwiftCrossUI (`devicePage` dans `DeviceView.swift`), qui sera supprimée à ce moment-là ;
  - mesure sur Mac, page iPod : redimensionnement de la fenêtre de 115 ms à environ 25-30 ms ; le haut de la page reste en place sans code de recalage.
