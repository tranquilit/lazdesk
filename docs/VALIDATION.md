# Current delivery: 0.7.0-dev

See [SDK status](SDK-STATUS.md) and [validation log](validation-sdk-run.txt). Protocol 9 and LDREC002 are unchanged. `test_sdk_facade` and updated tunnel regression are supplied; compile and run before release.

# Historical delivery: 0.6.3-dev

See [implementation status](ROUTING-STATUS.md) and [validation log](validation-routing-run.txt). Protocol 9, LDREC002 and the original MIT license remain unchanged. Portable regressions are in `test_display_sets`; `routed_preview` is a Windows manual example. Compilation, native display/session tests and benchmark measurements remain required.

# Historical delivery: 0.6.2-dev

See [implementation status](RESOURCE-STATUS.md) and [validation log](validation-resource-run.txt).

# Historical delivery: 0.6.1-dev

See [implementation status](CONTINUATION-STATUS.md) and [validation log](validation-continuation-run.txt). Protocol 9 and LDREC002 are unchanged. The new SDK configuration and recording regression programs are wired into both `build.py test` and `build.py sdk`. The Pascal suite and native acceptance scenarios still require a toolchain.

# Historical delivery: 0.6.0-dev

See [implementation status](NEXT-STATUS.md) and [validation log](validation-next-run.txt). Protocol v9 requires both endpoints to be upgraded; LDREC002 is unchanged. Pascal and native tests are not executed in this delivery environment.

# Historical delivery: 0.5.0-dev

See [implementation status](REFACTOR-STATUS.md) and [actual validation log](validation-refactor-run.txt). The sections below describe prior snapshots. The Pascal and native application suites have not been executed for 0.5.0-dev.

# Validation et priorités - version 0.4.1

## Tranche 0.4.1 : recorder asynchrone, contexte natif et raccourcis

- Contrôle structurel : 46 unités, 116 fichiers Pascal, 564 références, 8 paquets, 18 paires LPI/LPR. 14 tests Python et 23 assertions C logind réussis. FPC et lazbuild absents ; tests Pascal et recettes natives non exécutés.
- `TestP1RemoteRecordingAndClipboard` vérifie maintenant attachement/détachement à chaud des deux recorders ; `TestAsyncRecorderOverflow` vérifie le refus de finaliser après saturation. `TestDesktopWorker` vérifie les threads propriétaires, le changement de révision et les durées. `TestSharedSession` ajoute les raccourcis invalides, refus sur touche maintenue, résultat complet et partiel.
- Recompiler les paquets et applications en v8. Tester `recorded_session.lpi` en répertoire vide, ouvrir les deux LDREC dans `recording_viewer` et vérifier les événements, les marqueurs et la durée. Tester ensuite `Demarrer REC`/`Arreter REC` sur une session active ; la connexion doit rester utilisable.
- Windows/X11 : tester le serveur `--async-capture --backend=auto --control --clipboard --stats`, avec consentement local. Vérifier capture, curseur, entrées, changement de résolution, déconnexion, révocation, comparaison des durées worker/poll. Ne pas traiter la latence native comme garantie ; les RPC peuvent bloquer.
- Avec deux contrôleurs, envoyer un raccourci groupé après libération des entrées. Maintenir une touche sur le second client : le premier doit recevoir `lsAgain` et zéro action appliquée. En cas d'échec partiel ne pas rejouer le raccourci. Vérifier qu'un token lecture seule ne peut pas envoyer de raccourcis.
- LDREC002 inchangé, protocole v8 incompatible avec v7. Wayland/macOS non raccordés au worker. Curseur système, hotplug et attribution structurée des participants restent ouverts.

## Tranche 0.3.9 : portage amont

- Contrôle structurel : 42 unités, 109 fichiers Pascal, 500 références,
  8 paquets, 15 paires LPI/LPR. 14 tests Python (10 LDREC, 4 contrats
  de sources amont) et 23 assertions C logind réussis. `build.py test`
  signale l'absence de fpc ; Lazarus absent. Tests Pascal ajoutés, non exécutés.
- `TestSharedInput`, `TestSharedSession`, `TestCursorInvert` et le scénario
  d'époque couvrent les références de touches/boutons, déconnexion,
  récupération, autorisation, contrôle initial désactivé et pixel XOR.
- Recette native (réseau isolé ou TLS vérifié) : lancer le serveur avec
  `--control --shared-control`, ouvrir deux viewers v7, activer le contrôle
  des deux, maintenir puis relâcher Ctrl dans A et B ; confirmer qu'un seul
  relâchement final est injecté. Refaire avec boutons souris, fermer A
  pendant que B maintient une touche, désactiver le contrôle puis le
  reprendre, tester la saisie Unicode et AltGr. Vérifier la révocation
  du partage et la resynchronisation du même bureau. Ne pas saisir de secrets.
- Refaire en mode exclusif, avec une seconde connexion initialement sans
  contrôle, puis libérer A et demander le contrôle dans B. Vérifier aussi
  qu'un token lecture seule ne permet jamais d'obtenir des droits d'entrée.
- Windows : tester le curseur de texte sur fonds clair/sombre et la lecture
  LDREC, détacher des écrans, déplacer/restaurer les fenêtres, glisser entre
  vues, relâcher hors fenêtre et rattacher pendant une interaction.
- Le retour après UAC et les raccourcis atomiques ne sont pas portés. Les
  tests ci-dessus sont des recettes à effectuer, pas des résultats constatés.

## Tranche 0.3.8 : capture graphique du bureau réel

- `TestCaptureRecorder` ajoute un scénario portable avec source et curseur
  déterministes : garde strict et exception unsupported-only, image complète,
  delta, curseur indépendant en l'absence de nouvelles images, géométrie et
  époque, marqueur, refus de garde, index et absence de pistes d'entrée.
  Test Pascal écrit mais non exécuté dans cet environnement.
