# Architecture et contrats

## Dépendances

```
 Applications de reference et applications hotes
       |                         |
 Session client/serveur          Pipeline / recording
       |                         |
 Protocol / security             Capture -> Processing -> Codec -> Sinks
       |                         |                         |
 Transport                    Desktop / Display           Renderer
       |                         |                         |
 Memory / WSS / OpenDirect      Adaptateurs natifs         LCL / PPM
       \_________________________|_________________________/
                    core : types, limites, statuts
```

Les flèches représentent l'utilisation des contrats et pas des dépendances circulaires. Les unités `runtime` et `full` sont des agrégateurs. Les implémentations sont enregistrées explicitement par initialisation d'unité ; les registres de capture et de codec sont à configurer au démarrage, pas concurremment avec leur utilisation. Les services d'orchestration n'ont pas à être utilisés pour travailler sur un seul niveau.

| Groupe | Contrats / unités | Rôle |
|---|---|---|
| Données | core | Frame, format, rectangles, capacités, statuts, permissions |
| Source | capture, desktop, cursor | Capture, contexte natif partagé, écrans et curseur |
| Traitement | processing, compositor, surface.pool, delta, tiles | Conversion, crop, resize, dommages par tuiles, recomposition |
| Compression | codec | Encodeur/décodeur et interface optionnelle de régions, RAW/RLE et adaptateurs JPEG/H.264 |
| Exécution | pipeline, worker, capture.worker, video.worker, presentation, flow | Chaîne synchrone, branches, boîte dernière image, worker séparé |
| Sorties | renderer.ppm, renderer.lcl, renderer.windows | Image PPM, composant visuel LCL |
| Interaction | input, clipboard | Événements validés, injection, presse-papiers UTF-8 |
| Transport | transport, transport.memory | Messages ordonnés fiables, boîtes bornées, état et garantie de sécurité |
| Réseau | transport.websocket, transport.direct, tunnel.websocket, tunnel.relay | WSS mORMot2 et OpenDirect authentifié, rendez-vous SOA et relais |
| Format | serialization, protocol, video.fragments | Encoded frame indépendant du réseau, enveloppe versionnée |
| Sécurité | security, security.mormot | Authentification, politique, protection de données AES-GCM |
| Session | session | Session client/serveur, autorisations, acquittement, partage de source |
| Persistance | recording | Blocs LDREC002 horodatés, images/deltas, curseur et événements, index et lecture, protection optionnelle |

## Paquets

`LazDeskCore` regroupe les contrats et fondations portables. `LazDeskEngine` regroupe notamment les sessions, l'enregistrement, les pipelines, les workers et le scheduler. `LazDeskSDK` expose Sharing, Viewer et Settings. Les adaptateurs historiques intégrés dans `src/platform/` restent accessibles via le package `LazDeskCompat`. Les adaptateurs natifs, codecs, réseau et LCL sont optionnels. `LazDeskRuntime` et `LazDeskFull` sont des agrégateurs. Les noms d'unités restent identiques, les chemins sont désormais groupés par responsabilité. Les paquets n'enregistrent pas de composants design-time. La façade orchestre les demandes de capture, les previews, les connexions propriétaires et un enregistrement indépendant. Les commandes Step/Poll restent sur le thread propriétaire. Voir `docs/REFACTOR-STATUS.md` pour les limites de cette étape.

## Données, durée de vie et threads

`TLdFrame` et `TLdEncoded` sont des records contenant des chaînes binaires référence-comptées, et non des objets graphiques ou messages WebSocket. L'image publiée est immuable : aucune écriture par pointeur partagé ; faire `UniqueString` ou produire un nouveau buffer avant de modifier. Les buffers v1 sont CPU, contigus, top-down, RGB24/BGR24/BGRX32/BGRA32. La stride doit être exacte ; pas de GPU ou de plan NV12 natif. Limite de 16 777 216 pixels (64 Mio en 32 bits). Les messages réseau restent limités à 8 Mio, mais la fragmentation v4 permet des corps Frame de 128 Mio + 35 octets au maximum (limite de pixels inchangée). Le cache conserve au plus 128 Mio de données encodées, hors copies/snapshots transitoires.

