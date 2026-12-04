# LazDesk Next — fork expérimental 0.4.1

Nouvelle base Free Pascal / Lazarus pour manipuler, traiter, enregistrer et transmettre des bureaux. Le code public est organisé autour de contrats typés, indépendants de la GUI et du transport réseau. Le serveur et le viewer sont des applications de référence, pas des dépendances de la bibliothèque.

**Statut : version de développement ; le demandeur a compilé les applications de la version 0.1, mais les changements 0.4.1 ne sont pas compilés dans l'environnement de livraison.** Les tests Pascal sont fournis, mais n'ont pas été exécutés. Ne pas déployer en production ni exposer un serveur à un réseau non fiable avant compilation, tests natifs et revue de sécurité. Ce fork n'est pas compatible sur le fil avec LazDesk d'origine (lazdesk9). Voir [validation](docs/VALIDATION.md) et [provenance](docs/PROVENANCE.md).

## Comparaison avec LazDesk amont (0.3.9)

Voir [audit différentiel et feuille de route révisée](docs/UPSTREAM-2026-12.md).
Le contrôle exclusif reste le défaut. Pour plusieurs contrôleurs simultanés,
lancer le serveur avec `--control --shared-control`. Chaque client authentifié
peut activer/désactiver son contrôle sans se reconnecter, dans la limite de
ses droits. Les relâchements d'un client n'annulent pas les touches encore
maintenues par un autre. Les mouvements partagent cependant le même pointeur.
Le garde et la référence vidéo fraîche restent nécessaires ; aucun accès au
bureau sécurisé n'est ajouté. Le presse-papiers conserve ses droits séparés.

## P1 — évolution 0.4.1

- Serveur : `--record=session.ldrec` et éventuellement `--record-mouse`, `--record-keys`, `--record-text` (pistes sensibles). `--stats` affiche les durées capture/encodage/ACK. Les fichiers d'exemple sont non chiffrés, publiés depuis `.part` après Finish réussi.
- Viewer : enregistrement LDREC à la connexion ou à chaud, avec worker borné, synchronisation texte facultative et répartition des écrans sur les moniteurs locaux. `recorded_session.lpi` illustre les deux observateurs et la synchronisation en mémoire.
- Regroupement horizontal des tuiles adjacentes dans le détecteur non mis en cache et correction de comparaison avec stride différent. Protocole v8 (raccourcis groupés), LDREC002 inchangé.
- P1 reste partiel : worker natif Windows/X11 optionnel, raccourcis groupés v8 (pas atomiques au niveau OS). Identifiants structurés des participants, ordonnancement natif non bloquant, curseur système, hotplug et fenêtre logique multiple restent à réaliser. Voir [roadmap active](developer-docs/technical/roadmap.md).

## Developer documentation (English)

See [Quick start](developer-docs/start/quick-start.md), [full tutorial](developer-docs/guides/full-session.md), and [API reference](developer-docs/reference/index.md). The [included offline HTML site](site/index.html) is generated from the same Markdown; build the genuine Material site with `python -m mkdocs build --strict` after installing the requirements. See [documentation build instructions](DEVELOPER-DOCS.md).

## Organisation

- `src/` : 46 nouvelles unités `lazdesk.*`, interfaces, implémentations, orchestration.
- `vendor/lazdesk/` : briques techniques reprises de LazDesk, isolées derrière les adaptateurs, et bridges natifs. Aucun serveur ou viewer monolithique d'origine.
- `packages/` : paquets Lazarus ; `LazDeskFull.lpk` rassemble le SDK, `LazDeskRuntime.lpk` sans LCL, `LazDeskCore.lpk` sans dépendances mORMot2 ni OS spécifique.
- `applications/` : serveur console, viewer Lazarus et relais SOA WebSocket.
- `examples/` : 18 projets Lazarus indépendants (console et LCL), du traitement local au partage WebSocket/OpenDirect. Voir [le guide des exemples](examples/README.md).
- `tests/` : tests portables, JPEG, protection authentifiée mORMot2.
- `tools/` : génération des projets, compilation et contrôle structurel.
- `docs/` : architecture, protocole, validation et provenance.

## Prérequis et compilation

Cible de départ : FPC 3.2.2 ou ultérieur, Lazarus, RTL/FCL, Python 3.9+. Pour le réseau, utiliser la version de mORMot2 fournie avec le projet initial (archive `mORMot2-master(1).zip`), décompressée séparément. Les unités mORMot2 ne sont pas vendoriées dans cette archive. Installer les bibliothèques OpenSSL compatibles avec cette version de mORMot2. Les chemins et dépendances exactes doivent être validés sur les OS cibles.

Depuis la racine du fork :

```sh
python tools/check_sources.py --mormot /chemin/mORMot2-master
python tools/build.py test
python tools/build.py jpeg
python tools/build.py jpeg-fallback
python tools/build.py crypto --mormot /chemin/mORMot2-master
python tools/build.py ws --mormot /chemin/mORMot2-master
python tools/build.py tunnel --mormot /chemin/mORMot2-master
# Sous Linux : test X11 dans un écran Xvfb isolé
python tools/build.py x11
python tools/build.py examples
python tools/build.py examples-smoke
python tools/build.py examples-ide --mormot /chemin/mORMot2-master
python tools/build.py apps --mormot /chemin/mORMot2-master
```

