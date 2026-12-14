# 0009-Comptes, sections et plug-ins

- Statut : acceptée par le propriétaire, 2026-11-28.
- Prolonge [[0008-Plug-ins hors processus]] ; détails des plug-ins : [[feature-plugins]].

## Contexte

Un même compte sert plusieurs sections : être connecté à Google donne YouTube Music (Music), des chaînes en flux (Podcasts), des Web Videos, Google Photos, les Contacts et le Calendar. Une page Settings rangée par plug-in, ou par section, répète les comptes et devient vite un fouillis. Le but : on connecte ses comptes une fois, on choisit ce qui va sur l'iPod, et brancher l'iPod suffit. L'iPod devient la sauvegarde, belle et rangée, de sa vie médiatique en ligne.

## Décision

Trois notions distinctes :

- **Compte** : ce que l'utilisateur connecte une seule fois (Google, Spotify, Apple, Pinterest…). C'est la seule chose à configurer.
- **Section** : ce qui arrive sur l'iPod (Music, Podcasts, Audiobooks, Videos, Photos, Contacts, Calendar).
- **Plug-in** : détail d'implémentation, jamais montré comme tel. Son manifeste déclare le compte qu'il utilise et ce qu'il fournit à chaque section.

Settings a deux écrans, construits à partir des manifestes (ils ne changent pas quand un service s'ajoute) :

1. **Accounts** : les comptes connectés, chacun avec les sections qu'il alimente, et « Add an account ».
2. **What goes on the iPod** : une liste par section. Une ligne n'apparaît que si son compte est connecté. En bas : synchro automatique au branchement, ou au clic sur Sync.

Règles :

- **Enrichissements sans section** : paroles, pochettes et métadonnées utilisent les comptes connectés, dans un ordre choisi par l'app (paroles : Spotify, puis Musixmatch anonyme, LRCLIB, YouTube Music). Au plus une ligne dans Advanced pour l'ordre ou la désactivation.
- **Services sans compte** (LRCLIB, MusicBrainz, RSS) : actifs sans configuration, absents de Accounts.
- **Sources sensibles** (Soulseek, téléchargement vidéo) : dans Advanced, désactivées par défaut, avec avertissement.
- **Un compte, plusieurs plug-ins** : une connexion est stockée une fois et partagée entre les plug-ins qui la déclarent. Chaque plug-in ne reçoit que les identifiants de son compte.
- **Compte emprunté** (2026-12-14) : un plug-in peut déclarer `borrowsAccount`, le compte d'un autre plug-in et un réglage `bool` désactivé par défaut. Il ne connecte rien lui-même et ne reçoit la session que si ce réglage est activé. yt-dlp s'en sert pour télécharger avec le compte Google.

## Manifeste

`plugin.json` gagne :

- `account` : un compte existant (`"google"`) ou un nouveau, avec sa méthode de connexion (navigateur, cookie, clé d'API, aucune).
- `provides` : capacités par section (`music.playlists`, `podcasts.feeds`, `videos.web`, `photos.albums`, `contacts`, `calendar`, `lyrics`, `artwork`, `metadata`).
- `hosts` : domaines contactés, montrés au consentement.
- `settings` : réglages propres, rendus automatiquement.

## Plug-ins de la communauté

- **Installer** : glisser un `.ippmplugin` sur Settings, ou « Add Plug-in… » dans Accounts. Il est copié dans `Plug-ins/` sur l'iPod (décision 0007).
- **Consentement** au premier lancement : auteur, signé ou non, sections ajoutées, domaines, compte.
- Ensuite, il s'intègre comme un plug-in intégré (badge « Community », « Remove » dans le menu de son compte).
- **Développer** : n'importe quel langage (contrat d'décision 0008), un exécutable par OS dans `bin/`, un modèle `Plugins/Template`, une commande de test du CLI qui valide le manifeste et rejoue des appels.
- **Robustesse** : un processus par plug-in ; un plug-in qui échoue souvent est mis en pause, avec la cause sur le LCD du lecteur. Signature et catalogue pourront venir plus tard sans changer le format.

## Conséquences

- Contacts et Calendar deviennent des sections de synchro (vCard et iCal sur l'iPod classic) : chantiers à part.
- Les paroles synchronisées restent dans la bibliothèque (LCD, futur visualiseur) ; seule la copie envoyée à l'iPod est nettoyée (texte sans marqueurs de temps, ID3v2.3).
- L'onglet Plug-ins actuel de Settings est remplacé par ces deux écrans.
