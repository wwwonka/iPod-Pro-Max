# 0010-Sync selection stockée sur chaque iPod

- **Statut** : acceptée, le 2026-12-03, décision du propriétaire.
- **Contexte** : la Sync selection (voir `GLOSSARY.md`) dit quels songs, albums et artistes partent vers un iPod. Un même hôte peut voir passer plusieurs iPods, et un même iPod croise de nombreux hôtes sur les trois plateformes (voir [[0007-Application entièrement portable]]). Une sélection globale, rangée sur l'hôte comme dans iTunes, aurait été plus simple mais aurait imposé le même contenu à tous les iPods.
- **Décision** : chaque iPod a sa propre Sync selection, stockée sur l'iPod. Un nouvel iPod part avec tout sélectionné ; les nouveaux songs y entrent d'office tant que l'utilisateur n'a pas choisi une sélection manuelle. Les coches (✓) des vues Musique montrent l'état pour l'iPod branché et sont masquées sans iPod ; un album ou un artiste sélectionné en partie affiche un tiret.
- **Conséquences** :
  - le format de la sélection fait partie des données de l'iPod (voir [[Sur l'iPod]]) et doit rester lisible par toutes les versions de l'app ;
  - la sélection doit désigner les songs par un identifiant stable, indépendant de l'hôte ;
  - aucune coche n'est affichée tant qu'aucun iPod n'est branché.