- Recette IDE : ouvrir `session_capture.lpi` après reconstruction de Core,
  Compat, Native, Codecs, LCL. Choisir un fichier neuf, `auto`, un écran,
  JPEG Pascal, 5 FPS, deltas, 3 s de délai et 30 s d'arrêt automatique.
  Vérifier la minimisation, utiliser une vraie application (déplacer une
  fenêtre, faire défiler du texte, saisir du texte de test), puis attendre
  l'arrêt ou restaurer la fenêtre et arrêter manuellement. Ouvrir le fichier
  dans `recording_viewer.lpi`, contrôler vidéo, curseur si séparé, timeline,
  topologie et marqueurs. Les pistes d'injection doivent rester vides.
- Refaire en RAW/RLE, avec aperçu sur un autre moniteur, moniteur individuel,
  backend explicite, puis un second enregistrement après fermeture. Vérifier
  refus d'écrasement, annulation du compte à rebours, fermeture normale,
  absence d'image et révocation du garde ; l'échec laisse le `.part`.
  Sous Wayland tester le portail et le refus de permission ; sous macOS
  l'autorisation de capture. Aucun résultat de recette native ou LCL prétendu.
- Contrôle structurel : 41 unités, 108 fichiers Pascal, 496 références,
  8 paquets, 15 paires LPI/LPR. 10 tests Python de l'inspecteur et 23
  assertions C logind réussis. FPC/lazbuild absents ; aucune exécution Pascal.
- LDREC002 et protocole réseau v6 inchangés. Capture/encodage synchrones sur
  le thread propriétaire ; aperçu facultatif, pas de hook global ni injection.

## Tranche 0.3.7 : simulateur et lecteur multipiste

- `TestSessionRecording`, `TestMouseTimeline` et `TestIndependentRecordingFixture`
  vérifient l'index des événements, le nombre de pistes/blocs, les bins,
  les timestamps identiques dans leur ordre fichier, le préfixe, la lecture
  LDREC001 et le rejet d'un enregistrement invalide. Tests Pascal non exécutés.
- Contrôle structurel : 40 unités, 107 fichiers Pascal, 485 références, 8 paquets,
  15 paires LPI/LPR. 10 tests Python de l'inspecteur réussis ; le fichier de
  démonstration indépendant reste valide (16 blocs, 3000 ms). 23 assertions C
  logind réussies. FPC/lazbuild absents ; aucune validation graphique ni
  mesure de performance effectuée.
- Recette historique (simulateur v0.3.7, remplacé en 0.3.8) : ouvrir
  `session_capture.lpi`, choisir un nouveau fichier, activer clavier et Unicode, enregistrer 15-30 s. Tester un drag, le compteur,
  la molette, clic droit, saisir `.,/@` et des accents, ajouter un marqueur,
  puis arrêter. Vérifier la finalisation par `tools/inspect_recording.py`.
  Ouvrir le fichier dans `recording_viewer.lpi` et comparer les pistes, le
  journal, la position du curseur, la vidéo, la vitesse, le seek et le pas à
  pas (y compris un commit multi-caractères). Décocher la piste clavier/texte
  et refaire un fichier : les événements correspondants doivent être absents,
  sans prétendre masquer le texte visible dans les images. Tester aussi le
  fichier indépendant, un LDREC001, une sortie existante et une interruption.
- Le simulateur est local et ne nécessite ni réseau, ni backend natif.
  `session_capture_cli.lpi` garde la capture native et ses contrôles. Pas de
  changement du format LDREC ni du protocole réseau.

## Tranche 0.3.6 : diagnostic LDREC

- `python tests/test_recording_inspector.py` : 10 tests Python exécutés.
- Inspection indépendante du fichier de démonstration : 16 blocs, 3000 ms,
  métadonnées structurellement valides. Aucun décodage Pascal exécuté.
- `python tools/build.py test` génère désormais un fixture indépendant et le
  transmet au test Pascal, qui vérifie le seek, le delta, le curseur et la
  topologie. Les tests de diagnostic couvrent également un fichier sans fin,
  un bloc tronqué et un type inconnu. Non exécutés faute de FPC.
- La cause du fichier utilisateur refusé reste à déterminer ; son contenu
  n'a pas été fourni. Aucun contrôle de validité n'a été relâché.

## Tranche 0.3.5 : LDREC002

- `TestSessionRecording`: pistes d'entrée opt-in, delta, base incorrecte, horodatage décroissant, curseur/topologie restaurés lors du seek, époque, lecture LDREC001, API de capture et type inconnu. `TestRecording` couvre encore la fin tronquée.
- `test_mormot_crypto` ajoute la lecture indexée d'un enregistrement protégé et le refus d'un bloc altéré.
- Contrôle structurel : 39 unités, 105 fichiers Pascal, 472 références, 8 paquets, 14 paires LPI/LPR ; 23 assertions C logind réussies. FPC/lazbuild absents ; tests Pascal, GUI et capture native non exécutés.
- Recette : compiler `session_capture_cli.lpi` (renommé en 0.3.7) et `recording_viewer.lpi`, lancer `session.ldrec synthetic-dual 0 10 5 demo-events delta`, ouvrir le résultat, vérifier durée, pause, navigation, curseur, journal et ouverture d'un ancien fichier. Tester ensuite la capture réelle autorisée, une géométrie modifiée, le JPEG Pascal et l'API de chiffrement. Voir [RECORDING.md](RECORDING.md).

## Tranche 0.3.4 : projets d'exemple