Les interfaces sont référence-comptées via `TInterfacedObject`. Les objets actifs `TLdPipeline`, `TLdRemoteServer`, `TLdRemoteClient`, workers et composants LCL appartiennent à leur créateur : arrêt et `Free` explicites. Éviter les références circulaires. Une capture native et son contexte doivent être fermés sur le thread propriétaire, après arrêt des traitements et libération des entrées. Les ressources GDI/DXGI et les caches Windows du curseur sont désormais détenus par des instances. Les backends Linux/macOS conservent un bail exclusif ; le contexte physique reste unique ; le contrôle est exclusif par défaut et peut être partagé via l’arbitre portable. La capture synthétique et les sessions logiques sont multi-instance. Les workers génériques de capture peuvent construire leurs dépendances sur leur thread via une factory. Les workers vidéo utilisent exclusivement les codecs qui leur sont confiés ; les workers JPEG auxiliaires créent et détruisent leur propre handle TurboJPEG. Les callbacks mORMot alimentent des boîtes bornées, sans décodage ni accès LCL. Le polling de session et le rendu de référence ont lieu sur le thread propriétaire ; le viewer effectue aussi la connexion de manière synchrone.

## Chaînes indépendantes

- `ILdCapture.Next` → `ILdFrameSink.Consume` : local sans codec ni transport.
- Capture → `TLdPipeline` avec transformations → encodeur → `ILdEncodedSink` : enregistrement local.
- Une capture → plusieurs sorties locales ; une sortie encodée peut être partagée.
- `ILdRecordingReader` → `CreateRecordingCapture` → pipeline : lecture sans réseau.
- `CreateNativeDesktop(Options, False)` → `CreateNativeInput(Desktop)` : contexte d'injection sans acquisition d'image (selon contraintes OS).
- Session → transport mémoire : même protocole que le transport réseau ; test sans socket. Un transport de production doit garantir un canal authentifié et protégé, pas simplement déclarer sa propriété de sécurité.

## Sécurité et contrôle de flux

Le mode réseau de référence exige TLS vérifié côté client, sauf le mode explicite de test en clair (`UseTLS=False` et `AllowUnprotected=True`), autorisé sur les mêmes adresses réseau depuis 0.2.7 ; OpenDirect est accepté seulement après ouverture authentifiée et chiffrée attestée par l'application hôte. Le transport mémoire est destiné au même processus. Authentification par token, intersection des droits avec une politique injectable, un contrôleur actif, limitation des entrées, libération des touches et boutons lors d'une fermeture/perte de focus, refus du contrôle avant acquittement d'une image ou après acquittement trop ancien (3 s). Depuis 0.2.8, ce dernier cas suspend les entrées et libère les touches, sans fermer la vidéo pour ce seul motif ; un nouvel ACK valide permet de reprendre le contrôle. Les réponses de contrôle sont conservées dans une file bornée lors d’une indisponibilité temporaire de l’envoi. L'opérateur local doit confirmer le partage dans le serveur console. Une session n'est pas une sandbox : l'hôte reste responsable de la politique, du choix du bureau, des permissions natives, de la gestion des secrets et de la révocation. Aucun mécanisme de contournement des protections du système n'est prévu.

Le serveur capture une seule fois par cycle lorsqu'au moins un client est prêt. Les blocs encodés (image complète ou régions) sont mutualisés entre les clients compatibles. Une mise à jour logique non acquittée à la fois ; le cache optionnel de tuiles versionnées prépare un delta spécifique à la base du client, même s’il a manqué plusieurs mises à jour. Un client sans base valide reçoit une image complète. Les fragments utilisent une fenêtre de trois crédits. Le curseur constitue un flux séparé. `lazdesk.delta` ne connaît ni transport ni session. `lazdesk.flow` contient une politique indépendante de régulation, activable via `EnableAdaptive` ; elle réduit la cadence et éventuellement la qualité JPEG lorsque la majorité des opportunités d'une fenêtre temporelle sont saturées globalement, puis remonte progressivement. Un seul client lent ne suffit pas à la déclencher tant qu'un autre reçoit correctement les images. Il ne s'agit pas d'une estimation du débit TCP ni de plusieurs profils indépendants. `Stats` fournit les compteurs cumulés par session serveur (publications logiques acceptées ou programmées, pas octets confirmés sur le fil).

