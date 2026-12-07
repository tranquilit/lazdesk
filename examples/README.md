# Exemples LazDesk — Lazarus / Free Pascal

Vingt-huit projets autonomes, du traitement local à la prise en main. Chaque projet
possède son fichier `.lpi` et son programme `.lpr`. Le code est volontairement
explicite, avec les étapes de création, composition, utilisation et libération
visibles. Les projets graphiques construisent leurs contrôles en Pascal : aucun
fichier `.lfm` ni composant installé dans la palette n'est nécessaire.

Ces exemples ne remplacent pas les tests de régression de `tests/`. Ils ne sont
pas des applications de production. La plupart des sources sont synthétiques par défaut ; `session_capture`
ouvre au contraire le vrai bureau. Les exemples natifs doivent être lancés
par l'utilisateur dans sa session graphique.
Aucun exemple n'injecte réellement des événements clavier ou souris. Pour la
prise en main réelle, utiliser les applications de référence du répertoire
`applications/`, avec consentement de partage et permissions explicites.

## Préparation dans l'IDE

1. Décompresser LazDesk dans un répertoire propre, hors des versions précédentes.
2. Dans Lazarus, ouvrir les paquets `.lpk` nécessaires via **Paquet > Ouvrir un
   fichier de paquet (.lpk)** et compiler. Pour un exemple Core, commencer par
   `packages/LazDeskCore.lpk`. Pour les exemples de sessions, ajouter
   `LazDeskEngine.lpk` et `LazDeskSDK.lpk`. Ajouter `LazDeskCompat.lpk` avant
   `LazDeskNative.lpk` ou `LazDeskCodecs.lpk`. Pour le réseau, ouvrir et compiler
   `mormot2.lpk` (archive mORMot2 fournie, `packages/lazarus/mormot2.lpk`) avant
   `LazDeskNetwork.lpk`. Pour les exemples graphiques, compiler `LazDeskLCL.lpk`
   avec le widgetset LCL de l'IDE. Ces paquets sont d'exécution uniquement : pas
   besoin d'utiliser « Installer » ni de reconstruire l'IDE.
3. Ouvrir le fichier `.lpi` de l'exemple (Projet > Ouvrir un projet), pas
   seulement le `.lpr`. Les dépendances sont déjà déclarées dans chaque `.lpi`.
4. Pour les paramètres indiqués ci-dessous : **Exécuter > Paramètres d'exécution**
   (Run Parameters). Fixer le répertoire de travail sur le dossier `examples/`
   ou un dossier de sortie distinct et inscriptible. Les chemins relatifs et les
   fichiers générés sont relatifs à ce répertoire. Pour les exemples console,
   utiliser un terminal ou le support console de l'IDE pour lire la sortie.
5. Compiler puis exécuter (F9). Sur Windows, le projet console doit conserver
   son sous-système console ; sur Linux, lancer les projets LCL dans une session
   graphique. En cas de mélange d'anciennes unités, reconstruire les paquets et
   supprimer les `.ppu`/`.o` générés dans les anciens chemins de recherche.

Les `.lpi` n'ont pas de chemin absolu vers une installation mORMot2. Ils ont
chacun un répertoire de sortie `lib/<projet>/$(TargetCPU)-$(TargetOS)`, pour
éviter que les unités compilées des différents projets ne se mélangent.

## Parcours SDK recommandé (0.7.0-dev)

