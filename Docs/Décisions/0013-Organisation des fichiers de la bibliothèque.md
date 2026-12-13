# 0013-Organisation des fichiers de la bibliothèque

- **Statut** : acceptée, le 2026-12-07, décision du propriétaire.
- **Contexte** : le propriétaire veut trois dossiers distincts sur son ordinateur — Music, Soundtracks, Classical — où tout est rangé et renommé, et que changer la Section d'un morceau dans l'app déplace le fichier. Rien de tout cela ne concerne l'iPod, où les fichiers vivent dans `iPod_Control/Music/F00`…`F49` sous des noms de quatre caractères qu'aucun menu ne regarde. C'est donc une fonction d'organisation de bibliothèque sur l'hôte, et la seule du projet qui touche aux fichiers originaux de l'utilisateur.
- **Décision** : les trois dossiers **sont** les sources de la bibliothèque musicale, pas une seconde copie. Les tags font foi et les dossiers en sont la conséquence : la Section d'un morceau décide du dossier qui l'héberge, et la changer déplace le fichier. L'organisation est **désactivée par défaut** ; à la première activation, l'app montre la liste complète des déplacements prévus et ne touche rien avant accord, puis tient les dossiers en ordre en continu. Modèles de nom : `Music/<Album Artist>/<Album>/<n° - Titre>`, `Soundtracks/<Album>/<n° - Titre>`, `Classical/<Compositeur>/<Album>/<n° - Titre>`.
- **Conséquences** :
  - un fichier importé d'ailleurs est **copié** dans le bon des trois dossiers, l'original intact ; les fichiers hors de ces dossiers ne sont jamais déplacés, seulement signalés comme non organisés ;
  - jamais d'écrasement : une collision de noms est résolue par un suffixe, et les déplacements sont journalisés pour pouvoir revenir en arrière ;
  - les dossiers devenus vides sont supprimés, uniquement à l'intérieur des trois dossiers gérés ;
  - à l'import, un dossier d'origine nommé `Soundtracks` ou `Classical` **propose** une Section pour un fichier qui n'en a pas : un indice, jamais une autorité ;
  - un chemin ne sert jamais d'identité : la Sync selection et la déduplication inter-hôtes continuent de s'appuyer sur l'empreinte du fichier (voir [[Sync musicale portable]]), donc un déplacement ne perd ni sélection ni propriété.
