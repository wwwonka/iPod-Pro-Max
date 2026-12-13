# Mission : l'architecture d'iPod Pro Max

## Pourquoi
Pouvoir lire le dépôt, juger une proposition d'architecture et trancher, pendant que Claude écrit le gros du code. Le but est une codebase belle et intelligible, où un changement d'interface s'écrit **une seule fois** et arrive sur macOS, Windows et Linux, jamais en triple.

## Réussir, c'est
- Savoir dire, pour n'importe quel changement, dans quel fichier et quelle couche il doit tomber.
- Reconnaître une triple écriture (ou une double copie sur Mac) dans une proposition ou un diff.
- Juger si un module est profond ou superficiel, et si une seam est réelle.
- Valider ou refuser une arborescence de fichiers « un fichier par partie de l'interface ».

## Contraintes
- Le propriétaire décide ; Claude code. Pas besoin de savoir écrire du Swift soi-même.
- Leçons courtes, en français, ancrées dans le vrai code du dépôt.
- Mac seulement jusqu'à la V1, mais tout est pensé pour le port.

## Hors sujet
- Écrire du Swift ou de l'AppKit à la main.
- Le détail de WinUI ou GTK tant que le port n'a pas commencé.