- Correction du conflit `Enabled` / `TControl.Enabled` dans la déclaration et l'implémentation de `TLdView.SetViewport`. Protocole v6 et enregistrement inchangés.
- Treize paires `.lpr` / `.lpi` générées par `tools/gen_projects.py`, avec des chemins de sortie distincts. Voir [examples/README.md](../examples/README.md) pour les prérequis, manipulations et résultats attendus.
- Vérification structurelle du projet et des dépendances sur l'archive mORMot2 fournie. Le test C logind (23 assertions) passe encore ; aucun bridge natif n'a changé.
- `tools/build.py examples-ide` compile tous les projets depuis lazbuild ; `tools/build.py examples-smoke` compile/exécute les cinq démos console synthétiques indépendamment, sans écriture dans les sources, avec un délai maximal de 60 s par programme. Ces cibles n'ont pas pu être exécutées ici : FPC et lazbuild absents, échec de résolution DNS des dépôts Debian.
- Recette à effectuer : reconstruire `LazDeskLCL` et ses dépendants dans Lazarus ; ouvrir chaque `.lpi`, compiler et effectuer les essais décrits. Vérifier particulièrement les appels aux widgets LCL, les fichiers finalisés, les résultats des codecs et les deux rôles OpenDirect. Aucune mesure de performance ni validation graphique/réseau revendiquée.
- Aucun chantier P2 ni fonctionnalité du moteur supplémentaire introduit.


## Tranche 0.3.3 : multi-écran

- `TestDisplayLayout` : origines négatives, sérialisation, bornes, identifiants uniques, projection des rectangles et normalisation des clics, surface opaque.
- `TestDisplaySession` : topologie dans une session mémoire, changement de disposition à dimensions constantes, présentation différée, invalidation des entrées et reprise, isolation de la copie de la topologie.
- `TestDisplayMismatch` : fermeture sur incohérence entre la description et les pixels.
- Recette graphique et limites par plateforme : [MULTISCREEN.md](MULTISCREEN.md).
- Contrôle structurel des 39 unités et 8 paquets et test natif logind (23 assertions) réussis. FPC/Lazarus absents : tests Pascal et GUI non exécutés.

## Tranche 0.3.2 : JPEG logiciel et reprise du bureau

- `test_jpeg_fallback.lpr` : force l'encodeur et le décodeur FCL, vérifie une image RGB rouge de largeur impaire, les dimensions décodées et la parité des régions JPEG séquentielles et parallèles. La CI est configurée pour lancer ce test avant l'installation de TurboJPEG.
- `TestDesktopEpochTransfer` : transfert fragmenté ancien drainé après une nouvelle époque, ACK tardif non réutilisé comme base, refus des entrées périmées, reprise après image complète et présentation.
- `TestDesktopRecovery` : capture synthétique variable, worker asynchrone, révision, changement de dimensions, indisponibilité temporaire puis reprise et révocation terminale.
- Contrôle structurel : 39 unités nouvelles, 94 fichiers Pascal, 376 références et 8 paquets. Test C du bridge logind : 23 assertions réussies. Les tests Pascal (`test`, `jpeg-fallback`) ne sont pas exécutés : FPC absent. Pas de validation réelle DXGI/GDI, X11, Wayland ou LCL, ni de mesure CPU/mémoire du JPEG logiciel.

Recette : reconstruire les paquets et applications v5, tester `--codec=jpeg --jpeg-backend=pascal --jpeg-threads=1` sur une capture synthétique, puis sur un bureau autorisé. Vérifier la connexion d'un viewer JPEG, les couleurs, la saisie et le débit, puis répéter en auto avec/sans bibliothèque TurboJPEG. Sur Windows/X11, modifier la résolution du même moniteur en cours de partage : attendre la nouvelle image complète sans fermer la session, vérifier que les anciennes coordonnées ne déclenchent plus d'entrées. Tester les clients lents et les fragments en vol. L'ajout ou le retrait d'un écran, la révocation du garde et le changement de session doivent rester terminaux. Sur Windows, tester une erreur native DXGI avec `auto` et comparer au backend explicite `dxgi`. Ne pas considérer le fallback ou la reprise natifs comme validés avant ces essais. Le bridge C logind n'a pas changé.

## Tranche 0.3.1 : présentation et capture autonome

- `TestSurfacePool`: conservation de snapshots anciens lorsque les deux slots sont occupés, copie privée, réutilisation d'un slot avec seulement 3 octets copiés, reset de géométrie.
- `TestPooledCompositor`: rejet transactionnel d'un lot comprenant un rectangle invalide, conservation du snapshot et de la source, nouveau snapshot exact.
- `TestPresentationQueue`: accumulation des zones, perte de référence => full, retry après `lsAgain`, coalescence du curseur et nettoyage.
- `TestDeferredSession`: deux images acquittées avant toute présentation, seule la dernière est livrée au renderer.
- `TestCaptureWorker`: factory, Next et Close sur un thread dédié commun, premier Next non bloquant, fermeture et masquage des capacités d'entrée.

Recette manuelle (IDE Lazarus) :

1. Ouvrir les paquets du nouveau dossier, reconstruire `LazDeskCore`, `LazDeskLCL`, les dépendants et les projets. Exécuter `python tools/build.py test` puis `jpeg`, `ws` et `tunnel` selon les dépendances.
2. Lancer le serveur synthétique `--no-tls --backend=synthetic --codec=raw --fps=20 --async-capture` ; vérifier la connexion et la fermeture. Réessayer sans `--async-capture`. Pour le vrai bureau utiliser la commande habituelle (sans `--async-capture`).
3. Vérifier sur Windows (DIB) et Linux (bitmap LCL) les couleurs RGB/BGR, des mises à jour petites et dispersées, le déplacement/masquage du curseur aux bords, le redimensionnement du viewer, les deltas après un rafraîchissement complet et un client lent. Comparer avec `LAZDESK_RAW_IMAGE=0` et `LAZDESK_DEFER_PRESENTATION=0`. Ces variables sont lues côté viewer.
4. Mesurer cadence, latence de saisie, CPU, allocations et octets copiés en mode RAW/JPEG, notamment à haute résolution. Ne pas conclure à un gain mesuré à partir des seuls tests statiques.
5. Vérifier déconnexion et révocation pendant encodage/décodage et présentation. Le serveur de partage natif conserve ses appels sur le thread propriétaire ; le worker de capture autonome ne remplace pas le garde natif.