Sous Linux, prévoir notamment `fp-compiler`, `fp-units-fcl`, Lazarus/LCL pour les applications, les bibliothèques X11/Xtst, libturbojpeg (facultative) et les dépendances des bridges utilisés. `test` ne requiert ni LCL, ni réseau, ni mORMot2. `jpeg` utilise TurboJPEG si disponible, sinon le codec logiciel FCL ; `jpeg-fallback` force l'implémentation Pascal. `crypto` requiert mORMot2. `apps` enregistre les paquets via lazbuild, puis compile les quatre projets. `examples-ide` compile les 17 projets `.lpi` ; `examples` compile les exemples console avec FPC et ajoute les exemples réseau/chiffrement si `--mormot` est fourni. `examples-smoke` exécute sept exemples console synthétiques dans des dossiers temporaires. Les exécutables de test et les exemples console compilés directement par FPC sont placés sous `build/`. Les projets Lazarus se trouvent à côté de leur `.lpi`. La compilation reste à vérifier.

### Bridges natifs

GDI et X11 utilisent les API natives. Les bridges existants pour DXGI, Wayland/PipeWire, ScreenCaptureKit et H.264 nécessitent les outils C/C++/Objective-C et les bibliothèques indiquées par leurs scripts. Depuis la racine du fork, selon la plateforme :

```sh
sh vendor/lazdesk/native/session/build.sh
sh vendor/lazdesk/native/linux/build.sh
sh vendor/lazdesk/native/macos/build.sh
sh vendor/lazdesk/native/codec/build.sh
```

Le script `native/session/build.sh` place maintenant `liblazdesk_session.so` directement dans `applications/server/` (ou dans le répertoire donné en premier argument). Les autres bridges conservent leur répertoire de sortie historique.

Sous Windows utiliser `vendor/lazdesk/native/windows/build.cmd` et, pour le codec, `vendor/lazdesk/native/codec/build_msvc.cmd` ou le script shell adapté. Suivre les prérequis du script. Pour les autres bridges, copier les DLL/SO/DYLIB résultantes depuis `vendor/lazdesk/server/` ou `client/` à côté des exécutables concernés (ou les rendre disponibles via le chargeur du système). H.264 dépend des capacités du bridge et des codecs disponibles. Le profil statique historique n'est pas intégré au nouveau système de compilation. Wayland et macOS exigent les autorisations du système ; elles ne sont jamais contournées.

## Démonstration OpenDirect à travers un relais

Le nouveau projet `applications/relay/LazDeskNextRelay.lpi` fournit un relais
SOA WebSocket mORMot2. Le serveur avec `--relay=HOST` et le viewer avec
`Tunnel mORMot2 (OpenDirect)` établissent chacun une connexion sortante vers
le relais. Aucun port d'écoute ni forwarding TCP local chez les extrémités.
Les messages LazDesk v8 sont authentifiés et chiffrés de bout en bout avec un
secret indépendant. Voir [le guide complet et la recette](docs/TUNNEL.md),
avec génération des secrets, lancement des trois applications et test synthétique.
Le relais est une démonstration pour un groupe de confiance, pas un service public.

## Démonstrations locales

`examples/record_play.lpr` construit une capture synthétique, l'encode en RLE, enregistre `demo.ldrec` puis décode la première image en PPM. Aucun réseau, backend natif ni GUI.

`examples/session_capture.lpi` est une application graphique de capture du
**bureau réel** : sélection native du moniteur (portail sous Wayland), choix
JPEG Pascal/JPEG auto/RAW/RLE, cadence, compte à rebours, minimisation et arrêt
manuel ou temporisé. L'aperçu direct est facultatif (risque d'effet miroir).
LDREC002 conserve les images, les deltas, le curseur natif séparé si disponible,
la topologie et les marqueurs. Les clics et frappes effectués dans les autres
applications ne sont pas collectés en tant qu'événements ; leurs effets restent
visibles dans la vidéo. Aucun hook global, injection ou socket. L'exemple
console `session_capture_cli.lpi` conserve la capture réelle/synthétique et les
événements fictifs optionnels de la source synthétique.
`examples/recording_viewer.lpi` lit LDREC001/002 non chiffrés selon leur horloge,
avec un index vidéo, une timeline de 12 pistes, un journal paginé filtrable,
une navigation depuis les événements et un réglage de la vitesse de lecture.
Voir [le format et la recette](docs/RECORDING.md).

`examples/capture_ppm.lpr` capture une image et écrit un fichier PPM. `examples/local_preview.lpi` illustre la capture et le rendu LCL sans codec ni transport.

### API minimale : capture et encodage indépendants