`ILdDesktopGuard` est injectable ; les sources natives l'exposent et le serveur le consulte avant acceptation, lecture des messages et publication. Verrouillage, session non interactive, perte du contexte natif ou changement d'identité de la topologie détecté arrêtent le partage de façon irréversible pour cette instance. Une modification de géométrie du même contexte peut, depuis 0.3.2, provoquer une nouvelle époque vidéo plutôt qu'une fermeture. Sous Windows, identification de la console physique via `WTSGetActiveConsoleSessionId` (sans RPC WTS), ou vérification WTSActive pour les autres sessions, et contrôles du bureau interactif dans les deux cas ; sous Linux, logind et session Wayland si applicable. Pour X11, le garde 0.2.3 utilise la session PID ou, en son absence, une correspondance unique UID + DISPLAY réel, avec XDG_SESSION_ID comme indice validé. La session et son timestamp de création restent fixés pendant le partage. Le statut non vérifiable est refusé par défaut. Sous macOS le probe existant ne garantit pas le verrouillage ; cette plateforme n'est donc pas validée pour un partage distant. La vérification est périodique (cache 100 ms et topologie 250 ms) et ne garantit pas une réaction atomique à un changement système. La libération des entrées est tentée sans injecter dans un bureau différent ou verrouillé. Une réduction des permissions ferme la session concernée. L'hôte doit fournir son propre contrôle pour les sources personnalisées et ne pas supprimer le garde d'une capture native.

Depuis 0.2.4, `TLdCaptureOptions.DisableSessionGuard` (par défaut `False`, surcharge explicite réservée à Linux) permet de ne pas initialiser ni interroger logind pour les tests supervisés. Le garde natif reste assigné et vérifie le cycle de vie, la génération X11, la topologie et la disponibilité du portail Wayland. L'identité logind, le verrouillage et l'activité ne sont plus vérifiés : il ne faut pas interpréter `lsOk` comme une preuve d'identité de session. L'application hôte assume la révocation et doit informer l'opérateur. L'exemple serveur expose `--no-session-guard` avec un avertissement avant `SHARE` ; le choix explicite du mode de transport, les permissions et le consentement restent requis. Cette option ne modifie pas les contrôles Windows et macOS.

Depuis 0.2.5, l'exemple serveur transmet le même choix explicite `AllowUnverified` à `DesktopAccessAllowed` pendant le rendez-vous OpenDirect et à `TLdRemoteServer.SetDesktopGuard(Guard, AllowUnverified)` pour le partage, quel que soit le transport. L'option `--allow-unverified-session` tolère `lsUnsupported`, mais pas `lsDenied`, `lsClosed` ou toute autre erreur. La politique de transport et les permissions restent indépendantes. Depuis 0.2.7, il n’y a plus de restriction de droits liée à la combinaison de cette option et du mode WebSocket non chiffré. Le garde natif continue ses vérifications et révoque si une session précédemment vérifiée devient non vérifiable. Une connexion X11 non identifiable ou remplacée reste un refus natif, pas une absence de métadonnées logind. Si la vérification initiale est impossible, l'hôte assume le risque de ne pas détecter un verrouillage ou une déconnexion et doit assurer la révocation. L'option n'implique pas une garantie de sécurité supplémentaire.

## Extension

Implémenter les interfaces du domaine concerné et les injecter dans le pipeline ou la session. Les nouvelles sources et implémentations de codec peuvent utiliser les registres actuels (les identifiants des codecs sont encore une énumération figée v1). Un transport remplaçable doit respecter les tailles, états, ordre et fiabilité du contrat. Une implémentation alternative de politique, d'authentification ou de sink ne nécessite pas de modifier la capture. Le protocole v4 transporte les deltas et le curseur ; l’audio et la négociation dynamique des codecs restent à concevoir.

## Relais OpenDirect (0.2.2)