Résultats de livraison : contrôle structurel des 39 unités, 94 fichiers Pascal et 8 paquets réussi ; compilation C et 23 assertions du garde logind réussies. `tools/build.py test` s'arrête sur l'absence de `fpc`. Les tests Pascal, Windows DIB, widgetsets LCL, réseau et benchmarks ne sont pas validés.

Reste : capture native distante indépendante (affinité du contexte, annulation et partage de ressources), fenêtre de plusieurs mises à jour vidéo, presse-papiers automatique, suspension/reprise et multi-écran. Une mise à jour logique vidéo en vol demeure la règle ; la fenêtre de fragments reste identique à v0.3.0.

## Tranche 0.3.0 : moteur vidéo (P0/P1)

- `TestVersionedTiles` : deux bases différentes, reconstruction RAW exacte, snapshot immuable, budget de delta, déduplication des variantes, rafraîchissement statique, remise à zéro de génération. `TestAsyncSession` utilise désormais le cache et vérifie la révocation pendant la préparation asynchrone.
- `TestVideoFragments` : transport à petite limite, fenêtre saturée, offsets/longueur invalides, doublon, crédit anticipé, réassemblage exact. `TestLargeVideoSession` : image RAW 2048×1536 dépassant 8 Mio, boîte mémoire de deux messages, réassemblage, décodage worker et ACK final. `test_jpeg` : comparaison bit à bit de régions JPEG séquentielles et parallèles, répétition du pool, dimensions impaires et rejet d'une région invalide.
- Vérification structurelle : 35 unités, 90 fichiers Pascal/programmes, 360 références de dépendances et 8 paquets. Le bridge C logind compile ; les 23 assertions natives passent. Aucun compilateur FPC/Lazarus n'est installé : `build.py test` et `build.py jpeg` répondent `NOT RUN: missing executable fpc`. Les nouveaux tests Pascal sont donc des cas de recette, pas des tests réussis. Aucun benchmark réalisé.
- Recompiler le cœur, les codecs, le réseau et les applications dans un dossier propre ; v4 incompatible avec v3. Tester ensuite sur WebSocket et OpenDirect, 4K RAW/JPEG, client lent et autre client rapide, garde révoqué pendant un transfert, pertes de connexion et reprise explicite. Mesurer CPU, débit, latence et consommation mémoire avec `--jpeg-threads=1/3`, `--no-tile-cache`, `--full-frames`. Tester en particulier le rafraîchissement statique et la reprise des entrées. La mémoire maximale d'un corps réassemblé est 128 Mio + 35 octets ; en plus du cache, des images brutes et de plusieurs variantes de delta. Des mémoires de travail transitoires existent pendant la sérialisation et le décodage.
- Reste : fenêtre de plusieurs **mises à jour logiques** en vol (la v4 ne fenêtre que les fragments), worker de capture, rendu rapide/pool de surfaces, adaptation par profil, regroupement de régions, synchro presse-papiers, multi-écran, tests historiques et validation native. Les deltas restent limités à 8 Mio - 8 octets ; un dépassement utilise la Frame fragmentable. La limite de 16 777 216 pixels n'est pas relevée. Certains codecs natifs imposent des bornes plus strictes.

## Tranche P0 (0.2.9)

Contrôle structurel effectué ; aucune compilation Pascal dans cet environnement. Tests ajoutés pour les receipts partiels, la déduplication et le NACK dans test_core. Les workers et les comportements natifs restent à valider en exécution. Capture et rendu restent synchrones sur leur thread propriétaire, pas de fenêtre glissante ni fragmentation des grosses images. Synchronisation automatique du presse-papiers non réalisée. Les tests historiques restent à adapter. Protocole v3 incompatible avec v2.

## Stabilité des sessions et clavier Unicode (0.2.8)

- `TestControlBackpressure` simule un transport `lsAgain` puis `lsFull` : Accepted, heartbeat et réponse presse-papiers sont conservés et renvoyés dans l'ordre, sans vidéo avant Accepted. Un ACK ancien de 3 s entraîne la libération et la suspension des entrées, pas la fermeture de la session ; un nouvel ACK réactive les entrées. Les tests conservent les délais de communication, le contrôle des droits et la révocation.
- `TestUnicodeInput` vérifie ponctuation, accents, euro, scalaire supplémentaire, aller-retour de `ikText`, UTF-8 invalide et contrôles. `test_ws.lpr` ajoute une rafale de 70 événements texte avec serveur temporairement en pause, injecteur fictif, ordre des caractères et maintien de la session. Ces tests ne valident pas à eux seuls la saisie LCL et l'injection native.
- Recette : reconstruire tous les paquets dépendants de LazDeskCore puis les applications, vérifier le mode texte Unicode par défaut et le mode de touches virtuelles à distance. Tester AZERTY/QWERTY, Shift/AltGr, raccourcis, perte de focus, X11/Wayland/Windows/macOS et les caractères accentués. La distinction Ctrl+Alt/AltGr dépend du widgetset ; la prise en charge IME, les scancodes physiques et les capacités de chaque backend restent à vérifier.
- Rejouer les tests WS en clair et TLS, puis OpenDirect. Vérifier les diagnostics de saturation, fermeture distante, erreurs d'envoi, ACK et injection. Le protocole v2 et les options d'adresse/TLS/garde existantes restent inchangés. Aucune reprise automatique ; un vrai défaut réseau ou dépassement de limite peut encore fermer la session.
- Vérification structurelle et patch validés ; les 23 assertions C de logind et la compilation du bridge passent toujours. FPC et Lazarus absents : `tools/build.py test` et `tools/build.py ws` ne peuvent pas exécuter les tests Pascal. La cause exacte de la déconnexion observée par l'utilisateur reste à confirmer sur sa configuration.

