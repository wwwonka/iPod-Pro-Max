# Renommer un volume FAT32 avec des majuscules et des minuscules

Recherche historique du 1er novembre 2026, puis reprise à la demande du propriétaire le 28 novembre. Le chemin macOS actuel et sa portée de validation sont décrits dans [[#Implémentation macOS — 28 novembre 2026]]. Les pistes différées et essais antérieurs ci-dessous ne décrivent pas tous l’implémentation retenue.

## Objectif

Depuis macOS, Windows ou Linux, renommer un iPod FAT32 avec un nom comme « iPod Julien » et retrouver cette casse après éjection et reconnexion. Le nom dans l'interface et l'iTunesDB et le nom du volume visible par le système sont deux choses distinctes. Avant la reprise du 28 novembre, `DeviceView.rename` modifiait l'iTunesDB, mais pas l'étiquette du volume.

L'application peut être exécutée depuis l'iPod. Elle doit rester utilisable normalement et ne faire aucun travail périodique dans l'attente d'une éjection.

## Parcours envisagé

L'utilisateur saisit le nom une seule fois. L'interface et l'iTunesDB sont mises à jour ; une demande durable de renommage du volume est enregistrée sur l'iPod, avec un état « en attente de l'éjection ». Lors de l'éjection demandée dans l'application : terminer ou refuser les transferts actifs, enregistrer les préférences et fermer les accès nécessaires, identifier précisément la partition, démonter sans forcer, modifier l'étiquette FAT32, synchroniser et vérifier les écritures, puis terminer l'éjection. Ne déclarer le changement réussi qu'après vérification ; conserver et signaler explicitement les demandes en attente ou les réussites partielles.

Quand l'exécutable tourne depuis l'iPod, il peut empêcher le démontage. Une piste est de démarrer un petit auxiliaire depuis l'ordinateur, puis de fermer l'application au moment de l'éjection pour lui laisser terminer l'opération. Son fonctionnement, sa distribution et ses autorisations restent à démontrer sur les trois OS. La fermeture seule ne doit pas éjecter implicitement un iPod que l'utilisateur continue d'utiliser. Un débranchement sans éjection ne permet pas de garantir l'opération : conserver la demande pour une éjection ultérieure.

Une autre piste est d'exécuter dès le départ une copie locale de l'application, avec la racine des données portables explicitement pointée vers l'iPod. Elle pourrait rester ouverte pendant le démontage, mais elle introduit du coût et de la complexité ; ne pas la considérer comme choisie. Les deux pistes exigent de traiter les fichiers ouverts par d'autres applications, les permissions, les annulations et les échecs de remontage ou d'éjection.

## Principe FAT32

La méthode du [fil MacRumors](https://forums.macrumors.com/threads/upper-and-lowercase-in-a-fat32-volume-name.677658/) écrit directement les octets du nom dans le secteur de démarrage et dans l'entrée de volume du répertoire racine. L'emplacement de cette entrée dépend du volume : ne jamais utiliser l'adresse fixe donnée dans l'exemple du forum. Le prototype local calcule la disposition et modifie aussi le secteur de démarrage de secours lorsqu'il est présent et cohérent.

Une étiquette FAT occupe 11 octets. Les caractères acceptés et leur encodage doivent être définis et validés explicitement ; le prototype est volontairement limité à 1–11 caractères ASCII (lettres, chiffres, espaces internes, tiret et souligné). Les noms plus longs, accents et autres caractères restent à concevoir. Le comportement des systèmes et de l'iPod avec des minuscules non standard doit être vérifié, sans promettre un affichage identique partout.

## Résultats observés

- **Image FAT32 hors ligne, macOS :** l'écriture directe d'`iPod Julien` dans l'étiquette racine et les secteurs de démarrage a produit une image que le propriétaire a montée et remontée dans le Finder avec la bonne casse. `fsck.fat -n` ne signalait pas d'erreur. Une copie a aussi été attachée comme périphérique virtuel, modifiée démontée, puis montée sous le nom `iPod Test`.
- **mtools :** `mlabel` a écrit la casse mixte dans le secteur de démarrage mais créé une étiquette courte en majuscules avec une entrée de nom long. Le propriétaire a constaté l'affichage en majuscules dans le Finder pour cette image.
- **Renommage natif macOS à chaud :** sur une image FAT32 standard, `diskutil rename` a affiché `Mon iPod` pendant le montage mais enregistré `MON IPOD` dans l'étiquette racine et le secteur de démarrage. Le [code source publié par Apple](https://github.com/apple-oss-distributions/msdosfs/blob/main/msdosfs.kextproj/msdosfs.kmodproj/msdosfs_vfsops.c) montre la conversion et l'écriture du nom. Une autre image, déjà modifiée pour la casse mixte, est revenue à l'ancien nom après remontage : ne pas généraliser ce cas.
- **Écriture brute à chaud sur macOS :** `/dev/disk8` a renvoyé `Resource busy` ; `/dev/rdisk8` a accepté l'écriture sur l'image jetable montée. Après démontage, l'ancienne étiquette racine était revenue alors que le secteur de démarrage gardait la nouvelle ; `fsck.fat -n` signalait leur divergence. Reproduit sans activité volontaire et avec création d'un fichier. Synchroniser d'abord le répertoire a fonctionné dans un essai sans activité ultérieure, mais a échoué après création et synchronisation d'un fichier. Ne pas déduire qu'une écriture brute sur volume monté est sûre.
- **Fedora Linux :** sur une image loop montée, une écriture brute suivie de la création d'un fichier, d'un `sync` et d'un démontage a conservé `iPod Linux` ; `fsck.fat -n` était propre. C'est un seul scénario, pas une preuve de sûreté sous accès concurrents.
- **Windows :** la VM répondait, mais la session testée n'avait pas les droits administrateur pour créer et monter le disque virtuel ; aucun essai FAT32 n'a été réalisé. La documentation de [`SetVolumeLabel`](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-setvolumelabela) mentionne la limite FAT de 11 caractères sans garantir la conservation de la casse.
- **Exécutable sur le volume, macOS :** un petit programme actif lancé depuis une image montée empêchait son démontage ; le même programme lancé depuis l'hôte permettait le démontage. Ce n'est pas encore un test de l'application complète.

Aucun iPod physique n'a été modifié durant ces essais. Les images de `/tmp/ipod-fat-test.*` sont temporaires et ne constituent pas des artefacts durables.

## Prototype et validation future

Les prototypes expérimentaux locaux se trouvent dans `Tools/Checks/FAT32Label/` : `prepare-test-image.py`, ses tests Python et `test-linux-mounted.sh`. Ils ne sont pas intégrés à l'application et ne sont pas un outil de renommage de disque physique. Vérifier leur présence dans le checkout avant de les utiliser.

Avant une mise en service : tests sur images et périphériques virtuels pour chaque OS, puis sur iPod physique ; test de reconnexion et d'affichage dans les systèmes et sur l'iPod ; coordination exclusive avec transferts et préférences ; validation de l'identité de la partition et des permissions ; contrôle des échecs d'écriture, déconnexion, éjection refusée, remontage et récupération. L'accès direct sur volume monté exige une preuve de coordination avec le pilote, pas seulement une relecture immédiate des octets.

## Implémentation macOS — 28 novembre 2026

La demande a été reprise par le propriétaire avec le script de référence `set_fat32_label.py` dans le worktree `iPod Firmware Reverse Engineering/custom-rockbox/scripts/`. Le parcours retenu est maintenant **immédiat, avec démontage/remontage**, plutôt que la file d’attente à l’éjection envisagée plus haut. Les résultats et pistes du 1er novembre restent historiques.

### Nom iTunes et nom de disque

- Le nom iTunes est le nom de la playlist maître dans l’iTunesDB. `DeviceName.database(for:named:)` prépare la base avec le writer et le checksum du modèle, puis la relit pour vérifier le nom avant toute écriture. Les signatures non prises en charge restent refusées.
- `DeviceName.rename` conserve les octets de la base d’origine, écrit la nouvelle base avec `FileOps.writeReplacing`, puis demande le renommage du volume. Une annulation ou un échec sans changement de label restaure la base d’origine exactement. Si le label a pu changer ou que le disque est indisponible, le résultat partiel est signalé au lieu d’annoncer un rollback réussi.
- Un iPod simulé ne change que son iTunesDB : ni le dossier de simulation ni le volume hôte ne sont renommés.
- Sur un vrai FAT32, le même nom doit être représentable en **1–11 octets ASCII**, avec espaces internes possibles et sans les caractères interdits `* ? . , ; : / \ | + = < > [ ] "`, contrôles ou espaces de début/fin. La validation FAT32 précède l’écriture de la base. Les majuscules et minuscules restent telles que saisies. Aucun nom long LFN de volume n’est fabriqué.
- Les autres formats de volume passent par `diskutil renameVolume` ; ils ne bénéficient pas d’une écriture FAT brute. FAT12/FAT16 restent explicitement refusés par ce chemin de conservation de casse.

### Opération sur la partition FAT32

`FAT32VolumeLabel` dans DeviceKit reprend le principe du script fourni : **modifier seulement l’entrée de label du répertoire racine**, sans toucher au BPB ni à sa copie de secours. La lecture du répertoire suit la FAT active et les chaînes de clusters fragmentées, avec validation de la géométrie, des bornes et des cycles. Les noms longs et entrées effacées sont reconnus. L’entrée de volume peut porter d’autres bits, notamment `archive` (`0x28` avec `volume ID`) : exiger exactement `0x08` manquerait les entrées produites par `newfs_msdos`.

Le code prépare une modification, relit le secteur pour vérifier qu’il n’a pas changé, écrit un secteur aligné, synchronise et vérifie les octets. Avec un label existant, seuls ses 11 octets sont modifiés ; les attributs et dates restent intacts. En l’absence d’entrée, une entrée libre sûre peut être réutilisée sans allouer de cluster ni étendre la FAT. Sans emplacement sûr, l’opération échoue.

La recherche d’un attribut contenant `ATTR_VOLUME`, après exclusion des entrées LFN, correspond aussi au [scan du répertoire racine publié par Apple](https://github.com/apple-oss-distributions/msdosfs/blob/main/msdosfs.kextproj/msdosfs.kmodproj/msdosfs_vfsops.c).

L’app passe par `VolumeRenamer` (DeviceKit), le même appel sur chaque OS ; Windows et Linux y ajouteront leur méthode après la V1. Sur macOS, `MacVolumeRename` et l’exécutable `FAT32LabelHelper` assurent l’enveloppe système :

1. Lire les informations de la partition montée ; exiger un volume externe et mémoriser son identifiant BSD, son UUID et son point de montage.
2. Copier l’auxiliaire et son éventuel runtime dans un dossier temporaire privé sur le Mac. L’app ne dépend donc pas d’un auxiliaire encore situé sur le volume à démonter.
3. Demander l’autorisation administrateur via le dialogue système macOS. Aucun service privilégié permanent n’est installé.
4. Dans l’auxiliaire, revérifier l’identité de la partition, son format FAT32, son UUID, son point de montage et la présence d’`iPod_Control`, puis démonter **sans forcer**.
5. Vérifier le point de montage vide, appliquer le changement sur `/dev/rdiskNsM`, puis remonter au point de montage d’origine pour garder les chemins de l’app valides pendant la session.
6. Vérifier le nom rapporté par macOS. En cas d’erreur, tenter le remontage et signaler explicitement un éventuel résultat partiel.

Si le nom du volume est déjà exactement celui demandé, le renommage du disque est évité : pas de démontage ni d’autorisation pour cette étape.

### Coordination et interface

`DeviceRenameController` appartient à la connexion, pas à une vue éphémère. Il exclut les transferts et l’éjection concurrents via la garde de MusicTransfer, vide les préférences en attente avant le démontage et conserve le périphérique dans la liste pendant cette brève disparition. Une découverte explicite rafraîchit ensuite les titres et les caches. Aucun polling de volume n’est ajouté.

L’éditeur natif soumet le texte courant du champ, plutôt qu’une ancienne copie du binding. La page est désactivée pendant l’opération ; le nom soumis reste visible pendant l’écriture et n’est confirmé comme enregistré qu’après réussite. Progression et erreurs passent par `PlayerActivityController` dans le LCD, sans échec silencieux ni bandeau supplémentaire.

Le clic du crayon a été corrigé après un signalement supplémentaire : `HoverSymbolButton.hitTest` renvoyait systématiquement le bouton, y compris masqué ou hors de ses limites. Le bouton Annuler masqué interceptait donc le clic au point du crayon. Le contrôle conserve maintenant le hit-test AppKit avant de rediriger les clics de son image décorative vers le bouton.

Le crayon active le champ de nom existant, lui donne le focus et sélectionne tout le texte. Il disparaît en fondu de 160 ms pendant que les boutons de validation et d’annulation apparaissent en 180 ms au même endroit ; le mouvement inverse ramène le crayon en quittant l’édition. Réduire les animations rend ces transitions immédiates. Entrée ou ✓ valide le texte courant ; Échap ou × annule. Un clic extérieur annule et restaure le nom initial. Valider un nom inchangé produit également une annulation, sans accès au disque ni activité de renommage. Le crayon est placé après la largeur mesurée du texte avec un écart de 6 pt avant sa zone de bouton, abaissé de 1 pt par rapport au réglage précédent suivant la revue optique ; ✓ reprend exactement son emplacement. Les boutons font 20 pt de large et × se trouve 20 pt plus loin : leurs zones cliquables se touchent sans se chevaucher. Les contrôles restent neutres à leur apparition et ne s’allument qu’après un mouvement de souris.

Le champ utilise un `NameFieldEditor` dédié, fourni par sa cellule via `fieldEditor(for:)`. Son curseur texte est limité à la zone des caractères visibles ; le reste du champ, les marges et les boutons gardent la flèche. Les zones de curseur sont invalidées après modification du texte. La prise de focus remet immédiatement la flèche pour ne pas faire apparaître brièvement le curseur texte sous les boutons. Un moniteur local de clic n’existe que pendant l’édition et transmet le clic extérieur après annulation. Les autres champs de la fenêtre conservent leur éditeur standard. Le contrôle natif vérifie l’écart commun crayon/✓, les zones des boutons et les curseurs sur le texte et dans l’espace vide, en plus des scénarios de frappe et d’annulation.

### Stabilité de la frappe et de la validation — 29 novembre 2026

Deux retours visuels ont été corrigés : l’ancien titre réapparaissait entre la sortie du champ et la fin de l’écriture, et le champ pouvait bouger pendant une frappe rapide.

- `PageState.beginRename` expose le nom soumis pendant l’opération. La sortie d’édition, le texte soumis et l’état en cours sont publiés ensemble, puis la confirmation enregistrée les remplace en une publication. Une erreur remet directement le brouillon en édition. Le chargement d’un nouveau snapshot pour le même appareil conserve l’édition et l’éventuel nom en attente.
- Le widget et le champ macOS réservent au moins 320 pt de texte et 59 pt d’actions dans les deux modes. Le crayon est positionné sur la largeur réelle du texte, indépendamment de cette réserve. Les actions suivent le texte nativement pendant la frappe, sans redimensionner le champ ni republier le binding. L’en-tête reste ancré à gauche ; les noms plus longs utilisent le défilement horizontal natif du curseur.
- AppKit possède le brouillon, la sélection et le défilement du field editor jusqu’à la validation. Le binding n’est publié qu’à la soumission ; une mise à jour de vue retardée ne réinjecte donc plus un ancien texte pendant la frappe. Les propriétés d’édition et la mise en page ne sont réappliquées que lorsqu’elles changent.

Le contrôle natif insère rapidement les caractères via le field editor et réapplique volontairement un binding obsolète. Il vérifie la conservation du texte, du curseur, de l’origine de défilement et du cadre, sans publication du binding par caractère. Il maintient ensuite l’ancien nom enregistré pendant une confirmation simulée retardée : le nouveau nom reste affiché avant et après confirmation, et un échec revient au brouillon sans flash de l’ancien titre.

### Limite à la frappe et transitions — 29 novembre 2026

`DeviceNameInputRules` fournit les règles partagées. Le snapshot détermine le format du volume hors du thread principal (`statfs` sur Mac) ; les volumes `msdos` utilisent la limite de 11 octets ASCII. Un appareil réel encore en chargement prend cette règle conservatrice, puis la règle du snapshot. Le formatter bloque immédiatement les caractères ou collages excédentaires avec `NSSound.beep()`, le son d’alerte système. Une suppression ou un remplacement autorisé reste possible, y compris pour nettoyer un ancien nom déjà trop long. Aucun collage n’est tronqué silencieusement.

`RenameControlsView` conserve des positions distinctes pour le groupe sortant et le groupe entrant. Le fondu est croisé, sans intervalle vide ni déplacement du bouton sortant avant sa disparition. Une révision invalide les anciennes fins d’animation si l’utilisateur entre/sort rapidement. Échap termine l’éditeur natif et restaure immédiatement le nom mémorisé à l’entrée avant d’appeler la mise à jour de vue, ce qui évite une réapparition du brouillon au milieu du fondu.

`SymbolInteraction.hoverFadeIn` / `hoverFadeOut` (180/160 ms) sont les constantes communes aux nouvelles actions et au mute, via les alias historiques de `RailButton`. La teinte passe du gris secondaire au blanc en mode sombre, au noir en mode clair, puis revient au gris. Les événements d’entrée générés par la nouvelle géométrie sont ignorés jusqu’au premier mouvement de souris après une transition.

### Vérification et limites

- `swift test --filter DeviceNamingTests` : onze tests passent, dont conservation exacte des octets hors label et des BPB, FAT active/racine fragmentée, création d’entrée absente, refus d’une modification concurrente, noms invalides, nom iTunes simulé, restauration après annulation et maintien cohérent du nom en cas de résultat partiel. Le contrôle de catalogue et celui du conteneur d’icône sont décrits dans [[Icônes des appareils iPod]].
- Image jetable de 128 Mo formatée en FAT32 par macOS : extraction de la partition, modification hors ligne par le même code Swift puis montage réel par `hdiutil`. `diskutil info -plist` rapporte exactement **`iPod MiXeD`**. Ce test a permis de vérifier l’attribut `0x28` du label réel.
- Sur cette image, l’UUID est conservé au démontage ; `diskutil info -plist` indique un `MountPoint` vide. Le code n’attend pas une clé `Mounted` qui n’était pas présente dans le relevé.
- `IPPM_CHECK_DEVICE_NAMING=1` vérifie la soumission du texte courant et la priorité/cache des icônes sur des dossiers temporaires uniquement.
- Ce contrôle couvre désormais aussi le routage d’un clic au point du crayon, l’exclusion du bouton Annuler masqué et des points hors limites, le focus et la sélection du champ, les fondus, ✓/×, Entrée/Échap et l’alignement vertical des glyphes. Il utilise le même chemin de configuration native que la vue SwiftCrossUI ; aucun de ces gestes de test ne renomme un disque physique.
- Build macOS universel optimisé réussi ; l’auxiliaire embarqué contient arm64 et x86_64 et sa signature ad hoc est vérifiée. Le contrôle natif passe également sur l’app assemblée, relancée ensuite avec l’iPod simulé. L’auxiliaire lancé sans élévation refuse la demande avant toute recherche ou écriture de disque.

Aucun iPod physique n’a été renommé pendant ces vérifications. Le dialogue administrateur et la séquence complète privilégiée restent à valider lors d’un renommage réel choisi par le propriétaire. Les refus de démontage restent possibles si un média, un autre programme ou **l’app exécutée depuis l’iPod** garde des fichiers ouverts : le code ne force pas le démontage et ne ferme pas l’app automatiquement. Lancer la copie Mac de l’app permet de traiter ce dernier cas. Le relais avec fermeture/réouverture et la file durable à l’éjection restent des pistes, non implémentées.

Les modules de lecture/écriture du label et de nommage iTunes sont partagés. L’autorisation, le démontage et le remontage sont implémentés et compilés sur macOS uniquement ; aucun portage ni test Windows/Linux n’a été réalisé dans cette reprise.