- `sdk_host.lpi` : application LCL intégrée, capture synthétique par défaut, preview, choix de moniteur, réglages FPS/qualité, liste des pairs, annulation d’invitation, pause/reprise et enregistrement local. Pour OpenDirect : `sdk_host synthetic-dual relay-host relay-port`, fournir `LAZDESK_DEMO_TOKEN` (32–256 octets), `LAZDESK_RELAY_SECRET` et `LAZDESK_TUNNEL_SECRET`, ainsi que les certificats facultatifs. Les secrets ne sont pas affichés. Transmettre l'identifiant de session et les éléments d'authentification au client par un canal de confiance. Pour une capture physique, choisir explicitement un backend et confirmer le consentement local. Utiliser `remote_snapshot` ou `LazDeskClient` pour la réception. Le fichier d'enregistrement et son fichier `.part` doivent être neufs.
- `synthetic_share` / `remote_snapshot` : connexion SDK console, y compris les admissions asynchrones et les certificats OpenDirect.
- `shared_preview` : deux `TLdViewer` en mémoire, sélection indépendante et configuration à chaud.
- `server_gui` reste un exemple avancé d'assemblage bas niveau.

Voir le [guide SDK](../developer-docs/guides/sdk.md) pour les contrats complets.

## Nouveaux exemples avancés

- `sdk_lab.lpi` : laboratoire graphique autonome, trois vues (preview et deux viewers), transports mémoire, paramètres à chaud, pause/reprise, enregistrement et statistiques. Aucun socket ni capture réelle.
- `sdk_admissions.lpi` : implémentation d’un rendez-vous applicatif `ILdConnectionAttempt`, admission différée, annulation, limite de clients et transfert de propriété.
- `sdk_recording_index.lpi` : indexation incrémentale, progression et export d’une image à un instant donné (`fichier.ldrec 1000 image.ppm`).
- `embedded_opendirect.lpi` : OpenDirect au-dessus d’une WebSocket SOA créée et conservée par l’hôte. Deux processus (`agent` et `console`), certificats facultatifs, démonstration d’un appel SOA après fermeture du tunnel.

Consulter le [guide avancé](../developer-docs/guides/sdk-advanced.md) pour les commandes, les contrats et les limites. Ces projets sont livrés avec les fichiers `.lpi` et ne sont pas compilés dans cet environnement.

## Choisir un projet

| Projet `.lpi` (nom identique du `.lpr`) | Composition | Paquets principaux supplémentaires à Core | Résultat |
|---|---|---|---|
| `quick_start` | Capture minimale -> PPM | Aucun | Première image sans réseau ni dépendance native |
| `tutorial_session` | Session SDK mémoire configurable, contrôle dynamique, JPEG/RAW/RLE | SDK, Codecs | Image, topologie, receipt Unicode et presse-papiers fictif |
| `capture_ppm` | Capture -> export brut PPM | Native | Une image ; source synthétique ou réelle |
| `processing_demo` | Capture -> crop -> resize -> conversion | Aucun | Original, crop et miniature |
| `codec_roundtrip` | Image -> compression -> décompression | Codecs | Comparaison RAW/RLE/JPEG, image JPEG standard |
| `delta_roundtrip` | Cache versionné -> deltas -> deux compositors | Aucun | Deux références différentes, reconstruction exacte |
| `record_play` | Capture -> RLE -> fichier -> lecture | Aucun | Enregistrement et lecture de 30 images |
| `local_preview` | Capture -> preview SDK -> LCL | SDK, Native, LCL | Aperçu continu sans compression/réseau |
| `preview_record` | SDK : aperçu + enregistrement JPEG indépendant | SDK, Codecs, LCL | Aperçu et enregistrement simultanés |
| `session_capture` | Capture native -> images/deltas + curseur + topologie + marqueurs -> LDREC002 | Native, Codecs, LCL | Capture graphique de son propre bureau, compte à rebours et arrêt temporisé |
| `session_capture_cli` | Capture + curseur + topologie -> LDREC002 | Native, Codecs | Ancien exemple console, capture réelle/synthétique |
| `recording_viewer` | Fichier -> index vidéo + index événements -> LCL | Codecs, LCL | Lecture horodatée, 12 pistes, journal filtrable, vitesse, navigation |
| `multiview` | Bureau double -> surface -> 3 viewports | LCL | Vues partagées, coordonnées normalisées |
| `memory_session` | Serveur et deux viewers SDK -> transport mémoire | SDK | Autorisations, texte Unicode, presse-papiers fictif |
| `encrypted_recording` | Codec -> AES-GCM -> fichier -> lecture | Network/mORMot2 | Enregistrement authentifié sans réseau |
| `synthetic_share` | Capture double -> JPEG -> session SDK -> WS/WSS/tunnel | SDK, Codecs, Network/mORMot2 | Partage synthétique réseau en lecture seule |
| `remote_snapshot` | WS/WSS/tunnel -> viewer SDK -> décodeur -> PPM | SDK, Codecs, Network/mORMot2 | Une image distante sans LCL |