## WebSocket non chiffré sur le réseau (0.2.7)

- `--no-tls` permet désormais les mêmes adresses d'écoute et de connexion que TLS. Les valeurs par défaut restent identiques (`127.0.0.1`, TLS activé). La politique `AllowUnprotected` du moteur de session reste explicite ; token et consentement inchangés.
- `test_ws.lpr` teste l'écoute loopback et wildcard, la classification non chiffrée du canal, les images, la combinaison avec un garde simulé `lsUnsupported`, les permissions explicites, l'injection fictive, le presse-papiers en mémoire et la révocation par `lsDenied`. Définir `LAZDESK_WS_TEST_HOST` avec une adresse IPv4 réelle de la machine de test pour vérifier le trajet non-loopback. Ports 18443 et 18445, plus 18444 en TLS facultatif. Aucun bureau ni périphérique réel n'est utilisé par ce test.
- Recette dans Lazarus : reconstruire LazDeskNetwork et les applications serveur et client. Démarrer `--no-tls --bind=0.0.0.0 --backend=synthetic --codec=jpeg`, saisir `SHARE` et connecter le viewer depuis une seconde machine, avec l'adresse IP réelle, le token, JPEG et la case Sans TLS. Vérifier aussi le refus d'un mauvais token. Refaire avec un bureau autorisé, `--allow-unverified-session --control --clipboard` si nécessaire, et confirmer que le refus natif explicite arrête le partage. Utiliser un réseau de test isolé. Le protocole et le bridge C ne changent pas.
- Validation de livraison : contrôle structurel et application du patch vérifiés ; compilation et tests Pascal non effectués faute de FPC/Lazarus. Les sections anciennes ci-dessous décrivent les politiques historiques, notamment les restrictions loopback supprimées en 0.2.7.


## Diagnostic WebSocket (0.2.6)

- Vérifier les erreurs TCP/TLS/Upgrade via le nouveau message du viewer, puis les motifs `Session:` côté serveur. Aucune transmission de token dans ces diagnostics.
- `python tools/build.py test` couvre également les refus d'un mauvais codec ou token et la conservation du motif côté client/serveur.
- `python tools/build.py ws --mormot /chemin/mORMot2-master --ws-tls localhost /chemin/cert.pem /chemin/key.pem /chemin/ca.pem` ajoute une vraie connexion TLS sur loopback aux tests en clair (sous Linux, certificats de test valides nécessaires).
- Vérifier sur Windows le mode CA explicite avec OpenSSL disponible et le mode CA vide via le magasin système. La sélection OpenSSL est globale au processus. Vérification de certificat conservée.
- Contrôle structurel effectué ; compilation et exécution Pascal non effectuées faute de FPC/Lazarus. Le motif exact de l'échec utilisateur reste inconnu.

## Vérification facultative avec les transports protégés (0.2.5)

- `--allow-unverified-session` est désormais accepté avec TLS et OpenDirect ; `--control` et `--clipboard` restent indépendants. La politique stricte par défaut, les secrets, le token, `SHARE`, les limites du mode en clair et l'exclusion mutuelle avec `--no-session-guard` sont conservés. Seul `lsUnsupported` est accepté en plus de `lsOk`. Le garde natif ne tolère pas la perte d'une session déjà vérifiée, et refuse une connexion X11 non identifiable ou remplacée.
- `TestUnverifiedSession` dans `test_core.lpr` vérifie tous les statuts, le refus strict, la transmission avec garde non vérifiable, l'absence d'augmentation des permissions et la révocation irréversible. `test_tunnel.lpr` ajoute un scénario OpenDirect avec garde simulé non vérifiable, image, entrée autorisée et révocation explicite. Ces tests nécessitent FPC.
- Recette : reconstruire le serveur et LazDeskNative dans Lazarus ; depuis la session XRDP non vérifiable, vérifier le refus sans option, puis tester `--cert=... --key=... --bind=0.0.0.0 --allow-unverified-session`. Vérifier l'avertissement, `SHARE`, l'authentification et la vue ; tester les droits séparément avec `--control` et `--clipboard`. Refaire la recette en mode `--relay=... --allow-unverified-session`, en vérifiant la négociation et les ports zéro. Un garde explicitement refusé ne doit pas permettre de partage. Tester l'arrêt avec Entrée. Ne pas supposer que le verrouillage ou la déconnexion provoquent une révocation quand le statut est inconnu.
- Résultats de livraison : contrôle structurel réussi (32 unités, 86 fichiers Pascal, 335 références, 8 paquets) et 23 assertions C du garde réussies. Les commandes `test` et `tunnel` n'ont pas été exécutées (`fpc` absent). La compilation et la recette TLS/OpenDirect restent à effectuer.
- Le bridge `liblazdesk_session.so`, le protocole et le format d'enregistrement ne changent pas. Le bridge existant continue d'être utilisé lorsqu'il est disponible. Les tests et l'exécution en XRDP restent nécessaires avant un déploiement de production.

## Désactivation explicite de logind (0.2.4)