`TLdWebSocketTunnel` possède le client REST WebSocket, les références de services SOA et la référence forte au callback `TTunnelLocal`. Il restitue un `ILdTransport` à l'application. L'hôte ferme la session LazDesk avant de libérer le wrapper. `TTunnelRelay` est isolé dans `lazdesk.tunnel.relay`, sans capture, codec, renderer ou logique de session LazDesk. Les deux extrémités n'ouvrent aucun listener : `OpenDirect` connecte les messages en mémoire. Le relais de référence sert un groupe de confiance ; l'identité de production et les ACL par appareil restent à concevoir. Voir [TUNNEL.md](TUNNEL.md).


## Présentation et captures autonomes (0.3.1)

Le worker de décodage conserve un compositor à surface canonique privée entre deltas lorsqu'ils s'appuient sur le snapshot exact qu'il a publié. `CreatePooledCompositor` et `TLdSurfacePool` utilisent deux slots référence-comptés : un slot n'est modifié que si le pool en est l'unique propriétaire (`StringRefCount=1`). Les zones sales sont mémorisées par lignes. Si les deux slots sont retenus par des consommateurs, une copie privée permet de continuer sans les écraser. Les images complètes réinitialisent cette chaîne ; les limites des buffers et du protocole ne changent pas. Les statistiques du pool comptent les allocations, réutilisations, copies privées et octets copiés, pas toutes les allocations de l'application.

Le renderer LCL implémente `ILdFrameUpdateSink`. Chaque notification inclut une image complète immuable, la séquence de base et les rectangles modifiés. Si le renderer ne possède pas la base attendue, il importe une image complète. Sous Windows, une DIB top-down persistante reçoit directement les lignes modifiées (copie directe pour BGRX/BGRA, conversion 24 vers 32 bits sinon). Sur les autres widgetsets, import `TRawImage` 32 bits et copie de rectangles dans un bitmap persistant ; le chemin TLazIntfImage reste en secours. L'invalidation est bornée aux rectangles modifiés, avec une marge de deux pixels pour la mise à l'échelle, et aux anciennes/nouvelles positions du curseur. Le widgetset peut choisir de repeindre une zone plus grande. `LAZDESK_RAW_IMAGE=0` dans l'environnement du viewer rétablit l'import LCL pixel par pixel pour comparaison ou dépannage.

Le viewer appelle `EnableDeferredPresentation` et utilise une cadence de présentation nominale de 33 ms. En mode différé, FrameAck confirme le décodage et la remise d'un snapshot immuable à la file de présentation, non la peinture effective. Une seule image complète en attente ; les deltas successifs sont coalescés (jusqu'à 128 régions), puis rafraîchissement complet en cas de rupture de base. Les entrées sont refusées tant que la première image n'a pas été présentée. Les ACK et l'affichage restent pilotés par deux timers sur le même thread LCL : cela ne supprime pas tous les blocages de GUI. `LAZDESK_DEFER_PRESENTATION=0` conserve la livraison synchrone d'origine. Pour un hôte non graphique, l'API reste optionnelle :

```pascal
Client.EnableDeferredPresentation; // avant le premier Poll
// Boucle de session : Client.Poll
// Sur le thread propriétaire du renderer, à sa cadence :
Client.PresentPending;
```

`CreateThreadedCapture(Options)` dans `lazdesk.capture.worker` crée, utilise et ferme sa source sur le même worker. `Next` côté propriétaire retourne `lsAgain` pendant le travail ; aucune accumulation d'images. Le serveur propose `--backend=synthetic --async-capture` ; le garde, le curseur et les entrées natifs restent sur leur contexte propriétaire. L'aperçu local synthétique utilise aussi ce worker. L'API autonome suppose une factory compatible avec un thread dédié, et ne fournit pas de proxy de garde/curseur/entrées. Ne pas utiliser pour déplacer à l'aveugle les backends natifs d'une session distante. Les appels natifs non annulables peuvent encore retarder la fermeture ; l'initialisation attend la factory. Le moteur serveur ne recouvre pas encore capture et encodage.

Dans la version 0.3.1, le protocole était encore v4 (`lazdesk-4`) et le format LDREC001 reste inchangé. Les options de sécurité et de transport sont conservées. Reconstruire les paquets et les applications dans Lazarus ; pas de nouveau bridge Linux. Voir la recette dans `docs/VALIDATION.md`.


## Révisions du contexte et codecs logiciels (0.3.2)

