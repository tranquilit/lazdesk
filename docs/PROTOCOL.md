# Protocole LazDesk v9

Incompatible avec les versions réseau précédentes. Nouveau protocole : sous-protocole WSS `lazdesk-9`, route `/ldnext`. Toutes les valeurs entières multioctets sont little-endian, sans alignement Pascal implicite. Le transport doit fournir des messages fiables et ordonnés. Il ne connaît ni les types d'images ni les permissions. Limite par message : 8 Mio.

## Enveloppe

| Offset (base 0) | Taille | Signification |
|---:|---:|---|
| 0 | 2 | ASCII LD |
| 2 | 1 | Version 9 |
| 3 | 1 | Type de message |
| 4 | 4 | Longueur du corps |
| 8 | N | Corps |

Types (ordinals conservés de v7 et extension v8) : 0 Hello, 1 Accepted, 2 Frame, 3 Input, 4 ResetInput, 5 Heartbeat, 6 ClipboardRead, 7 ClipboardWrite, 8 ClipboardReply, 9 FrameAck, 10 Close, 11 Delta, 12 Cursor, 13 TextRequest, 14 TextReceipt, 15 FrameNack, 16 VideoFragment, 17 VideoProgress, 18 DesktopEpoch, 19 DisplayLayout, 20 ControlRequest, 21 ControlState, 22 ShortcutRequest, 23 ShortcutReceipt.

Hello : codec (1), droits demandés (1), token (32 à 256 octets côté client ; serveur vérifie l'authentificateur). Accepted : codec (1), droits accordés (1). Droits : bit 0 vue, bit 1 clavier, bit 2 souris, bit 3 lecture presse-papiers, bit 4 écriture presse-papiers. Dans Hello, le bit 7 indique un démarrage sans contrôle ; les bits 5 et 6 sont réservés et rejetés. Dans Accepted, les bits 5 à 7 restent réservés et rejetés. Le codec est fixé côté serveur et doit être accepté par le client. Heartbeat, ResetInput et ClipboardRead : corps vide. ClipboardWrite : UTF-8 valide, maximum 64 Kio. ClipboardReply : statut sur 1 octet puis texte éventuel. FrameAck : séquence sur 8 octets, doit correspondre à l'image attendue. Depuis 0.3.1, en mode de présentation différée, il confirme le décodage et la conservation du snapshot complet par le client, pas le rendu effectif à l'écran. Le format et la séquence restent identiques.

Input : 22 octets, séquence de la dernière image acquittée (u64), puis kind u8, down u8, code u32, X u16, Y u16, wheel i32. Coordonnées normalisées sur 0..65535. Les événements sont validés par `lazdesk.input`. Les codes clavier logiques sont encore proches de Win32/LCL, pas un standard physique multiplateforme final. Le serveur exige une session autorisée et une image récemment acquittée. Le client utilise les dimensions de l'image affichée pour convertir ses coordonnées. Le type `ikText` (4) transporte dans `code` un scalaire Unicode, avec `down=false` et `wheel=0`, et non les octets UTF-8 bruts. En v3 le viewer utilise TextRequest pour le texte composé localement. Après un ACK trop ancien, les entrées sont libérées et suspendues jusqu’au prochain ACK valide ; les autres délais de fermeture restent applicables. Le format Input est inchangé.

## Extensions v3

TextRequest (13) : séquence vidéo acquittée u64, identifiant de requête u64 (commence à 1, croissant de 1), puis texte UTF-8 valide de 1 à 64 scalaires. TextReceipt (14) : identifiant u64, nombre demandé u8, nombre injecté u8, statut u8 (ordinal TLdStatus). Un échec peut être partiel ; ne jamais rejouer automatiquement le texte. Seule la dernière requête identique peut être répétée sans réinjection. FrameNack (15) : séquence u64 du lot vidéo en attente ; la référence du client est invalidée et la prochaine image doit être complète. Les rejets répétés ferment la session. Les lecteurs de presse-papiers peuvent attendre une réponse jusqu'à la limite de transaction (2 s).

## Frame sérialisée (aussi utilisée en enregistrement)

| Offset | Taille | Signification |
|---:|---:|---|
| 0 | 1 | Codec : RAW=0, RLE=1, JPEG=2, H264=3 |
| 1 | 1 | Format : RGB24=0, BGR24=1, BGRX32=2, BGRA32=3 |
| 2 | 1 | Keyframe booléen |
| 3 | 4 | Largeur |
| 7 | 4 | Hauteur |
| 11 | 4 | Stride |
| 15 | 8 | Séquence |
| 23 | 8 | Horodatage monotone (ms) |
| 31 | 4 | Taille des données |
| 35 | N | Données encodées |

La sérialisation n'impose aucun transport. Les blocs vidéo de la session sont indépendants et de séquence croissante ; les deltas dépendent de leur base acquittée. RAW reproduit les octets, RLE encode des répétitions d’octets (voir l'implémentation pour le détail), JPEG utilise TurboJPEG ou le codec logiciel FCL, avec les mêmes octets JPEG standard ; H264 utilise son bridge natif. Le H264 existant est configuré pour des IDR indépendantes ; le contrat n'est pas encore suffisant pour un codec inter-frame à réordonnancement. Les bornes du format fichier diffèrent des bornes réseau.