- La politique par défaut de vérification des sessions reste inchangée. L'option `--no-session-guard` renseigne `TLdCaptureOptions.DisableSessionGuard`, réservée aux backends natifs Linux. Elle ne supprime pas l'interface `ILdDesktopGuard` : les vérifications de topologie, de connexion X11, de cycle de vie et de disponibilité du portail restent actives.
- Le bridge C et son ABI ne changent pas. Lorsqu'on désactive logind, la bibliothèque n'est pas chargée. Les contrôles de transport, de droits et de consentement restent inchangés. En 0.2.4, `--allow-unverified-session` était encore limité au loopback en lecture seule (restriction étendue aux canaux protégés en 0.2.5) et ne doit pas être combiné avec cette option.
- Un test supplémentaire dans `tests/test_x11.lpr` vérifie la valeur par défaut, la capture sans logind, le diagnostic de surcharge explicite, la fermeture et la révocation irréversible après réouverture du display X11. Exécution prévue via `python tools/build.py x11`, sous Xvfb.
- Recette manuelle : reconstruire les paquets et le serveur dans Lazarus ; vérifier le refus habituel sans option dans l'environnement XRDP concerné ; tester `--no-session-guard` en lecture seule avec `--no-tls` sur loopback, puis en TLS et dans le tunnel authentifié. Vérifier l'affichage de l'avertissement avant `SHARE`, le refus de mauvais tokens/secrets, l'arrêt avec Entrée et les restrictions inchangées du mode non chiffré. Ne pas considérer le verrouillage ou la déconnexion RDP comme une révocation fiable quand logind est désactivé. Les tests doivent rester supervisés.
- Windows et macOS : le serveur refuse explicitement `--no-session-guard`. Les sources synthétiques n'utilisent pas logind.
- Résultats de livraison : `tools/check_sources.py` passe (32 unités nouvelles, 86 fichiers Pascal, 334 références et 8 paquets) ; les 23 assertions C du garde strict et la compilation du bridge sont réussies. `tools/build.py x11` et `tools/build.py test` restent non exécutés (`fpc` absent). La nouvelle option n'a pas été compilée ni testée dans Lazarus ou sur une vraie session XRDP.

## Résolution de session Linux / XRDP (0.2.3)

- Le bridge natif est compilé avec `-Wall -Wextra -Werror`. Le test C `tests/test_session_linux.c` utilise les fonctions de production avec des réponses logind simulées : normalisation du DISPLAY, PID, XDG_SESSION_ID valide/obsolète, correspondance UID + DISPLAY, ambiguïté (même avec un candidat verrouillé), UID étranger, greeter, métadonnées absentes, PID contradictoire, état inactif/verrouillé/closing, perte de D-Bus, remplacement d'ID ou de timestamp, absence de fallback Wayland. Les 23 assertions de poll et les tests de parsing passent avec GCC et Clang AddressSanitizer/UndefinedBehaviorSanitizer.
- `python tools/build.py session` reconstruit le bridge dans `build/test_session_linux` et exécute le test C sans FPC ni session réelle. Le chargement de la bibliothèque produite et trois cycles open/poll/close avec la vraie libsystemd ont également réussi ; aucune session graphique correspondante n’existait dans cet environnement (état 0). La compilation Pascal et un test sur une véritable session XRDP restent à effectuer.
- La nouvelle résolution conserve le refus par défaut et la révocation irréversible du partage une fois vérifié. La correspondance de métadonnées logind n'est pas une preuve cryptographique d'identité du serveur X ; les tests doivent être réalisés dans une session de bureau de confiance. La surveillance reste périodique ; `LockedHint` est fourni par le bureau et la déconnexion RDP n'est pas garantie d'être visible pour logind.

Recette manuelle :

1. Recompiler le bridge `sh native/session/build.sh`, puis le projet serveur dans Lazarus (recompiler les unités). Vérifier que le nouveau `.so` est à côté de l'exécutable.
2. Depuis un terminal de la session XRDP, utiliser `./LazDeskServer --no-tls --backend=auto --codec=raw --fps=15` et saisir `SHARE`. Le diagnostic attendu contient `Verified logind session` et une source `PID`, `XDG_SESSION_ID + DISPLAY` ou `UID + DISPLAY`. Tester la vue seule avant le contrôle.
3. Si aucun candidat n'est trouvé, vérifier `echo "$DISPLAY"`, `loginctl list-sessions` et, pour la session concernée, `loginctl show-session <id> -p User -p Class -p Type -p Display -p State -p Active -p LockedHint`. Ne pas modifier artificiellement DISPLAY ou XDG_SESSION_ID pour contourner une absence de métadonnées.
4. Tester avec plusieurs sessions du même utilisateur (locale et RDP), verrouiller le bureau partagé et vérifier la révocation. Tester la fermeture/déconnexion XRDP et documenter les transitions réellement visibles de logind ; si elles ne sont pas fiables, ne pas considérer ce backend comme validé pour le partage distant.
5. Tester ensuite le mode tunnel sans `--allow-unverified-session`. Aucun changement de politique d'autorisation ou du protocole réseau n'est requis.

## Exemple de tunnel mORMot2 WebSocket (0.2.2)

- Sources basées sur les signatures exactes de `mormot.net.tunnel.pas`, `mormot.rest.http.client.pas`, `mormot.rest.http.server.pas` et le test `TNetworkProtocols.Tunnel` de l'archive mORMot2 fournie. Le relais reprend l'instance agent partagée et les consoles par session.
- `tools/check_sources.py --mormot ...` : 32 unités nouvelles, 86 fichiers Pascal/programmes, 329 références d'unités, 8 paquets ; chemins, dépendances et isolation du cœur vérifiés. La validation structurelle ne vérifie pas les types Pascal ou les interfaces à l'exécution.
- `tools/build.py tunnel --mormot ...` : non exécuté, compilateur `fpc` absent. Lazarus également indisponible. La recette et le test des ports zéro, du mauvais secret, de l'annulation, de la capture et des entrées fictives via WebSocket restent à exécuter. Voir [TUNNEL.md](TUNNEL.md).
- Le mode tunnel requiert le garde natif, des secrets indépendants et une nouvelle autorisation après la fermeture (depuis 0.2.4, la vérification logind seule peut être désactivée explicitement pour les essais Linux). Le relais de démonstration utilise un groupe de confiance ; il n'est pas destiné à Internet. La connexion GUI est synchrone ; test de charge, de déconnexion brutale et de concurrence des callbacks à effectuer.

