# LDREC002 — format et utilisation

Le conteneur reste indépendant du transport, de LCL et des backends natifs.
La version 0.3.5 écrit LDREC002 par défaut ; le lecteur reconnaît également
LDREC001. Le protocole réseau est en version 8. Les types de fichier ne sont
pas les identifiants de messages réseau. Aucun struct Pascal n'est écrit
brut : tous les champs numériques sont little-endian.

## Enveloppe binaire

| Offset | Taille | Description |
|---:|---:|---|
| 0 | 8 | ASCII `LDREC002` (ou `LDREC001`) |
| 8 | 1 | Protection : 0 clair, 1 protégé |
| 9 | 16 | Contexte du fichier (zéro en mode clair, unique en mode protégé) |

Chaque bloc est précédé de sa longueur `u32` hors champ longueur. En v2,
le corps avant protection est :

| Offset | Taille | Description |
|---:|---:|---|
| 0 | 1 | Identifiant stable de `TLdRecordKind` |
| 1 | 8 | Temps relatif depuis le début de l'enregistrement, u64 millisecondes |
| 9 | variable | Payload spécifique au type |

Les timestamps des blocs doivent être non décroissants ; égalité autorisée,
l'ordre des blocs départage les événements simultanés. L'horloge de capture
`TLdFrameInfo.TimeMs` reste présente dans les données vidéo mais ne détermine
pas la lecture temporelle v2. Le writer fournit `ElapsedMs` (horloge monotone)
et `ConsumeEncoded` utilise son temps d'arrivée. En mode `WriteEvent`, l'hôte
renseigne les timestamps dans la même origine. Il ne faut pas utiliser des
millisecondes UTC. Les API sont synchrones et destinées au thread propriétaire ;
l'intégrateur doit sérialiser les appels de plusieurs producteurs.