```pascal
uses lazdesk.core, lazdesk.capture, lazdesk.codec;
var C: ILdCapture; Enc: ILdEncoder; F: TLdFrame; E: TLdEncoded;
begin
  C := CreateSyntheticCapture(640, 480);
  Require(C.Next(F), 'capture');
  Enc := CreateEncoder(lcRle);
  Require(Enc.Encode(F, E), 'encode');
  C.Close;
end;
```

Pour une capture réelle, ajouter `lazdesk.platform.native`, configurer `DefaultCaptureOptions` et appeler `CreateCapture(Options)`. Pour un affichage local, utiliser un `ILdFrameSink` avec `TLdPipeline` ou appeler directement son `Consume`. Pour un fichier, utiliser `CreateRecordingWriter` et un `ILdEncodedSink` : le format d'enregistrement ne dépend pas du protocole de session.

## Démonstration réseau (après validation de la compilation)

### Tests WebSocket sans certificat (une ou plusieurs machines)

```sh
LazDeskNextServer --no-tls --backend=synthetic --codec=raw --fps=15
```

Saisir `SHARE`, puis copier le token affiché. Dans le client, utiliser `127.0.0.1`, port `8443`, codec `RAW`, et cocher **Sans TLS (non chiffre)**. Laisser le CA vide. Appuyer sur Entrée côté serveur pour arrêter le partage.

Depuis 0.2.7, le mode `--no-tls` accepte les mêmes adresses d'écoute et de connexion que TLS. Pour écouter sur toutes les interfaces IPv4, utiliser :

```sh
./LazDeskNextServer --no-tls --bind=0.0.0.0 --port=8443 \
    --backend=synthetic --codec=jpeg --fps=15
```

Depuis une seconde machine, renseigner l'adresse IP réelle ou le nom DNS du serveur (pas `0.0.0.0`), le port `8443`, JPEG, le token, et cocher **Sans TLS (non chiffre)**. Le pare-feu doit autoriser cette connexion sur le réseau de test. Pour limiter l'écoute à une interface, indiquer son adresse avec `--bind`. Sans `--bind`, l'écoute reste sur `127.0.0.1`, avec ou sans TLS.

Pour tester un bureau réel, remplacer `--backend=synthetic` par `--backend=auto` (ou `gdi`/`x11` selon le système). Les options `--control`, `--clipboard`, `--allow-unverified-session` et, sous Linux, `--no-session-guard` ont le même comportement avec ou sans TLS. Les deux dernières restent mutuellement exclusives. Le token, le consentement `SHARE` et les permissions restent requis. Sans TLS, le token, les images, les entrées et le presse-papiers circulent en clair et peuvent être interceptés ou modifiés : utiliser uniquement un réseau de test isolé et de confiance. TLS reste le choix par défaut.

### Linux : démarrage et vérification de la session