## Correctif Linux et présentation (0.2.1)

- Reproduction native indépendante sous Xvfb : `XRRQueryVersion` suivi de `dlclose(libXrandr)` puis `XCloseDisplay` a produit un SIGSEGV (code 139). La fermeture avant déchargement a donné un code 0. Un second test C a effectué dix ouvertures/fermetures avec RandR et XFixes chargés jusqu'à la fin, sans erreur. Ce test valide le mécanisme de correction, **pas l'exécutable Pascal**.
- Le bridge logind C formaté a été construit avec `-Wall -Wextra -Werror`. Les symboles exportés sont présents ; l'ABI et trois cycles open/poll/close ont été vérifiés. La session de l'environnement de livraison était indéterminée (état 0), donc aucune session graphique réelle ni verrouillage n'a été validé.
- Les 81 fichiers Pascal/programmes d'origine et leur fichier d'inclusion ont été comparés lexicalement entre l'état corrigé et l'état formaté (chaînes, commentaires, directives et instructions identiques). Les onze fichiers natifs C/C++/Objective-C ont également conservé leurs tokens de code. Les scripts Python ont été réorganisés ; leurs syntaxes et les projets générés ont été vérifiés.
- Le contrôle structurel passe (30 unités nouvelles, 82 fichiers Pascal/programmes avec le nouveau test, 281 références vérifiées, 8 paquets). Les deux exécutables et les tests Pascal **restent à compiler/exécuter** ; `fpc` et `lazbuild` sont absents.

Recette : recompiler tous les paquets et applications depuis cette archive propre. Sur Linux, compiler le bridge avec `sh native/session/build.sh` et utiliser le serveur depuis `applications/server`. Tester le refus normal d'un garde inconnu, puis `--no-tls --allow-unverified-session` en lecture seule ; vérifier que l'arrêt n'entraîne plus d'Access Violation. L'option sans vérification n'autorise jamais un bureau explicitement interdit. Exécuter `python tools/build.py x11` (FPC, bibliothèques X11 et Xvfb requis) : le test ouvre/ferme plusieurs connexions isolées, interroge RandR et XFixes et vérifie la génération de connexion. Les suites de la version précédente restent à lancer.

## Historique 0.2.0

## Resultats reels

- Les applications 0.1.0 ont ete compilees par le demandeur, apres signalement de deux erreurs (`file` mot reserve, `Text` deja declare). Les corrections sont integrees dans 0.2.0.
- Le controle structurel de 0.2.0 reussit : 30 nouvelles unites, 81 fichiers Pascal/programmes, 276 references d'unites, 8 paquets, chemins XML valides, aucun cycle entre nouvelles unites, coeur isole, scripts Python valides. Ce controle ne constitue pas une compilation Pascal.
- Le bridge logind C herite a ete compile avec cc, -Wall -Wextra -Werror, et les symboles exportes ont ete verifies avec nm. Aucune session logind interactive reelle n'a ete testee.
- **FPC et Lazarus sont absents de l'environnement de livraison.** Le lancement de `python tools/build.py test` signale l'absence de `fpc`. Aucun des tests Pascal 0.2.0 n'a ete execute. Le fonctionnement et les performances de cette version ne sont pas certifies. Ne pas utiliser en production avant validation.

## Suites a lancer

| Commande | Tests attendus |
|---|---|
| `python tools/build.py test` | Coeur, enregistrement, droits, clients multiples, deltas, reconstruction transactionnelle, troncatures, curseur, revocation irreversible, adaptation deterministe |
| `python tools/build.py jpeg` | JPEG a largeur impaire et metadonnees invalides ; ajouter mesure de qualite des deltas |
| `python tools/build.py crypto --mormot <repertoire>` | Protection authentifiee et alterations |
| `python tools/build.py ws --mormot <repertoire>` | WS authentifie sans certificat sur loopback:18443 et wildcard:18445 ; ports libres, LAZDESK_WS_TEST_HOST facultatif |
| `python tools/build.py apps --mormot <repertoire>` | Recompilation des paquets et applications, nouveau protocole v2 |

## Recette manuelle (dans cet ordre)

1. Regenerer les paquets et recompiler coeur, serveur et viewer ensemble. Executer les suites ci-dessus avec FPC 3.2.2 et les verifications de bornes et debordements. Tester la source synthetique sans TLS. Verifier l'ecoute a l'adresse configuree (y compris hors loopback), le refus de token incorrect, les limites et le mode TLS par defaut. Tester WSS avec certificats valides et invalides et OpenDirect authentifie sur les deux roles.
2. Capture native en lecture seule, avec accord local. Windows GDI puis DXGI, Linux X11 puis Wayland, macOS uniquement dans les conditions de test explicites autorisees. Tester verrouillage, fermeture/changement de session, perte des droits, moniteurs ajoutes/enleves, DPI, origine negative, rotation, changement de resolution. Un partage revoque ne reprend pas automatiquement. Le garde est une mitigation, pas une preuve de securite ; les controles sont periodiques et les appels natifs peuvent bloquer. Si le garde est non verifiable, conserver le refus par defaut.
3. Tester deux captures GDI simultanees, fermeture de l'une sans impact sur l'autre, puis DXGI (le nombre d'instances effectives depend de l'OS et du pilote). Verifier ressources GDI, fuite de handles, contention, et non-regression du cache de curseur. Tester l'absence de DLL/bridge et la fermeture partielle en cas d'erreur. Les backends Linux/macOS restent exclusifs.
4. Comparer JPEG avec/sans `--full-frames` : bureau statique, texte qui defile, grandes modifications, client lent puis reprise, nouveaux clients, corruption/absence d'ACK, changement de qualite. Verifier que le curseur n'est ni duplique ni fige. Verifier la reconstruction JPEG et l'absence de mauvaise base. Mesurer CPU, latence, memoire et octets acceptes par transport (`Stats.VideoBytes` ne mesure pas les headers TLS/WS ni les retransmissions).
5. Uniquement apres validation de la vue et du garde, tester le controle et le presse-papiers avec consentement, perte de focus, revocation et deconnexion, puis verifier les touches/boutons relaches. La liberation ne doit jamais injecter dans un bureau verrouille/different ; elle peut echouer en cas de transition de session. Tester les races d'API natives, les acces concurrents, les limites et les entrees malformees.
6. Tester la cadence adaptative avec plusieurs clients, saturation puis retour a une connexion fluide. La politique actuelle utilise la congestion observee au niveau ACK/file, pas un estimateur de debit ou une regulation par client. Depuis v0.3.0, une Frame RAW/RLE supérieure à 8 Mio passe par la fragmentation v4 dans les limites du média ; JPEG ou une résolution adaptée restent préférables pour le débit. Un changement de qualite force une nouvelle image complete.