`SDK` désigne `LazDeskSDK` et sa dépendance `LazDeskEngine`.
`LCL` désigne ici le paquet `LazDeskLCL` et sa dépendance LCL. `Native` et
`Codecs` entraînent `LazDeskCompat`. `Network` regroupe les adaptateurs mORMot2 :
son utilisation pour AES-GCM ne signifie pas que l'exemple ouvre un socket.
`direct_embedding.pas`, conservé pour compatibilité, est une unité utilitaire
pour les applications possédant déjà un `TTunnelLocal` et un `ITunnelTransmit` ;
ce n'est pas un programme autonome. Le projet `embedded_opendirect` démontre son intégration avec le SDK et une WebSocket possédée par l’hôte.

## 1. Capture ponctuelle, aperçu et traitement

Ouvrir `capture_ppm.lpi` et lancer sans arguments. Une image `capture.ppm`
de 640 × 360 doit être créée. Pour une vraie capture, paramètres d'exécution :

```text
x11 0 capture.ppm
```

ou, sous Windows : `gdi 0 capture.ppm`. `auto 0 capture.ppm` laisse le choix au
backend. Le second argument est le moniteur ; 0 désigne le bureau virtuel
lorsque le backend le supporte. Pour les captures natives Linux/macOS, les
bridges nécessaires dépendent du backend et doivent se trouver à côté de
l'exécutable si requis ; voir les scripts `native/` et le
README principal. Les contrôles natifs restent en place. Ces exemples locaux
n'ouvrent aucune session distante et n'activent pas l'injection. Une capture
locale explicitement lancée n'utilise pas la politique de garde du serveur
`TLdRemoteServer` ; l'adaptateur natif peut accepter `lsUnsupported`.

Ouvrir `local_preview.lpi` sans argument : une capture synthétique produite
sur un worker est présentée par `TLdSharing.CreatePreview` et `CreateLclRenderer`. Avec
`auto 0`, le backend natif reste sur le thread LCL propriétaire. Éviter de
placer la fenêtre de prévisualisation sur le bureau que l'on capture si l'on
ne souhaite pas obtenir un effet de miroir récursif.