## Delta (type 11)

Corps : séquence de base u64, nouvelle séquence u64, temps monotone u64, nombre de régions u32. Pour chaque région : X, Y, largeur, hauteur et longueur du bloc encodé (cinq u32), puis une Frame sérialisée (en-tête de 35 octets + données). Maximum 128 régions, limite globale de 8 Mio pour le message complet. Chaque bloc est indépendant, de même codec que la session (RAW/RLE/JPEG), de mêmes séquence et temps que le delta. H264 est exclu des deltas. Toutes les régions sont validées; le chemin de décodage direct vers une surface privée invalide la base entière si un patch échoue. Aucun résultat partiel ne doit être publié. Le client rejette une base incorrecte ou une région hors écran ; l'ACK contient la nouvelle séquence. Le serveur ne propose un delta que si la dernière séquence acquittée correspond exactement à sa base. En mode cache versionné, il rassemble les tuiles dont la version est strictement supérieure à la base de ce client, en réécrivant la séquence et le temps du bloc avec ceux de la nouvelle mise à jour ; les octets encodés sont réutilisés. Une base antérieure à la génération du cache, un NACK ou un delta trop grand imposent une image complète. Le mode cache effectue également un rafraîchissement complet lorsque la dernière image acquittée date d'au moins 1,5 s et qu'aucune région n'a changé pour ce client ; le mode historique conserve le rafraîchissement périodique à 2 s. Le nombre de régions et les dimensions restent bornés.

## Fragmentation vidéo (v4)

Une Frame ou un Delta dont le corps dépasse 512 Kio, ou ne tient pas dans un message du transport, est envoyé par fragments. `VideoFragment` (16) :

| Offset (base 0) | Taille | Signification |
|---:|---:|---|
| 0 | 1 | Type logique : Frame=2 ou Delta=11 |
| 1 | 8 | Séquence vidéo |
| 9 | 4 | Taille totale du corps logique |
| 13 | 4 | Offset du fragment dans ce corps |
| 17 | N | Octets du fragment (1 à 524 288) |