Depuis la racine du projet, compiler le bridge logind (aucun en-tête de développement systemd n'est nécessaire) :

```sh
sh vendor/lazdesk/native/session/build.sh
cd applications/server
./LazDeskNextServer --no-tls --backend=auto --codec=raw --fps=15
```

Le fichier `liblazdesk_session.so` doit être à côté de l'exécutable. Pour un exécutable dans un autre dossier, donner ce dossier en premier argument du script. Depuis Lazarus, recompiler le serveur (et les unités modifiées) après avoir reconstruit le bridge. Il est possible d'ajouter `sh ../../vendor/lazdesk/native/session/build.sh` aux commandes de précompilation du projet serveur, uniquement pour le mode Linux.

Une fois `SHARE` saisi, le garde identifie la session graphique par PID. Lorsque logind indique que le processus n'est pas rattaché à une session (par exemple un terminal lancé par systemd utilisateur dans XRDP), le garde X11 vérifie `XDG_SESSION_ID`, puis énumère toutes les sessions du même UID. Il doit identifier une seule session de classe utilisateur, de type `x11`, correspondant au `DISPLAY` de la connexion capturée (p. ex. `:10.0` correspond à `:10`). Les autres sessions ne sont pas sélectionnées simplement parce qu'elles sont actives. Le garde interroge `Active`, `LockedHint`, `State` et mémorise l'identité ainsi que la date de création de la session. Si la vérification devient impossible, le partage vérifié est révoqué. Le serveur affiche `Session guard:` avec le mode de résolution ou la raison de l'échec.

Ce fallback suppose que la session XRDP est enregistrée par logind avec un champ `Display` renseigné. Wayland ne dispose pas de cette correspondance dans logind et conserve la vérification par PID et le contrôle du portail. `LockedHint` dépend de l'environnement graphique ; une déconnexion RDP peut ne pas provoquer une transition observable. Voir [validation](docs/VALIDATION.md) pour la recette. Ne pas lancer le partage avec `sudo` ni depuis un service pour contourner les permissions.

#### Accepter une session non vérifiable (0.2.5)

`--allow-unverified-session` accepte explicitement le statut `lsUnsupported` du garde, y compris sur un canal TLS ou OpenDirect. La vérification reste active et un bureau explicitement interdit, fermé, verrouillé ou révoqué reste refusé. La perte de vérification après une vérification native réussie arrête toujours le partage. L'option ne désactive pas logind et ne se combine pas avec `--no-session-guard`.

Exemple TLS (certificat et clé valides requis) :

```sh
./LazDeskNextServer --cert=server-cert.pem --key=server-key.pem \
    --bind=0.0.0.0 --backend=auto --codec=jpeg --allow-unverified-session
```

Exemple OpenDirect (secrets et relais configurés comme dans [TUNNEL.md](docs/TUNNEL.md)) :

```sh
./LazDeskNextServer --relay=127.0.0.1 --relay-port=8444 \
    --backend=auto --codec=jpeg --allow-unverified-session
```

Les options `--control` et `--clipboard` restent utilisables séparément, sans autorisation supplémentaire implicite, avec ou sans TLS. Le consentement `SHARE`, le token et les contrôles natifs restent requis. Exemple en clair sur un réseau de test isolé :

```sh
./LazDeskNextServer --no-tls --bind=0.0.0.0 --allow-unverified-session \
    --backend=auto --codec=jpeg --fps=15 --control --clipboard
```

**Limite :** accepter une session inconnue ne garantit pas l'arrêt au verrouillage ou à la déconnexion RDP. L'opérateur doit assurer la révocation et arrêter le partage avant de quitter sa session. Le programme avertit avant `SHARE`. Si le bridge manque ou ne peut pas être initialisé, il ne peut pas assurer de surveillance logind ; si le bridge est initialisé, les interrogations continuent pendant le partage. Ce mode est disponible avec tous les transports mais ne constitue pas une certification de sécurité du fork. Utiliser `--backend=synthetic` pour tester le réseau sans partager le bureau réel. Depuis la v0.3.0, les images complètes RAW/RLE peuvent être fragmentées au-delà de 8 Mio ; JPEG reste préférable pour économiser le débit.

#### Métadonnées XRDP incomplètes

Le diagnostic `Incomplete logind session metadata` signifie qu'au moins une session du même UID ne peut pas être classée de façon certaine. Ce n'est pas nécessairement la session que l'on souhaite partager. Pour inspecter toutes les sessions de l'utilisateur, depuis le terminal RDP :

```sh
for session in $(loginctl list-sessions --no-legend | awk -v uid="$(id -u)" '$2 == uid {print $1}'); do
    echo "=== Session $session ==="
    loginctl show-session "$session" -p User -p Service -p Class -p Type \
      -p Display -p Active -p State -p LockedHint
done
```

Pour XRDP/Xorg, vérifier notamment `Type=x11`, `Class=user` et `Display=:10` (selon la session réelle). Sous Debian/Ubuntu, vérifier le paquet `libpam-systemd` et son inclusion dans la pile PAM de `/etc/pam.d/xrdp-sesman`, normalement via `common-session`. La session graphique doit fournir le bon affichage lors de son enregistrement PAM/logind. Une modification de l'environnement du terminal après le login ne met pas à jour logind. En cas de métadonnées incorrectes, corriger l'intégration PAM/XRDP, puis fermer réellement la session graphique et se reconnecter. Ne pas modifier les fichiers internes de logind ni prendre le contrôle D-Bus de la session pour renseigner artificiellement ses propriétés. Si une autre session est à l'origine de l'ambiguïté, vérifier qu'elle ne contient pas de travail en cours avant de la fermer normalement.

#### Désactivation explicite du garde logind (Linux uniquement, 0.2.4)

Pour un test autorisé avec un bureau que logind ne peut pas identifier :

```sh
./LazDeskNextServer --no-tls --no-session-guard --backend=x11 --codec=jpeg --fps=15
```

`--no-session-guard` désactive les vérifications de l'identité, du verrouillage et de l'activité de la session logind pour cette instance. Le bridge `liblazdesk_session.so` n'est alors pas chargé. Ce mode est également accepté avec TLS ou OpenDirect, mais **ne garantit pas la révocation lors d'un verrouillage, changement de session ou d'une déconnexion RDP**. Le programme affiche un avertissement avant la confirmation `SHARE`. Arrêter le partage avec Entrée avant de quitter ou verrouiller le bureau. Réserver cette option aux tests supervisés, sur un bureau autorisé. Les autorisations OS, le contrôle de la connexion X11, la topologie, la révocation du portail Wayland, le consentement local, les secrets, les permissions explicites et le choix explicite du mode de transport restent actifs. Ne pas combiner les deux options `--no-session-guard` et `--allow-unverified-session`.

Pour une application hôte Free Pascal : initialiser `TLdCaptureOptions` avec `DefaultCaptureOptions` puis, exclusivement pour cet usage de test sous Linux, affecter `Options.DisableSessionGuard := True` avant `CreateCapture`. Ne pas retirer `ILdDesktopGuard` du serveur : les contrôles natifs restants sont encore nécessaires. `CheckAccess=lsOk` signifie alors que la politique explicitement choisie accepte la capture et que les vérifications restantes ont réussi, pas que logind a vérifié la session.

La version 0.2.1 corrige également la durée de vie de `libXrandr`/`libXfixes` : elles ne sont plus déchargées avant `XCloseDisplay`. Le protocole et les formats d'enregistrement sont inchangés par rapport à 0.2.0.


La transmission partielle et le curseur séparé sont activés selon le codec et le backend. `--full-frames` désactive les deltas pour faciliter la comparaison. Pour activer la régulation facultative, choisir par exemple `--fps=20 --min-fps=5 --quality=85 --min-quality=50` (JPEG). La qualité minimale est facultative ; avec RAW/RLE, utiliser uniquement `--min-fps`. Les valeurs sont des cibles, pas des mesures de performances. Les compteurs `TLdRemoteServer.Stats` sont consultables sur le thread propriétaire.

### TLS (mode par défaut)

Créer ou obtenir un certificat TLS de test **de confiance** avec un SAN correspondant au nom DNS du serveur, ainsi que sa clé privée. Ne pas désactiver les vérifications du certificat. Tester initialement sur loopback avec une source synthétique :

```sh
LazDeskNextServer --bind=127.0.0.1 --port=8443 --cert=server.crt --key=server.key --backend=synthetic --codec=rle
```

Le serveur demande `SHARE` au terminal puis affiche un token aléatoire pour cette instance. Lancer le viewer, saisir le nom vérifié par le certificat (par exemple `localhost` si le SAN le contient), le port, le fichier CA si nécessaire, le token et le codec RLE. Pour terminer, appuyer sur Entrée dans le terminal du serveur. Le contrôle et le presse-papiers sont désactivés par défaut ; les activer explicitement avec `--control` et `--clipboard` uniquement pour un test autorisé avec un backend natif. Le viewer ne sélectionne pas automatiquement le codec et doit utiliser celui du serveur.

Les jetons sont temporaires pour la durée du processus, mais ne sont pas à usage unique. Ne pas partager ou journaliser le token en dehors du cadre du test. Le serveur ne fournit pas un service de démarrage automatique ou d'accès sans surveillance.

## Migration depuis 0.1.0

Recompiler les paquets et les deux applications ensemble. Fermer Lazarus avant de supprimer les anciens fichiers de compilation générés (`packages/lib`, répertoires `lib`, `.compiled`) ; si l’unité d’agrégation générée par Lazarus `LazDeskCore.pas` contient encore `lazdesk.renderer.file`, la régénérer à partir du nouveau `.lpk`. Le module a été renommé `lazdesk.renderer.ppm` car `file` est un mot réservé Pascal. Le protocole réseau v7 et son sous-protocole `lazdesk-next-7` sont incompatibles avec les versions précédentes ; le conteneur d’enregistrement passe à `LDREC002` en 0.3.5, avec lecture de `LDREC001`.

## Lecture complémentaire

- [Contrats, dépendances et extension](docs/ARCHITECTURE.md)
- [Protocole binaire et format d'enregistrement](docs/PROTOCOL.md)
- [Validation, limites et travaux restants](docs/VALIDATION.md)
- [Provenance des sources](docs/PROVENANCE.md)
- [Conventions de présentation du code](docs/STYLE.md)

### Clavier Unicode et stabilité des connexions (0.2.8)

Le viewer utilise par défaut `OnUTF8KeyPress` pour envoyer le caractère réellement composé par le clavier local (événement `ikText`, un scalaire Unicode par événement). La ponctuation, les accents, Shift et AltGr ne sont donc plus systématiquement reconstruits à partir de codes de touches virtuelles. Les raccourcis, touches de navigation, modificateurs et touches de fonction restent des événements `ikKey`. La case **Clavier distant (sinon texte Unicode)** permet de revenir au mode de touches virtuelles, notamment pour les raccourcis dépendant de la disposition du clavier distant. Ce n'est pas encore un mode scancodes physiques. Sous les widgetsets non Windows, la distinction Ctrl+Alt/AltGr est approximative ; la composition IME et les caractères non disponibles sur le backend natif ne sont pas garantis. La perte du focus réinitialise les touches transmises.

Les files de réception WebSocket sont bornées à 512 messages/16 Mio côté serveur et 64 messages/32 Mio côté client. OpenDirect utilise 512 messages/32 Mio. Une file de contrôle séparée (32 messages, 2 Mio plus le message en cours) permet de réessayer un envoi momentanément bloqué (`lsAgain`/`lsFull`), sans perdre l'ordre des réponses. Le dépassement des bornes ou un vrai délai de communication peut toujours fermer la session. Après 3 secondes sans acquittement d'image, les entrées sont libérées et suspendues jusqu'à un nouvel acquittement, sans arrêter la vidéo pour ce seul motif. Les délais de communication de 10 secondes restent en place. Pas de reconnexion automatique.

Les motifs de fermeture distinguent maintenant une saturation de réception, une fermeture WebSocket distante, une boucle réseau terminée, un échec d'envoi, un ACK manquant ou une erreur d'injection. Les diagnostics n'incluent pas les frappes, les textes ni les tokens. `ILdTransportDiagnostics` est facultatif et `ILdMailbox` comporte deux nouvelles méthodes avec un nouvel identifiant d'interface ; reconstruire les paquets dépendants et les applications.

Pour la recette, ouvrir un éditeur de texte vide sur un bureau de test autorisé, puis saisir `.,/@;:!?+-=()[]{}|\#` et des accents/€, avec les deux dispositions de clavier si possible. Vérifier séparément Ctrl+A/C/V, Alt+Tab, Shift, Entrée, Retour arrière et les touches de navigation. Refaire le test avec la case Clavier distant. Tester une capture animée et des rafales d'entrées, une pause réseau et une fermeture volontaire ; relever le statut du viewer et les messages `Session:` du serveur sans divulguer les secrets. Les tests `test` et `ws` couvrent aussi la file de contrôle, les scalaires Unicode et une rafale de 70 caractères simulés.

### Diagnostic WebSocket (0.2.6)

Le viewer affiche désormais l'erreur TCP/TLS/HTTP Upgrade retournée par mORMot2. Une fois le WebSocket ouvert, consulter les messages `Session:` du serveur pour distinguer un codec incompatible, un token rejeté, une autorisation refusée ou une erreur d'acquittement. Le port, la route `/ldnext` et le sous-protocole `lazdesk-next-7` sont affichés au démarrage du serveur. Ne pas partager le token ni les secrets dans les journaux de diagnostic transmis à un tiers.

Sous Windows, un fichier CA explicite requiert OpenSSL : le backend SChannel client ne charge pas `CACertificatesFile`. Le fork sélectionne donc OpenSSL dans ce mode (fabrique TLS mORMot2 globale au processus). Si OpenSSL n'est pas disponible, utiliser le magasin de confiance Windows après installation d'une CA vérifiée, et laisser le champ CA vide. Les vérifications du certificat restent actives. Utiliser le nom DNS du certificat plutôt qu'une adresse IP pour les versions d'OpenSSL où la vérification du SAN IP via `SSL_set1_host` est limitée.

Test de connexion et d'image synthétique en clair sur loopback et sur écoute toutes interfaces (ports 18443/18445), puis facultativement en TLS sous Linux (port 18444 ; `localhost` doit correspondre au certificat et résoudre vers le listener IPv4) :

```sh
python tools/build.py ws --mormot /chemin/mORMot2-master
python tools/build.py ws --mormot /chemin/mORMot2-master \
  --ws-tls localhost /chemin/server-cert.pem /chemin/server-key.pem /chemin/ca.pem
```

Pour vérifier aussi la connexion sur une adresse non-loopback, définir `LAZDESK_WS_TEST_HOST` avec l'adresse IPv4 réelle de la machine qui exécute les tests (port 18445 libre) :

```sh
LAZDESK_WS_TEST_HOST=192.168.1.10 python tools/build.py ws --mormot /chemin/mORMot2-master
```

Adapter l'adresse à la machine de test. Le scénario wildcard utilise exclusivement une capture synthétique, un injecteur fictif et un presse-papiers en mémoire. Exécuter les tests sur un réseau isolé. Le test TLS exige des certificats valides déjà disponibles. Les validations TLS et la politique du garde ne changent pas.

## 0.2.9 : fiabilité des sessions

Les applications activent `EnableAsyncEncoding` et `EnableAsyncDecoding` avant le traitement des sessions. Les codecs travaillent sur des snapshots immuables ; la capture native et la présentation LCL restent sur le thread propriétaire. Le mode synchrone reste disponible pour les intégrateurs. Les requêtes Unicode numérotées (`SendText`, `TakeTextReceipt`) rapportent les injections partielles sans rejouer le texte. Les lectures de presse-papiers occupées sont interrogées sans attente bloquante, avec délai et annulation. Le NACK vidéo invalide la référence pour provoquer une image complète. Cette version introduisait le protocole v3 ; utiliser maintenant v4 aux deux extrémités.


## 0.3.0 : cache vidéo, JPEG parallèle et fragmentation

Les applications de référence utilisent le cache versionné avec l'encodage asynchrone RAW/RLE/JPEG. Le cache appartient au worker et encode les tuiles modifiées une seule fois par génération ; les variantes de delta sont assemblées à partir des dernières séquences effectivement acquittées. La taille nominale des tuiles est de 256 px ; elle augmente si nécessaire pour rester dans la limite de 128 régions. Un nouveau client, un NACK, un changement de qualité, un delta trop grand ou un rafraîchissement de fraîcheur du bureau nécessitent une image complète. Le rafraîchissement de fraîcheur vise à conserver les entrées utilisables sur un bureau statique, sans réinitialiser le cache. Pas de cache pour H.264.

```sh
./LazDeskNextServer --no-tls --bind=0.0.0.0 --backend=auto --codec=jpeg \
  --allow-unverified-session --fps=20 --jpeg-threads=3 --tile-size=256
```

`--no-tile-cache` revient au calcul de deltas sur une seule référence. `--jpeg-threads=1` désactive le pool ; 3 par défaut, 1 à 8 threads au total. `--tile-size` accepte 64 à 1024 pixels. `--full-frames` désactive les deltas ; `--sync-video` conserve l'encodage propriétaire sans cache. `ILdRegionEncoder` et `EncodeFrameRegions` sont disponibles sans session ni réseau. Sous Unix, l'application utilisant le pool doit initialiser `cthreads` avant les autres unités.

Les corps vidéo de plus de 512 Kio (ou de la limite du transport) sont découpés en fragments d'au plus 512 Kio de données, avec trois crédits en vol. Le crédit confirme la copie d'un fragment, pas le décodage ni la présentation. Une seule mise à jour logique reste en vol par session. Le client réassemble avant de décoder, et renvoie ensuite FrameAck ou FrameNack. Le corps complet est borné à 128 Mio + 35 octets ; la limite de pixels et celle du delta (8 Mio - 8 octets) restent inchangées. Les compteurs FullFrames/DeltaFrames et VideoBytes représentent la publication logique (y compris les transferts programmés), pas les octets effectivement livrés ni les en-têtes de fragmentation. Les garde-fous et permissions existants ne changent pas.

Protocole v4 : reconstruire tous les paquets dépendants du cœur, serveur et client, depuis Lazarus. Le relais de routage ne lit pas le contenu vidéo ; par prudence reconstruire également son projet avec les mêmes paquets. Pas de changement de `liblazdesk_session.so` ni de LDREC001. Lancer `python tools/build.py test` et `python tools/build.py jpeg` pour la nouvelle recette. Les tests Pascal restent non exécutés dans l'environnement de livraison.


## 0.3.1 : surfaces réutilisables, présentation différée et capture autonome

Le worker de décodage conserve un compositor à surface canonique privée entre deltas lorsqu'ils s'appuient sur le snapshot exact qu'il a publié. `CreatePooledCompositor` et `TLdSurfacePool` utilisent deux slots référence-comptés : un slot n'est modifié que si le pool en est l'unique propriétaire (`StringRefCount=1`). Les zones sales sont mémorisées par lignes. Si les deux slots sont retenus par des consommateurs, une copie privée permet de continuer sans les écraser. Les images complètes réinitialisent cette chaîne ; les limites des buffers et du protocole ne changent pas. Les statistiques du pool comptent les allocations, réutilisations, copies privées et octets copiés, pas toutes les allocations de l'application.

Le renderer LCL implémente `ILdFrameUpdateSink`. Chaque notification inclut une image complète immuable, la séquence de base et les rectangles modifiés. Si le renderer ne possède pas la base attendue, il importe une image complète. Sous Windows, une DIB top-down persistante reçoit directement les lignes modifiées (copie directe pour BGRX/BGRA, conversion 24 vers 32 bits sinon). Sur les autres widgetsets, import `TRawImage` 32 bits et copie de rectangles dans un bitmap persistant ; le chemin TLazIntfImage reste en secours. L'invalidation est bornée aux rectangles modifiés, avec une marge de deux pixels pour la mise à l'échelle, et aux anciennes/nouvelles positions du curseur. Le widgetset peut choisir de repeindre une zone plus grande. `LAZDESK_RAW_IMAGE=0` dans l'environnement du viewer rétablit l'import LCL pixel par pixel pour comparaison ou dépannage.

Le viewer appelle `EnableDeferredPresentation` et utilise une cadence de présentation nominale de 33 ms. En mode différé, FrameAck confirme le décodage et la remise d'un snapshot immuable à la file de présentation, non la peinture effective. Une seule image complète en attente ; les deltas successifs sont coalescés (jusqu'à 128 régions), puis rafraîchissement complet en cas de rupture de base. Les entrées sont refusées tant que la première image n'a pas été présentée. Les ACK et l'affichage restent pilotés par deux timers sur le même thread LCL : cela ne supprime pas tous les blocages de GUI. `LAZDESK_DEFER_PRESENTATION=0` conserve la livraison synchrone d'origine. Pour un hôte non graphique, l'API reste optionnelle :

```pascal
Client.EnableDeferredPresentation; // avant le premier Poll
// Boucle de session : Client.Poll
// Sur le thread propriétaire du renderer, à sa cadence :
Client.PresentPending;
```

`CreateThreadedCapture(Options)` dans `lazdesk.capture.worker` crée, utilise et ferme sa source sur le même worker. `Next` côté propriétaire retourne `lsAgain` pendant le travail ; aucune accumulation d'images. Le serveur propose `--async-capture` via un proxy complet `CreateDesktopWorker` (sources synthétiques, Windows/X11) ; les autres backends natifs restent synchrones. L'aperçu local synthétique utilise aussi ce worker. L'API autonome suppose une factory compatible avec un thread dédié, et ne fournit pas de proxy de garde/curseur/entrées. Ne pas utiliser pour déplacer à l'aveugle les backends natifs d'une session distante. Les appels natifs non annulables peuvent encore retarder la fermeture ; l'initialisation attend la factory. Le moteur serveur ne recouvre pas encore capture et encodage.

Dans la version 0.3.1, le protocole était encore v4 (`lazdesk-next-4`) ; le format LDREC001 reste inchangé. Les options de sécurité et de transport sont conservées. Reconstruire les paquets et les applications dans Lazarus ; pas de nouveau bridge Linux. Voir la recette dans `docs/VALIDATION.md`.


## 0.3.2 : JPEG logiciel et reprise du contexte vidéo

Le codec réseau JPEG (`lcJpeg`) reste identique. Le serveur dispose de trois implémentations sélectionnables par `--jpeg-backend=auto|turbojpeg|pascal`. `auto` (défaut) privilégie TurboJPEG, puis utilise `FPWriteJPEG` si son initialisation échoue. `pascal` utilise uniquement FCL, sans bibliothèque JPEG native à installer. `turbojpeg` exige la bibliothèque native. Le décodeur FCL existant reste disponible. La qualité et le pool d'encodage par régions fonctionnent avec les deux implémentations. L'encodeur logiciel est potentiellement beaucoup plus coûteux en CPU et mémoire ; commencer avec une cadence faible et un seul worker.

```sh
./LazDeskNextServer --no-tls --bind=0.0.0.0 --backend=auto --codec=jpeg --jpeg-backend=pascal --fps=10 --jpeg-threads=1 --allow-unverified-session --control --clipboard
```

Choisir JPEG dans le viewer. La console indique `JPEG encoder: pascal` ou `turbojpeg`. Les unités FCL Image doivent être disponibles à la compilation. Les codecs RAW et RLE n'ont pas de dépendance de compression externe. H264 requiert toujours son bridge natif. Aucun nouveau codec réseau n'est introduit.

Le serveur suspend désormais les entrées et les anciennes références lors d'une modification de dimensions/format ou de révision du même bureau. Les transferts vidéo déjà engagés sont drainés sans autoriser une nouvelle entrée sur une ancienne référence. Le client invalide son affichage et attend une nouvelle image complète. Une indisponibilité temporaire de capture (`lsAgain`) provoque une pause après 1 seconde, puis une fermeture si elle dure plus de 30 secondes. Une véritable révocation du garde reste terminale. Le changement de résolution/position sur Windows ou X11 est accepté seulement si l'ensemble des identités d'écrans et la cible sont conservés. Une addition/suppression d'écran ou une identité ambiguë reste refusée. Le mode Windows `auto` peut basculer de DXGI vers GDI après une erreur native (pas sur simple absence de nouvelle image), sur la même cible autorisée ; `dxgi` explicite ne change pas de backend.

Les ressources natives restent sur leur thread propriétaire. La reprise ScreenCaptureKit n'est pas implémentée, et Wayland conserve l'autorisation de la source du portail, sans réouverture automatique. La politique de sécurité et les options TLS/logind ne changent pas. Protocole v5, conteneur LDREC001 et bridge logind inchangés. Recompiler les deux extrémités du partage et les paquets. Voir les tests et limites dans `docs/VALIDATION.md`.

## 0.3.3 : gestion multi-écran

Voir [multi-écran et recette](docs/MULTISCREEN.md). Le protocole v8 transporte la
topologie du bureau déjà autorisé ; le viewer peut afficher un seul écran,
fusionner une sélection, ou détacher plusieurs écrans avec plein écran F11.
Toutes les vues partagent la même session, le même décodeur et le même bitmap
ou DIB. Les sélections sont locales : le flux réseau reste celui du bureau
autorisé, sans économie de débit par écran. Windows et X11 exposent la topologie
du bureau virtuel (`--monitor=0`), ScreenCaptureKit reste mono-écran, et Wayland
expose sa surface autorisée sans inventer de topologie. Pour tester avec deux
écrans virtuels, utiliser `--backend=synthetic-dual --codec=raw --no-tls`.

### Worker natif, raccourcis et enregistrement à chaud (0.4.1)

`--async-capture` est désormais disponible pour Windows GDI/DXGI et X11 (ainsi que sources synthétiques), avec `CreateNativeDesktopWorker` / `CreateDesktopWorker`. Capture, garde, curseur, entrées et presse-papiers partagent le même thread propriétaire. Les RPC de garde/entrée peuvent néanmoins attendre une acquisition ; aucun contournement du garde ni support de bureau sécurisé. Wayland/macOS restent synchrones. `--stats` distingue durées de capture réelle sur le worker et durées de polling, affiche aussi la pression de la file d'enregistrement. Le viewer propose `Envoyer raccourci` et les receipts. `Demarrer REC` / `Arreter REC` permet d'enregistrer à chaud ; une saturation donne `lsFull` et conserve `.part` non finalisé. Recompiler serveur/client ensemble : `lazdesk-next-8` ; LDREC002 compatible. Voir [référence worker](developer-docs/reference/desktop.worker.md), [recording](developer-docs/reference/recording.session.md) et [protocole](docs/PROTOCOL.md).
