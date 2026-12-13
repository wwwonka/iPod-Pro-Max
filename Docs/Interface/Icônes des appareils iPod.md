# Icônes des appareils iPod

Ajout du 28 novembre 2026. Le but est de garder l’icône personnalisée d’un iPod, puis d’utiliser une illustration officielle du modèle lorsqu’elle manque. Les ressources sont embarquées pour ne pas dépendre de la présence du framework Apple sur l’ordinateur et préparer les futurs ports.

## Provenance et stockage

Les **138 fichiers ICNS** directement présents dans `/System/Library/PrivateFrameworks/AMPDevices.framework/Versions/A/Resources/` ont été copiés dans `Resources/DeviceIcons/Originals/`. Toutes les variantes sont conservées, y compris les icônes de sidebar et celles d’autres appareils Apple du même répertoire.

`Tools/Vendor/import-device-icons.swift` reproduit l’import depuis la racine du dépôt. Il conserve les originaux et produit dans `PNG/` une version de chaque icône, sans fond ajouté, à **256 pixels au maximum** ; les sources plus petites gardent leur résolution native. `Manifest.json` donne la provenance, la version de macOS de l’import, les dimensions PNG et le SHA-256 de chaque original. Ce sont des ressources provenant d’Apple, pas des illustrations créées par le projet.

Le catalogue est une ressource SwiftPM de la cible `AppAssets`, dont iPodKit dépend. Le build macOS le copie également dans `Contents/Resources/DeviceIcons` de l’app assemblée manuellement. Le code de production ne lit jamais AMPDevices. Les PNG sont disponibles pour les futures vues WinUI/GTK ; leur intégration et leur packaging sur ces plateformes restent à faire.

## Choix du modèle

`DeviceIconCatalog` est du Foundation partagé : il associe `IPodGeneration` et la couleur connue dans `IPodModelInfo` à un nom de ressource. La détection existante lit SysInfo/SysInfoExtended, avec repli sur l’identification USB quand disponible.

| Famille | Ressources utilisées |
|---|---|
| iPod 1/2, troisième génération | `iPod1`, `iPod2` |
| Quatrième génération, photo, vidéo | `iPod4`, `iPod5`, `iPod6`, variantes de couleur/U2 |
| mini 1/2 | `iPod3`, `iPod3B` ; argent commun quand Apple ne fournit pas de variante 3B |
| classic | `iPod11`, noir ou argent |
| nano 1 à 7 | `iPod7`, `iPod9`, `iPod12`, `iPod15`, `iPod16`, `iPod17`, `iPod18/18A` |
| shuffle 1 à 4 | `iPod128`, `iPod130/130C`, `iPod132`, `iPod133/133B/133D` |
| touch, iPhone, iPad | Icône officielle de sidebar disponible pour la famille |
| Modèle inconnu | `iPodGeneric` |

Les noms de couleur sont normalisés, notamment noir/gris foncé pour les nano/shuffle et U2 pour noir/rouge. Une couleur absente ou non reconnue prend une variante neutre existante ; le code ne prétend pas retrouver une couleur qui n’est pas exposée par les métadonnées. Il ne distingue pas toutes les révisions esthétiques annuelles ni toutes les générations de touch/iPhone/iPad que le modèle de détection regroupe aujourd’hui.

## Priorité et performance

`MacVolumeIconLoader` charge dans cet ordre :

1. `.VolumeIcon.icns` à la racine du volume, si ImageIO sait le décoder.
2. PNG du catalogue correspondant au modèle et à sa couleur connue.
3. Glyphe système iPod si les deux images sont indisponibles.

L’app utilise ce choix dans la page de détails et dans la transition de lancement. Ce repli automatique **n’installe pas** l’icône officielle sur le disque et n’écrase pas une icône personnalisée. Le choix explicite ci-dessous permet maintenant de modifier cette dernière. Une icône personnalisée illisible laisse le catalogue prendre le relais.

Le chargement et le décodage se font hors de l’acteur principal. Les succès et échecs de lecture du volume sont gardés en cache par racine ; les images officielles sont partagées par nom de ressource. Aucun accès disque par rendu ou redimensionnement, aucune nouvelle minuterie. Seules les images utiles sont décodées ; le catalogue entier n’est pas chargé en mémoire.

## Vérifications

- Les originaux et les PNG sont importés à raison de 138 paires ; le manifeste conserve les empreintes des sources.
- `DeviceNamingTests` résout chaque génération et un éventail de couleurs vers un PNG embarqué existant, avec vérification de la signature PNG.
- Le contrôle natif `IPPM_CHECK_DEVICE_NAMING=1` vérifie qu’une image officielle se décode et se réutilise depuis le cache, puis qu’un fichier personnalisé présent sur un dossier temporaire reprend la priorité.
- Les illustrations ont été comparées sur une planche locale pour vérifier les grandes familles. Le rendu de chaque modèle physique n’a pas été validé individuellement.

Le renommage du disque et du nom iTunes est décrit dans [[Renommer un volume FAT32]].


## Choisir une icône personnalisée — 29 novembre 2026

Cliquer l’image de l’iPod ouvre une feuille de sélection d’image. Son menu contextuel propose « Choose Custom Icon… » et « Use Model Icon » pour retirer la personnalisation. Le changement s’applique au disque, pas seulement au cache de l’app. Les opérations concurrentes de synchronisation, renommage et éjection sont exclues ; les erreurs passent par le LCD.

`DeviceIconWriter` est un acteur distinct : il décode hors du thread principal, tient compte de l’orientation et de la meilleure représentation d’un ICNS, puis ajuste l’image dans un carré transparent de 512 px sans étirement. `DeviceCustomIcon` construit un ICNS standard à représentation PNG (`ic09`) ; son extraction PNG est du Foundation partagé pour les futurs ports.

Le fichier `.VolumeIcon.icns` est écrit atomiquement à la racine. L’[API NSWorkspace.setIcon](https://developer.apple.com/documentation/appkit/nsworkspace/seticon(_:forfile:options:)) applique aussi les métadonnées Finder. Apple autorise cet appel hors du thread principal à condition de sérialiser les appels, ce que garantit l’acteur. Sur un dossier simulé, Finder peut aussi produire `Icon\r` ; le fichier ICNS portable est conservé explicitement. Une écriture qui échoue tente de restaurer l’ancienne personnalisation. Le reset retire le fichier et les métadonnées personnalisées, puis l’app retrouve son icône officielle de repli.

Le cache invalide ses lectures en cours avec un jeton et notifie les vues de ce volume. L’image actuellement visible reste affichée pendant le décodage de la suivante, sans passage par un placeholder générique.

Vérifications supplémentaires : écriture/décodage/retrait de l’ICNS sur un dossier temporaire, rechargement de la vue et retour au cache officiel ; sur une image FAT32 montée jetable, présence du fichier et du bit Finder « custom icon » vérifiées, puis reset réussi. Aucun iPod physique n’a reçu une nouvelle icône pendant ces essais.