| ID | Type | Payload |
|---:|---|---|
| 0 | `rkEnd` | Vide ; le temps du bloc indique la durée, aucun octet suivant autorisé |
| 1 | `rkFrame` | `PackEncoded` (35 octets d'en-tête + données), image indépendante obligatoire |
| 2 | `rkDelta` | `PackDelta` (base/séquence/temps u64, count u32, régions et images encodées) |
| 3 | `rkCursor` | `PackCursor` (29 octets + forme BGRA prémultipliée), position/forme/visibilité |
| 4 | `rkInput` | `PackInput` (14 octets), `ikMove`, `ikButton`, `ikWheel`, `ikKey` ou `ikText` |
| 5 | `rkTextReceipt` | `PackTextReceipt` (11 octets), identifiant, demandé/injecté, statut |
| 6 | `rkLayout` | `PackDisplayLayout`, topologie logique et dimensions de surface |
| 7 | `rkEpoch` | u64 non nul, identifiant d'époque propre à l'hôte |
| 8 | `rkMarker` | 1..4096 octets, texte UTF-8 fourni par l'hôte |

Voir [PROTOCOL.md](PROTOCOL.md) et `src/lazdesk.serialization.pas` pour les
payloads communs. Un delta doit référencer la dernière séquence vidéo du
fichier. Un changement d'époque invalide la référence, le curseur et la
layout ; une nouvelle image complète est requise avant tout delta. Une
layout, si fournie, doit correspondre aux dimensions de la surface. Les
images complètes peuvent changer de codec si elles sont indépendantes ;
les deltas doivent utiliser le codec et la géométrie de leur base. Les
limites héritées sont de 16 777 216 pixels, 128 patches et un corps de delta
inférieur ou égal à 8 Mio - 8. La longueur des blocs est bornée à
`LDMaxEncodedBytes + 256` (128 Mio + 256), y compris la protection.

En v1, le même en-tête et la même longueur précèdent un corps `#1 +
PackEncoded` ou `#0` seul. Le nouveau reader normalise l'horloge des images
par rapport à la première, en bornant les éventuels reculs ; durée estimée
par la dernière image. L'ancien reader ne sait pas ouvrir LDREC002.
`CreateLegacyRecordingWriter` permet un export v1 image seule explicite.

## Protection et données d'entrée

Le mode protégé continue de sceller chaque bloc complet (type, temps,
payload) via `ILdProtector`. Le contexte authentifié est constitué des
25 octets d'en-tête et de l'ordinal u64 du bloc (premier = 0). Utiliser une
clé AES-256 aléatoire de 32 octets et un contexte fichier unique de 16 octets
avec `CreateAesGcmProtector`, comme dans `encrypted_recording`. Le lecteur
vérifie l'authentification aussi lors des accès indexés. Un fichier clair
n'a pas de MAC ; la validation structurelle ne garantit pas son intégrité.
Une fin explicite (`Finish`) est nécessaire, y compris si aucun bloc image
n'a été écrit ; un fichier interrompu est refusé.

`CreateSessionRecordingWriter` désactive les trois pistes d'entrées par
défaut : `rtMouse` (événements de contrôle, pas la forme du curseur),
`rtKeyboard` (touches virtuelles) et `rtText` (scalaires Unicode et receipts).
Toute tentative d'écriture d'une piste non activée renvoie `lsDenied`.
Le curseur indépendant et les images restent autorisés. Les entrées doivent
être fournies explicitement par l'application ; aucun hook global ni capture
automatique des entrées locales ou distantes n'est ajouté. Un receipt
représente une confirmation d'injection, pas une preuve d'action de
l'application cible. Les clics, touches et texte peuvent révéler des données
sensibles : consentement, opt-in, stockage protégé et politique de rétention
sont à la charge de l'intégrateur. Les mots de passe peuvent aussi apparaître
dans les pixels ou les marqueurs. Le lecteur ne réinjecte jamais les événements.

## API et navigation

- `CreateRecordingWriter` conserve l'interface `ILdRecordingWriter` / `ILdEncodedSink`
  mais écrit maintenant LDREC002. `CreateLegacyRecordingWriter` écrit LDREC001.
- `CreateSessionRecordingWriter(FileName, Tracks, Protector, FileContext)`
  donne `ILdSessionRecordingWriter`, avec `ElapsedMs`, `WriteEvent`,
  `ConsumeEncoded` et `Finish`. Le writer v2 implémente aussi `ILdCursorSink`
  (temps d'arrivée, via `Supports`). Exemple :

```pascal
W := CreateSessionRecordingWriter('session.ldrec');
Event := Default(TLdRecordEvent);
Event.Kind := rkCursor;
Event.TimeMs := W.ElapsedMs;
Event.Cursor := Cursor;
Require(W.WriteEvent(Event), 'cursor');
Require(W.Finish, 'finish');
```

- `OpenSessionRecording` expose `NextEvent`, `Rewind`, `BuildIndex`,
  `DurationMs`, `FormatVersion` et `SeekFrame`. `BuildIndex` lit et valide la
  structure de tous les blocs (pas leur décodage vidéo), garde leurs positions
  de keyframes, les ordinals nécessaires à l'AAD, et les positions du dernier
  curseur/layout de la même époque. L'index n'est pas écrit sur disque ; il
  est borné à un million d'images clés. La durée est connue après lecture de
  la fin ou indexation. La construction est synchrone et proportionnelle à
  la taille du fichier, avec des buffers temporaires bornés par bloc.
- `TLdRecordingPlayback` utilise cet index pour reconstruire l'état depuis la
  dernière image clé précédant le temps cible, puis applique les deltas et
  métadonnées jusqu'à ce temps. `Step` avance d'un bloc, `AdvanceTo` applique
  les événements dont le timestamp est atteint, `Seek` repositionne dans le
  temps. `Frame`, `Cursor`, `Layout` donnent l'état courant ; `OnEvent`
  expose les événements traités. `lsClosed` à la fin n'efface pas la dernière
  image. Le journal des entrées ne reconstitue pas les événements précédant
  le point de départ de la reconstruction lors d'un seek.
- `OpenRecording(...).Next` reste une API d'images encodées : elle saute les
  autres métadonnées, mais refuse les deltas (`lsUnsupported`) plutôt que de
  livrer une suite incomplète. `CreateRecordingCapture(OpenRecording(...))`
  reconstruit les deltas et renvoie les surfaces successives sans attendre
  l'horloge. Utiliser `TLdRecordingPlayback` pour une lecture temporisée.

## Exemples Lazarus

### Capture graphique du bureau réel (0.3.8)

Ouvrir `examples/session_capture.lpi` dans Lazarus après compilation des paquets
Core, Compat, Native, Codecs et LCL. Aucun réseau ni mORMot2 n'est requis.
Choisir un fichier `.ldrec` neuf, le backend (par défaut `auto`), le moniteur,
le codec et la cadence. Sur Windows/X11, l'indice 0 est le bureau virtuel ;
sur macOS c'est l'écran principal. Sous Wayland la surface est choisie dans
le portail système, pas dans la liste des écrans X11. Aucun repli synthétique.

Le JPEG Pascal est sélectionné par défaut (aucun TurboJPEG requis). JPEG auto,
RAW et RLE sont également proposés. La cadence par défaut est 5 FPS ; les
mises à jour différentielles utilisent les changements de tuiles de 128 px
et une image complète périodique lorsqu'une nouvelle capture est disponible.
Un changement de géométrie ou de révision exige une nouvelle image complète
et de nouvelles métadonnées. Le garde natif reste strict par défaut ; la
case d'autorisation d'une vérification indisponible ne permet que `lsUnsupported`.

« Start recording » ouvre le backend et les permissions, puis démarre un
compte à rebours (0/3/5/10 s, 3 s par défaut). Le temps LDREC commence après ce
compte à rebours. La fenêtre se minimise par défaut pour ne pas gêner la
capture ; utiliser ses applications habituelles, puis la restaurer pour
arrêter ou ajouter un marqueur. L'arrêt automatique est facultatif
(15/30/60/120 s). L'aperçu est désactivé par défaut pour éviter l'effet miroir ;
il peut être activé avant l'enregistrement. Si la fenêtre est minimisée,
l'aperçu n'est pas actualisé. Le fichier est publié seulement après `Finish`
et fermeture du writer ; un échec ou une interruption conserve le `.part`.
Une fermeture normale tente de finaliser le fichier. Si aucune image n'arrive
pendant 15 secondes, l'enregistrement est arrêté sans publication.

`TLdCaptureRecorder` (`lazdesk.recording.capture`) orchestre les images,
les deltas, la topologie, l'époque, le curseur indépendant et les marqueurs.
L'appelant fournit ses interfaces et garde la responsabilité du cycle de vie :

```pascal
Recorder := TLdCaptureRecorder.Create(Capture, Encoder, Writer,
  CursorProvider, True, False); // deltas, garde strict
try
  Status := Recorder.CaptureFrame(Frame);
  // lsAgain : pas de nouvelle image ; continuer le polling du curseur.
  Status := Recorder.SampleCursor;
  Require(Recorder.AddMarker('Demo step'), 'marker');
finally
  Recorder.Free;
end;
Require(Writer.Finish, 'finish');
```

L'exemple appelle ces méthodes depuis le même thread LCL, respecte les statuts
et échantillonne le curseur toutes les 33 ms nominales. Capture, compression
et écritures synchrones peuvent retarder le timer. Le curseur est enregistré
séparément quand le backend le fournit. Si intégré aux pixels, il n'existe
pas de piste distincte. Aucune interception du clavier, des clics ou du
presse-papiers global : les actions locales sont visibles par leurs effets
dans les images, pas sous forme d'événements d'injection. Le lecteur conserve
ses douze pistes ; les pistes d'entrée restent vides dans ces fichiers.
Le fichier est non chiffré : éviter toute donnée sensible à l'écran.

### Capture réelle et console

L'ancien exemple est conservé sous `examples/session_capture_cli.lpi` ; compiler
les paquets Core, Compat, Native et Codecs si nécessaire. Pour une démonstration sans vrai bureau ni
TurboJPEG, renseigner dans Exécuter > Paramètres d'exécution :

```
session.ldrec synthetic-dual 0 10 5 demo-events delta
```

Sans argument, le fichier `session.ldrec` est écrit avec curseur synthétique,
deux écrans et 10 s de vidéo JPEG Pascal, sans piste d'entrée. Les événements
`demo-events` sont entièrement fictifs, avec clic, touche, texte et receipt.
Les deltas sont optionnels et peuvent être remplacés par des frames complètes
si les dommages sont trop grands. La cadence est nominale, pas garantie. Pour un curseur natif séparé,
l’exemple tente également un échantillonnage indépendant toutes les 33 ms
quand une géométrie valide est connue ; la capture et l’encodage synchrones
peuvent retarder ce polling.
Pour capturer un bureau réel volontairement :

```
desktop.ldrec auto 0 30 5 delta
```

Le moniteur 0 sélectionne la surface autorisée par le backend. Le garde natif
est strict par défaut ; sur Linux placer `liblazdesk_session.so` près de
l'exécutable (ex. `sh vendor/lazdesk/native/session/build.sh examples` depuis
la racine). L'option `allow-unverified-session` ne tolère que `lsUnsupported`,
jamais un refus explicite. Aucune capture réelle de touches/clics locaux.
Certains backends incorporent le curseur à l'image, d'autres ne fournissent
pas de forme séparée ; dans ce cas il n'est pas possible de le masquer à la
lecture. Le programme ferme la capture et appelle `Finish` si elle réussit.

### Lecteur multipiste (0.3.7)

Ouvrir `examples/recording_viewer.lpi`, compiler Core, Compat, Codecs, LCL.
Paramètre : le chemin du fichier, ou utiliser le bouton Open. Après l'index
vidéo existant, le lecteur construit un second index `TLdRecordingTimeline`
(`lazdesk.recording.timeline.pas`, Core uniquement). Il contient des résumés
bornés, pas les images, et 512 cases temporelles par catégorie. Les types
LDREC ne changent pas : `rkInput` est réparti en cinq pistes. Le bloc de fin
n'est pas un événement joué. Les marqueurs de plus de 160 octets sont résumés
par leur longueur dans la liste. La limite est un million d'événements ;
au-delà, le lecteur refuse l'index plutôt que de tronquer silencieusement le
journal. Le lecteur de la bibliothèque reste utilisable séparément.

La vue des 12 pistes affiche les comptes et un curseur temporel commun ;
cliquer sur le temps pour naviguer, sur le libellé pour filtrer. La table
paginée affiche le type, l'heure relative et le détail, avec état joué/non
joué. « Played only » permet de montrer le préfixe de la session ; après un
seek les événements antérieurs sont considérés dans ce préfixe même si le
moteur a sauté directement à une image clé. « Next event » avance exactement
d'un bloc (y compris les timestamps identiques) ; un seek temporel inclut
tous les blocs de cet instant. « Prev. time » recule au temps précédent.
« Follow playback » suit le journal. Désactiver ce suivi pour parcourir les
pages. Le détail des touches, commits, receipts et marqueurs est masqué par
défaut ; il est révélé par « Reveal input / marker details ». Les images
peuvent néanmoins révéler des informations sensibles. Le lecteur graphique
ne lit encore que les fichiers non chiffrés ; l'API et `encrypted_recording`
restent utilisables avec un protecteur. Aucun événement n'est réinjecté.

Pour un petit fichier de démonstration indépendant du writer Pascal :

```
python tools/make_recording_fixture.py session-demo.ldrec
```

Ce générateur Python (bibliothèque standard) construit LDREC002 RAW avec
layout, curseur, delta, entrées fictives et marqueur. Ce n'est pas une
preuve d'exécution du lecteur Pascal.

## Limites / suite

Pas encore de branche d'enregistrement automatique dans `TLdRemoteServer` ou
`TLdRemoteClient`, de pistes audio/presse-papiers, de date UTC, d'index
persistant, de récupération après interruption, d'export AVI/MP4 ni de
compression temporelle inter-frame. L'indexation et le décodage du lecteur
exemple s'effectuent sur le thread LCL ; les gros fichiers peuvent bloquer
l'interface. L'index mémoire peut atteindre sa limite pour des captures
longues. Ce format expérimental n'est pas un format d'archivage certifié.


## Diagnostic d'un fichier refusé (0.3.6)

`Require` dans `lazdesk.core.pas` relaie les statuts ; ce n'est pas le
parseur du fichier. En cas d'échec de `BuildIndex`, le reader standard
expose `ILdRecordingDiagnostics.LastError` via `Supports`. Le numéro de bloc
et l'offset sont exprimés à partir de zéro, et le motif est conservé après
le rewind interne de l'index. Le viewer affiche le fichier concerné et le
motif dans une boîte de dialogue.

Sans recompiler, sur un fichier non chiffré fermé :

```bash
python tools/inspect_recording.py /chemin/session.ldrec
```

L'outil Python ne modifie pas le fichier et ne révèle pas les données clavier
ou le contenu des images. Il contrôle l'enveloppe et les métadonnées des
payloads, les timestamps, les références de delta et le terminateur ; il ne
décode pas la vidéo et ne vérifie pas l'authenticité. Un fichier protégé doit
être vérifié par le reader Pascal avec la clé et le protecteur adéquats.

Depuis 0.3.6, les exemples de capture (`session_capture`, `session_capture_cli`) et `preview_record` utilisent
un fichier `<nom>.ldrec.part` pendant l'écriture. Le nom final n'est publié
qu'après `Finish` et fermeture du writer. Une interruption conserve le
fichier partiel ; aucune réparation implicite n'est effectuée. Cette règle
est appliquée aux exemples, pas aux factories de la bibliothèque : les
applications embarquées doivent toujours appeler `Finish` et gérer leur
politique de publication. Les fichiers préexistants sont refusés par les
exemples (pas de garantie de réservation exclusive face à un autre writer
concurrent utilisant le même chemin).

## Curseurs XOR (0.3.9)

Le pixel BGRA `FF FF FF 00` désigne une inversion des canaux couleur sous
le curseur. L'alpha du fond est conservé. Le conteneur LDREC002 et sa
sérialisation restent identiques. Les lecteurs antérieurs à 0.3.9 peuvent
afficher ce pixel comme transparent. Les anciens enregistrements restent
lisibles ; un curseur historique déjà converti en noir ne peut être restauré.

## Enregistrement des sessions (0.4.1)

`CreateAsyncSessionRecorder` déporte encodage et écritures vers un worker FIFO borné (256 jobs, 128 Mio par défaut, incluant le job actif). Horodatages lors de la soumission ; `ILdRecordingFinishAt` permet de finaliser à l'instant de l'arrêt. En cas de saturation : `lsFull` persistant, fichier `.part` non finalisé, aucun succès trompeur. `SetRecorder` accepte un nouvel observateur en cours de session ; détacher (`nil`) avant Finish. Le viewer propose ces commandes à chaud. Le serveur CLI démarre l'enregistrement avant partage ; la bibliothèque autorise le rattachement dynamique. Les fichiers restent LDREC002, attribution des participants par marqueurs, pistes sensibles opt-in. Les receipts de raccourcis groupés sont des marqueurs de résultat. L'index et le lecteur graphique ne changent pas.