`processing_demo.lpi` n'a besoin que de Core. Il génère trois images PPM :
`processing-original.ppm` (640 × 360), `processing-crop.ppm` (320 × 180),
`processing-thumbnail.ppm` (160 × 90). La miniature est convertie en BGRX32
avant son export PPM (l'export lui-même utilise RGB24).

## 2. Codecs et mises à jour différentielles

`codec_roundtrip.lpi` capture une seule image synthétique, encode et décode
cette même image avec RAW, RLE et JPEG. Par défaut, JPEG utilise explicitement
`jbPascal` et le décodeur FCL : **aucun TurboJPEG ni FFmpeg à installer**.
FPC doit toutefois disposer de FCL (`FPReadJPEG`/`FPWriteJPEG`). Les arguments
optionnels `auto` ou `turbojpeg` permettent de changer l'implémentation JPEG.
L'exemple affiche la taille et la durée de chaque opération, exporte les images
reconstruites en PPM, et le flux JPEG en `.jpg`. RAW et RLE sont vérifiés sans
perte ; le JPEG est avec perte. Il ne s'agit pas d'un benchmark représentatif
ni d'une mesure de qualité perceptuelle. RLE peut augmenter le volume de
certains pixels synthétiques.

`delta_roundtrip.lpi` construit une image uniforme, puis modifie deux petites
régions à deux séquences différentes. Un consommateur passe par la séquence 2,
l'autre reste à la séquence 1. Les deux utilisent le même cache encodé RLE et
rattrapent la séquence 3. Le programme vérifie l'égalité des pixels reconstruits
et produit `delta-before.ppm` et `delta-after.ppm`. Aucune session ni transport.

## 3. Enregistrement et lecture locale

- `record_play.lpi` (sans paramètre, ou `demo.ldrec`) encode 30 images RLE,
  finalise le fichier, le rouvre, vérifie les 30 images et exporte la première
  en `first-frame.ppm`. Ce programme recrée son fichier de sortie à chaque
  lancement. Le format par défaut est `LDREC002`, pas un conteneur vidéo MP4.
- `preview_record.lpi` ouvre une fenêtre de prévisualisation synthétique
  (640 × 360). Cliquer « Start recording » et choisir un nouveau fichier
  `.ldrec`. Le SDK partage la source entre une preview et un recorder indépendant,
  qui redimensionne uniquement l'enregistrement à 320 × 180 et utilise JPEG. Arrêter
  l'enregistrement avec le bouton ou fermer normalement la fenêtre pour
  finaliser le fichier. Le chemin proposé par défaut est `preview.ldrec` ; un
  premier argument peut le modifier. Les fichiers existants sont préservés.
- `session_capture.lpi` capture le **bureau réel**. Aucun argument obligatoire ;
  le premier argument peut proposer un chemin de sortie. Choisir un fichier neuf,
  un backend (`auto` par défaut), un moniteur, JPEG Pascal / JPEG auto / RAW / RLE,
  la cadence maximale et le mode différentiel. Le moniteur 0 correspond au bureau
  virtuel Windows/X11, à l'écran principal sous macOS ; Wayland laisse le choix au
  portail. Le bouton Refresh actualise la liste. Par défaut : JPEG Pascal, 5 FPS,
  deltas, 3 secondes de compte à rebours, minimisation et aperçu désactivé.
  Cliquer « Start recording », puis utiliser ses vraies applications. Restaurer
  la fenêtre depuis la barre des tâches et cliquer « Stop / save », ou choisir
  un arrêt automatique de 15 à 120 s. « Add marker » insère une annotation.
  Le fichier est publié uniquement après `Finish`, depuis `.ldrec.part`.
  Sous Linux, construire le garde à côté de l'exécutable si nécessaire :
  `sh native/session/build.sh examples` depuis la racine.
  L'option explicite de vérification indisponible ne tolère que `lsUnsupported`.
  Les permissions du système restent nécessaires. Le curseur natif est séparé
  lorsqu'il est disponible ; sinon il peut être intégré aux pixels ou absent.
  Aucun hook global ni injection. Les pistes de clics, touches, Unicode et
  receipts ne sont donc pas alimentées par cet exemple ; leurs effets sont
  visibles dans la vidéo. Ne pas enregistrer de secrets. L'aperçu peut provoquer
  un effet miroir s'il est sur le moniteur capturé ; il ne s'actualise pas lorsque
  la fenêtre est minimisée. Encodage et capture synchrones sur le thread LCL.
- `session_capture_cli.lpi` conserve l'ancien programme console avec paramètres
  `[fichier] [backend] [moniteur] [secondes] [fps] [demo-events] [delta] [allow-unverified-session]`.
  Sans paramètre : `session.ldrec`, bureau synthétique double, 10 s, 5 FPS,
  JPEG Pascal et curseur simulé. Le fichier existant est refusé. Depuis 0.3.6,
  la capture et `preview_record` écrivent dans un fichier `.ldrec.part`,
  renommé après finalisation réussie. Exemple IDE :
  `session.ldrec synthetic-dual 0 10 5 demo-events delta`. L'option
  `demo-events` n'est acceptée que pour une source synthétique et produit des
  clics, touches, commits Unicode et receipts fictifs. L'option `delta` utilise
  les régions modifiées si possible, avec une image complète au moins toutes
  les deux secondes et à chaque changement d'époque. Pour le vrai bureau :
  `desktop.ldrec auto 0 30 5 delta`. Le garde natif reste strict par défaut ;
  l'option explicite `allow-unverified-session` permet seulement le statut
  `lsUnsupported`, jamais un refus. Le curseur séparé est enregistré si le
  backend le fournit. Aucune frappe locale ou presse-papiers n'est surveillé.
- `recording_viewer.lpi` ouvre `session.ldrec`, puis `demo.ldrec` si disponible,
  ou le fichier indiqué en paramètre. « Open... » charge LDREC001 ou LDREC002
  non chiffré. Après validation, il construit un index d'images clés et un
  index des événements sans conserver les payloads vidéo. La timeline comporte
  12 pistes : images complètes, deltas, curseur, déplacements, boutons, molette,
  touches, texte Unicode, receipts, écrans, époques et marqueurs. Cliquer sur
  une piste (zone temporelle) pour se déplacer, sur son libellé pour filtrer.
  Le journal à droite est paginé (200 événements par page) : « Played only »
  affiche le préfixe déjà parcouru, décocher pour voir tous les événements ;
  « Follow playback » suit la dernière entrée jouée du filtre. Double-cliquer
  sur une ligne pour aller à son horodatage (tous les événements de ce temps
  sont alors inclus). « Next event » avance d'un bloc, « Prev. time » recule à
  l'horodatage précédent, « Restart » revient au début. La vitesse va de 0,25x
  à 4x. Le détail clavier/texte/receipt/marqueur est masqué par défaut ; cocher
  « Reveal input / marker details » pour le révéler. Aucun événement n'est
  réinjecté. H.264 nécessite son décodeur natif ; RAW/RLE/JPEG Pascal ne
  nécessitent pas de bridge codec. Le lecteur ne charge pas de clé ; utiliser
  `encrypted_recording` ou l'API avec un `ILdProtector` pour les fichiers protégés.
  En cas de rejet, consulter le diagnostic ou `python tools/inspect_recording.py fichier.ldrec`.
  Le nouvel index est plafonné à un million d'événements et les pistes
  constituent une vue agrégée sur toute la durée, sans zoom individuel.
  L'indexation, le décodage et la présentation sont encore synchrones.

Consulter [docs/RECORDING.md](../docs/RECORDING.md) pour le format et les limites.

## 4. Vues multi-écrans sans réseau

`multiview.lpi` n'utilise ni native, ni codec, ni transport. Le backend
`synthetic-dual` simule deux écrans de 640 × 360 et un bureau d'origine -640,0.
La vue principale présente la surface entière. Les deux vues secondaires
`SetSource(fMain)` et `SetViewport(...)` affichent les zones calculées par
`DisplayArea`. Cliquer dans l'une d'elles : la barre d'état montre le point
normalisé par rapport au bureau entier. Aucun clic n'est injecté. Le résultat
permet d'expérimenter les API multi-écran sans disposer de deux moniteurs.

## 5. Session complète sans réseau

`memory_session.lpi` exécute un serveur et deux clients dans le même processus,
avec deux paires `CreateMemoryPair`. La capture est synthétique, le codec RAW,
le cache versionné et les workers de codage/décodage sont activés. Le premier
client obtient le contrôle, le second le demande mais ne l'obtient pas. Le
programme montre le refus d'une entrée provenant du second client, une
requête Unicode avec receipt (5 caractères), puis la lecture d'un
presse-papiers mémoire. Les événements sont uniquement journalisés, jamais
injectés dans le système ; aucun accès au presse-papiers OS. Le token fixe est
réservé à ce test in-process et ne doit pas être repris pour un vrai partage.
Deux PPM sont créés. Le programme s'arrête après les vérifications, ou renvoie
un code de sortie non nul en cas d'erreur.

## 6. Chiffrement d'un fichier indépendant du transport

`encrypted_recording.lpi` utilise AES-256-GCM via `ILdProtector` et mORMot2.
Les paramètres sont `--generate-key`, `write`, `read` ou `roundtrip`.
La clé est une valeur aléatoire de 32 octets représentée par 64 caractères
hexadécimaux, non un mot de passe. Le programme génère un contexte de fichier
aléatoire de 16 octets indépendant.

Exemple dans un terminal du dossier des exécutables :

```sh
export LAZDESK_RECORD_KEY="$(./encrypted_recording --generate-key)"
./encrypted_recording roundtrip encrypted.ldrec
./encrypted_recording read encrypted.ldrec
```

Lancer depuis l'IDE est équivalent : régler `LAZDESK_RECORD_KEY` dans
l'environnement d'exécution, puis `roundtrip encrypted.ldrec` dans les
paramètres. Le premier lancement écrit et relit dix images synthétiques.
Le second relit le fichier. Une clé différente doit être refusée. Conserver
la clé de manière sécurisée si l'on veut relire plus tard ; une nouvelle clé
par fichier. Ne pas placer les vraies clés dans les sources, les `.lpi` ou
les paramètres de commande. Les variables d'environnement de démonstration
ne sont pas un coffre-fort de production. Le fichier existant est préservé.

## 7. Même session à travers différents transports

Compiler `synthetic_share.lpi` et `remote_snapshot.lpi` avec le paquet réseau.
Le premier ne partage que des images synthétiques, en JPEG Pascal, en lecture
seule. Il imprime un token aléatoire par lancement. Le second reçoit une image,
la décode, imprime la topologie distante et écrit `remote.ppm`, puis ferme sa
session. Il ne nécessite ni LCL, ni port d'écoute. Le code `ReceiveSnapshot`
est identique pour les trois transports ; seul l'établissement du transport
change. Le serveur a une durée de partage maximale de 120 s et peut aussi être
arrêté depuis l'IDE. Le rendez-vous OpenDirect a son propre délai de 120 s.

### WebSocket non chiffré (réseau de test)

```sh
# terminal 1 (serveur)
./synthetic_share ws 0.0.0.0 18443
# terminal 2 (client, même machine ou autre poste)
export LAZDESK_DEMO_TOKEN='TOKEN_AFFICHE_PAR_LE_SERVEUR'
./remote_snapshot ws 127.0.0.1 18443 jpeg
```

Remplacer `127.0.0.1` par l'adresse réseau du serveur si nécessaire ; utiliser
`127.0.0.1` comme adresse d'écoute si l'on ne teste que sur une machine. Aucun
certificat n'est nécessaire. Le token et les données ne sont pas chiffrés :
utiliser uniquement un réseau de test fiable. Aucun traitement spécifique ne
réserve ce mode au loopback. `remote_snapshot` peut aussi utiliser le serveur
réel de référence avec le codec correspondant et un token valide.

### WebSocket TLS

```sh
./synthetic_share wss 0.0.0.0 18443 server-cert.pem server-key.pem
# autre terminal, token dans LAZDESK_DEMO_TOKEN
./remote_snapshot wss serveur.example.local 18443 ca.pem jpeg
```

Adapter le nom au SAN du certificat et utiliser la CA de confiance. La
validation du certificat reste activée. La disponibilité d'OpenSSL ou du
backend TLS de mORMot2 dépend de la plateforme. Voir README principal.

### Tunnel mORMot2 OpenDirect

Compiler aussi `applications/relay/LazDeskRelay.lpi`. Créer deux secrets
indépendants via `LazDeskRelay --generate-secret`. Mettre
`LAZDESK_RELAY_SECRET` dans l'environnement des trois processus et
`LAZDESK_TUNNEL_SECRET` uniquement chez l'agent et le lecteur. Ne pas utiliser
le secret de relais comme secret de bout en bout.

```sh
# terminal relais
./LazDeskRelay --port=8444
# terminal agent (renseigner aussi LAZDESK_TUNNEL_SECRET)
./synthetic_share tunnel 127.0.0.1 8444
# terminal lecteur (renseigner aussi LAZDESK_TUNNEL_SECRET et LAZDESK_DEMO_TOKEN)
./remote_snapshot tunnel 127.0.0.1 8444 ID_SESSION_AFFICHE jpeg
```

L'identifiant de session et le token sont ceux affichés par l'agent actuel.
Le relais peut se trouver sur une autre machine : adapter ses paramètres
`--bind` et les adresses des deux extrémités. Seul le relais écoute sur un
port. Les deux processus vérifient `IsDirect` (pas de forwarding TCP local).
Le tunnel est chiffré de bout en bout par mORMot2. Ce relais reste un exemple
pour groupe de confiance, pas un service public multi-tenant. Voir
[docs/TUNNEL.md](../docs/TUNNEL.md).

## Vérification hors IDE (facultative)

```sh
python tools/build.py examples
python tools/build.py examples-smoke
python tools/build.py examples-ide --mormot /chemin/mORMot2-master
```

`examples` compile les projets console ; ajouter `--mormot` pour inclure ceux
utilisant mORMot2. `examples-smoke` compile puis exécute les cinq démos console
synthétiques isolées, sans GUI ou réseau ; `examples-ide` enregistre les liens
vers les paquets et compile les 14 `.lpi` via lazbuild. Aucun de ces scripts
n'est nécessaire pour compiler depuis l'IDE. Le générateur `gen_projects.py`
permet de régénérer les `.lpi` et `.lpk` ; attention, il écrase leur configuration
locale personnalisée. La compilation Pascal et les recettes d'exécution
ci-dessus restent à valider sur une installation réelle de Lazarus/FPC.

## recorded_session

Open `recorded_session.lpi` and run in an empty directory. In-process synthetic server and viewer, fake input and grouped shortcut receipt, automatic text clipboard, hot attach/detach and two independent asynchronous LDREC002 recordings (`server-demo.ldrec`, `viewer-demo.ldrec`). No native libraries or network. Open both with `recording_viewer.lpi`.

For native desktop owner-worker testing, use the reference server with `--async-capture --backend=auto` on Windows/X11, explicit consent and compatible viewer v8; add `--stats`. Wayland/macOS use the normal synchronous path. The standalone preview capture worker is unchanged.

## Certificats OpenDirect et intégration multi-clients

`tunnel_credentials.lpi` / `.lpr` crée une identité de test et un certificat public mORMot `syn-es256` à partir d'un préfixe de fichier inédit et de `LAZDESK_TUNNEL_KEY_PASSWORD`. Exécuter séparément pour les deux pairs ; ne jamais échanger les clés privées. `synthetic_share`, `remote_snapshot` et `server_gui` peuvent charger les certificats par variables d'environnement, ou une application hôte peut fournir ses propres `ICryptCert` à `OpenAgent` et `OpenConsole`.

Le [guide des certificats](../developer-docs/guides/tunnel-certificates.md) contient la recette complète. Le [guide d'intégration](../developer-docs/guides/integration.md) détaille les références à conserver, la capture mutualisée, l'application des paramètres, les invitations successives et le nettoyage des pairs. `shared_preview.lpi` teste ces opérations sans réseau ; `server_gui.lpi` les applique à une interface LCL.

## Capture native de plusieurs moniteurs indépendants (Windows)

`display_set.lpi` liste les identifiants physiques sans arguments. Exécuter ensuite `display_set gdi selected.ppm ID1 ID2` avec les identifiants obtenus et un nouveau nom de fichier. Capture locale en lecture seule : seuls les écrans explicitement demandés sont ouverts. Ne lancer que sur un bureau autorisé ; le fichier contient les pixels réels. DXGI et `auto` sont également disponibles. Voir le contrat `lazdesk.capture.displays` dans la documentation développeur.