`VideoProgress` (17) : séquence u64, prochain offset attendu u32. Chaque fragment reçoit un crédit individuel après copie dans le buffer. Le serveur n'avance l'offset envoyé qu'après acceptation du transport ; il autorise trois fragments non acquittés au maximum, avec une taille adaptée au transport. Un crédit dupliqué, anticipé ou hors séquence est invalide. Les fragments doivent arriver dans l'ordre, avec des offsets contigus et les mêmes métadonnées. Le réassembleur conserve un seul corps borné (Frame : 128 Mio + 35 octets ; Delta : 8 Mio - 8 octets). Les données ne sont jamais remises au décodeur avant réassemblage intégral et vérification de la séquence logique ; la validation habituelle du média reste obligatoire. Le serveur exige tous les crédits avant FrameAck ou FrameNack. Les crédits prolongent le délai d'acquittement pendant le transfert ; une absence de progrès de 10 s entraîne une fermeture, ainsi qu'une absence de fragment de 10 s côté client si un assemblage est en cours. Les messages de contrôle peuvent être traités entre les fragments. Une seule mise à jour vidéo logique reste en vol, afin de garder une base et un ACK de reconstruction non ambigus. Ce n'est pas une fenêtre de trois images. Aucun changement aux blocs de l'enregistrement.

## Époque du bureau (v5)

`DesktopEpoch` (18) est un message serveur vers client, corps de 8 octets (u64 little-endian), indiquant la première séquence vidéo autorisée dans la nouvelle référence. Cette valeur est strictement croissante pour une session et supérieure à toute séquence vidéo logique déjà reçue. Le serveur invalide les ACK utilisés pour les entrées, libère les touches et boutons et annule les lectures de presse-papiers en attente. En v9, les fragments non encore acceptés du transport sont annulés ; le client abandonne son assemblage partiel à la réception de DesktopEpoch. Les crédits tardifs des séquences annulées sont ignorés. Une image entièrement envoyée doit toujours terminer son acquittement sans restaurer la référence ni le contrôle. Le client écarte les images obsolètes et réinitialise la base et la file de présentation. Le premier lot accepté pour la nouvelle époque doit être une image complète ; un delta sans base est rejeté. Les entrées restent suspendues jusqu'à un ACK de cette époque et, côté client avec présentation différée, jusqu'à la présentation de l'image. Le curseur et le presse-papiers sont suspendus pendant la resynchronisation. Les séquences vidéo globales ne sont jamais remises à zéro. Un refus du garde ferme toujours le partage. Le format JPEG et celui des enregistrements restent inchangés.

## Cursor (type 12)

Corps : drapeaux u8 (bit 0 position connue, bit 1 visible, bit 2 visibilité connue), X/Y normalisés u32, largeur/hauteur et point chaud X/Y u32, révision de forme u32, puis pixels BGRA prémultipliés, 4 octets/pixel. En-tête : 29 octets. Dimensions maximales 256 × 256, point chaud dans la forme. Curseur invisible : dimensions, point chaud et pixels vides. Le curseur ne change ni la séquence vidéo ni les ACK. La version actuelle transmet la forme avec la position lorsqu'elle change, sans messages distincts de cache de formes. Le renderer compose le curseur sans modifier l'image de référence. Si le backend inclut déjà le curseur dans l'image, le canal séparé le masque.

## Enregistrement

Le conteneur est indépendant du protocole réseau. Depuis 0.3.5, le writer
produit `LDREC002` (blocs typés et horodatés) ; le reader accepte aussi
`LDREC001`. Voir [RECORDING.md](RECORDING.md) pour l'enveloppe, la table des
types, le chiffrement, la navigation et la compatibilité. Les sérialisations
Input, TextReceipt et DisplayLayout sont partagées via `lazdesk.serialization` ;
les wrappers historiques dans `lazdesk.protocol` conservent les mêmes octets.

## Topologie des écrans (v6)

`DisplayLayout` (19) est envoyé après Accepted et avant la première image
complète d'une époque. Après `DesktopEpoch`, l'ancienne topologie est invalidée
et le serveur fournit la nouvelle topologie avant la première image complète.
Le corps commence par un u64 (première séquence valide pour cette description),
suivi du bloc sérialisé par `PackDisplayLayout`. Tous les offsets suivants sont
relatifs à ce bloc (après les huit octets de séquence).