## Roadmap restante (ordre propose)

| Priorite | Chantier | Etat |
|---|---|---|
| P0 | Compilation et tests executables 0.3.9 sur FPC/Lazarus, puis WSS/OpenDirect | Bloquant ; outils absents ici |
| P0 | Validation reelle du garde Windows/Linux et permissions/lock ; garde macOS fiable | Implementation partielle, tests OS requis ; macOS non verifie |
| P1 | Deltas RAW/RLE/JPEG et curseur separe Windows/X11 | Sources presentes ; tests natifs, perf et codecs indispensables |
| P1 | Multi-instance natif | GDI/DXGI par instance ; X11, Wayland, SCK et autres ressources historiques a isoler |
| P1 | Adaptation dynamique | Premiere politique FPS/qualite JPEG et compteurs ; mesure debit/latence, hysteresis et profils par client a approfondir |
| P1 | Codecs temporels | Contrat encodeur/decoder stateful, IDR, reordonnancement, keyframe on demand, timestamps, reprise, compatibilite H264 bridge ; non realise |
| P2 | Negociation/reconnexion | Versions, codecs, capacites, session et reprise seulement apres nouvelle autorisation ; non realise |
| P2 | Buffers GPU, NV12, rendu plus efficient | Non realise |
| P2 | Enregistrement indexe et seek | LDREC002 : index d’images clés en mémoire et seek ; index persistant et validation réelle à faire |
| P2 | Clavier physique, Unicode, layouts, presse-papiers riche | Texte Unicode et mode VK restaurés en 0.2.8 ; tests natifs et scancodes physiques à poursuivre |
| P3 | CI multiplateforme, fuzzing, packaging statique, documentation et licences | A poursuivre |

La priorite est de valider la nouvelle version avant de construire les codecs temporels et la reconnexion sur ces contrats. Le protocole v7 est incompatible avec les versions précédentes ; aucune migration automatique des connexions. Les sources et tests fournis ne sont pas une certification.

## Evolution capture mutualisee

Pour la capture mutualisee: `python tools/build.py test` puis `python tools/build.py examples-smoke`. Voir `validation-sharing-run.txt` pour le resultat effectif de cette livraison; compiler ensuite les applications et le GUI sur la cible.

## Révision 0.4.1 : certificats et documentation

- Correction du placement de `FOnDiagnostic` dans `TLdRemoteServer` ; contrôle statique de la déclaration des champs ajouté à `tools/check_sources.py`.
- Tests Pascal ajoutés : certificats mutuels corrects, certificat de vérification incorrect dans chaque sens, signature manquante, signature unidirectionnelle et chargement de fichiers. À exécuter avec `python tools/build.py tunnel --mormot /chemin/mORMot2` ; ils n'ont pas été exécutés dans cet environnement.
- Voir `docs/validation-certificates-run.txt` pour les commandes et résultats réels. Protocole v8 inchangé ; ni FPC ni Lazarus disponibles. Site HTML hors ligne régénéré, build Material non validé.


## Correctif du guard Windows (console physique, 0.4.1)

La voie console ne doit plus appeler `WTSQuerySessionInformationW` ; aucune modification du cache, du contrôle après acquisition, de l'autorisation distante ou du protocole. Les tests de contrat Python ne remplacent pas les essais natifs suivants (à réaliser sur Windows, avec consentement local) :

| Scénario | Résultat attendu |
|---|---|
| GDI puis DXGI, console physique, capture seule puis preview et deux clients, avec ou sans worker | Images valides, aucune exception 1722 provenant de WindowsDesktopAccess/WTSQuerySessionInformationW pendant le fonctionnement stable |
| Console physique, TermService arrêté si la politique de la machine de test l'autorise | La capture locale ne dépend pas de cet appel RPC ; aucune activation RDP nécessaire |
| Win+L, bureau sécurisé UAC, changement d'utilisateur | Refus/invalidation du partage et aucune reprise automatique de la source révoquée |
| Session 0 ou desktop non interactif | Refus |
| RDP actif | WTSActive et contrôles du bureau requis ; la voie WTS reste présente |
| Déconnexion RDP, service WTS indisponible ou réponse non valide | Refus/invalidation ; ne pas accepter le seul succès de OpenInputDesktop |
| Attachement console modifié au cours du contrôle | Refus de la vérification si le changement est détecté par la seconde lecture |

Vérifier également la libération des entrées, les images déjà en file et la journalisation. La disparition des logs d'exception ne suffit pas à valider le garde. Les tests natifs et la compilation Pascal de ce correctif restent à effectuer.