`ILdDesktopRevision` est un contrat optionnel, indépendant du réseau : le garde expose une révision monotone du même contexte autorisé. Une révision n'autorise jamais un nouveau bureau. Le serveur distingue la révocation (terminale), la nouvelle référence géométrique et l'indisponibilité temporaire (`lsAgain`). Il invalide les travaux vidéo en cours, force une image complète, suspend les entrées et conserve une époque vidéo monotone. Les backends natifs Windows et X11 actualisent leur géométrie uniquement si la cible et l'ensemble des identités d'écrans restent identiques. Les autres transitions restent conservatrices. La capture native distante n'est pas déplacée vers un autre thread ; les handles demeurent sur leur propriétaire.

`TLdJpegBackend` sélectionne l'implémentation de `ILdEncoder` sans modifier le codec sérialisé. L'implémentation Pascal FCL écrit des JPEG standard, et le pool de régions partage le frame source en lecture seule. Chaque travail logiciel utilise une image et un writer privés. `ILdJpegEncoderInfo` fournit le nom de l'implémentation réellement choisie. FCL est une dépendance de compilation du paquet codecs, pas du cœur portable.

## Topologie et vues multiples (0.3.3)

`TLdDisplayLayout` sépare les rectangles logiques signés du bureau autorisé
et les dimensions en pixels du flux. `ILdCaptureLayout` est facultative et
appelée sur le thread propriétaire de la capture. `DisplayArea` projette
les rectangles par leurs bords, pour conserver des frontières communes.
Le moteur de session sérialise la topologie et l'associe à l'époque vidéo ;
un changement de disposition à taille identique invalide aussi les références.
`TLdRemoteClient.DisplayLayout` ne fournit une description active qu'après
réception et, en mode différé, présentation d'une image cohérente.

`TLdView.SetSource` crée une vue secondaire qui lit la surface graphique de
la vue propriétaire, sans décodeur ni bitmap complet supplémentaire.
`SetViewport` et `SetViewports` sélectionnent les régions visibles ; `MapPoint`
transforme les coordonnées de la vue vers le bureau capturé entier. Toutes
les opérations graphiques restent sur le thread LCL. Les vues secondaires
doivent être détruites ou désolidarisées avant leur source. La gestion des
fenêtres reste dans l'application de référence, en attendant le viewer
embarqué P2. Pas de négociation de nouveaux écrans ou de flux par écran.

## Contrôle partagé (0.3.9)

`lazdesk.input.shared` contient un arbitre propriétaire-thread indépendant du
transport. `TLdRemoteServer.EnableSharedControl` crée un injecteur logique
par pair ; les références agrégées de touches et boutons déterminent les
transitions physiques. Les auto-répétitions restent permises pour leur
propriétaire. Les mouvements utilisent le même pointeur physique. Une erreur
native invalide tous les états logiques, tente une libération globale et
bloque les nouvelles injections jusqu'à la récupération native disponible.
Le mode exclusif est conservé par défaut. Les permissions, l'intention et la
fraîcheur de l'image sont distinctes. Les ressources et l'arbitre restent sur
le thread propriétaire ; aucune gestion de concurrence native n'est ajoutée.

## Compléments 0.4.1

- `desktop.worker` (Core) : factory, garde, capture, curseur, input et clipboard sur un thread propriétaire ; RPC synchrones possibles, snapshots et révision contrôlés. `platform.native` propose la factory Windows/X11. Le worker autonome `capture.worker` reste distinct.
- `recording.session` : observateur synchrone ou worker FIFO borné, détachement en cours de session, file instrumentée, writer exclusif, erreurs bloquant la finalisation. `ILdRecordingFinishAt` préserve la durée relative.
- Protocole v8 : `ShortcutRequest` / `ShortcutReceipt`, séquences indépendantes, entrée groupée validée par l'arbitre. Pas d'atomicité OS ; aucun changement LDREC002.

## Evolution capture mutualisee

La capture mutualisee expose `TLdCaptureSample`, `ILdCaptureFeed` et `ILdCaptureSelection`. Les lecteurs sont independants et le serveur observe la revision de partage en plus de celle du bureau natif. Voir [guide](../developer-docs/guides/shared-capture.md).