| Offset | Taille | Champ |
|---:|---:|---|
| 0 | 4 | Largeur en pixels de la surface transmise |
| 4 | 4 | Hauteur en pixels de la surface transmise |
| 8 | 4 | Origine X du bureau autorisé (i32) |
| 12 | 4 | Origine Y du bureau autorisé (i32) |
| 16 | 4 | Largeur logique du bureau (positive) |
| 20 | 4 | Hauteur logique du bureau (positive) |
| 24 | 1 | Nombre d'écrans, 0..64 |
| 25 | variable | Descriptions d'écrans |

Chaque description comprend un identifiant u64, le rectangle logique X/Y/W/H
(4 x i32, tailles positives), les dimensions natives en pixels (2 x u32),
la longueur du nom (u8, 1..128) et les octets du nom. Les identifiants sont
uniques dans la topologie. Le maximum du bloc est 10329 octets ; les octets
surnuméraires, rectangles hors du bureau autorisé et noms contenant des
caractères de contrôle sont refusés. Une liste vide décrit une surface opaque.
Les dimensions de chaque Frame doivent correspondre à la topologie. Les
coordonnées souris restent normalisées sur la surface entière (0..65535),
non sur l'écran localement sélectionné. Les sélections et fenêtres détachées
ne nécessitent aucun message supplémentaire. Une session bas niveau sans
description de topologie reste utilisable comme une surface opaque.

## Contrôle dynamique (v7)

`ControlRequest` (20), client vers serveur : un octet 0 (relâcher) ou 1
(activer). `ControlState` (21), serveur vers client : un octet 0 ou 1, état
accordé après traitement. Un seul échange peut être en attente par client.
Une requête invalide ferme la session. Une requête valide refusée ne ferme pas
la session. La permission effective issue d'Accepted n'est jamais élargie.
Le bit 7 de Hello permet de demander les droits tout en démarrant sans les
exercer. En mode exclusif, un client qui demande immédiatement le contrôle
alors qu'il est occupé conserve le comportement historique : aucun droit
clavier/souris dans Accepted. Un client initialement sans contrôle, mais
possédant les permissions, peut le demander lorsque la place se libère.
Le mode partagé est un choix de politique du serveur, pas une permission
supplémentaire demandée par le client. Les entrées restent interdites pendant
la resynchronisation du bureau ou sans référence vidéo fraîche. La demande
reste mémorisée pendant une époque du même bureau ; un refus du garde ferme
la session. Les droits presse-papiers demeurent indépendants du contrôle.

Le pixel de curseur BGRA `(255,255,255,0)` est réservé à l'inversion XOR du
fond (inverser les trois canaux couleur, préserver alpha/padding). Les autres
pixels conservent leurs sémantiques prémultipliées. Ce marqueur ne change pas
la taille du bloc. Un ancien lecteur LDREC peut l'interpréter comme transparent.

## Raccourcis groupés (v8)

`ShortcutRequest` (22) : séquence vidéo u64, identifiant indépendant u64 (1, 2, ...), puis 1 à 8 codes VK distincts u8 (1..255). Appuis dans l'ordre et relâchements dans l'ordre inverse, sans entrelacement de commandes serveur. Le contrôle doit être actif et frais ; toutes les entrées logiques doivent être relâchées (y compris les autres contrôleurs). Le budget d'entrée compte les appuis et relâchements. `ShortcutReceipt` (23), 11 octets : ID u64, demandé u8, appliqué u8, statut u8. Demande = deux fois le nombre de touches ; `lsOk` seulement si tout est appliqué. Un échec partiel ne doit jamais être rejoué automatiquement. La dernière demande identique peut être répétée sans réinjection. Maximum 16 receipts en attente côté client. Le groupe n'est pas atomique au niveau OS. LDREC002 conserve les entrées individuelles et un marqueur de résultat.

## Evolution capture mutualisee

Les changements à chaud et la pause/reprise utilisent DesktopEpoch en v9. Les fragments non encore acceptés sont annulés ; les octets déjà remis au transport restent irrévocables. La renégociation du codec reste à traiter.
