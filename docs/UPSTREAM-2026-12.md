# Audit amont et feuille de route LazDesk Next 0.3.9

## Périmètre et méthode

Comparaison octet par octet des fichiers des deux ZIP LazDesk fournis, puis inspection des diffs et des points d'intégration dans Next 0.3.8. Les identifiants sont ceux des commentaires des ZIP : c3b470d83882e12ebe2615390b322d2e4d0bacee (ancien), 1d7a619e9c2a05be569b01bd9438ad32753d21fd (nouveau). 228 à 231 fichiers, 21 modifiés, 3 ajoutés, aucun supprimé. Les répertoires ne sont pas comptés. Il ne s'agit pas d'une comparaison de tout l'historique Git. mORMot2 est la dépendance fournie séparément, non une nouvelle version amont.

## Changements effectifs et couverture dans Next

| Domaine | Changement amont | Next 0.3.9 |
|---|---|---|
| Contrôle | Suppression du contrôleur exclusif, ControlEnabled par client, comptage des touches/boutons, nettoyage par client | Arbitre portable opt-in, exclusif par défaut ; mêmes principes de première pression/dernière libération |
| Contrôle dynamique | Activation/désactivation sans reconnexion ; intention du client conservée | Hello v7 + ControlRequest/ControlState ; autorisation distincte de l'intention ; pas d'extension des droits déjà accordés |
| Entrées | Relâchements en échec réessayés, raccourcis atomiques sensibles aux touches tenues | Récupération native existante + arbitre ; raccourcis spéciaux atomiques et menu non portés |
| Pause du bureau | Contrôle redemandé lors du retour du même contexte ; refus de changement de session | Intention conservée pendant une époque vidéo ; refus du garde terminal. Reprise UAC/desktop sécurisé non portée |
| Presse-papiers | Opérations liées à ControlEnabled | Next conserve ses permissions indépendantes ; synchronisation automatique encore absente |
| Curseur Windows | Pixel XOR réservé, composition, création du curseur local natif | Extraction XOR et composition portable (y compris LDREC) ; pas de remplacement du curseur système local ni d'écho natif |
| Multi-écran | Redraw déplacement/restauration, z-order, drag entre vues, récupération MouseUp, nettoyage de capture | Invalidation et routage/capture dans le viewer Next ; recette native à faire |
| I18n | Libellés de contrôle et raccourcis revus, traduction fr/en | Next n'a pas encore de catalogue i18n complet |
| CLI | Texte d'aide reflétant le contrôle partagé | Nouvelle option explicite --shared-control avec --control |
| Licence | Nouveau fichier MIT | Reproduit dans vendor/lazdesk/LICENSE, pas de choix de licence pour tout le fork |
| mORMot2 | Nouveau test de contrat des verrous de file ; aucun changement du fichier transport amont | Surcharges TSynLocked / TObjectOSLock adaptées, garde de compilation ; source check uniquement |
| Vidéo/capture/codecs | Aucun diff dans les unités de capture, d'encodage ou de compression | Conserver les améliorations Next existantes |

Le nouveau test amont `test_mormot_queue_lock_compat.py` échoue sur l'archive qui le contient : les surcharges attendues ne sont pas présentes dans `server/kvm_transport.pas`. Le type de file mORMot2 fourni descend de TObjectOSLock. Il s'agit d'une incohérence entre le test et la source, et non d'une correction effective dans le snapshot. Le correctif Next adapte les surcharges sans remplacer sa politique de taille de file (16 Mio). Le test amont partagé référence aussi une recette `MANUAL_SHARED_CONTROL.md` absente de l'archive ; une recette Next est fournie dans VALIDATION.md.

## Inventaire complet des fichiers modifiés

| Fichier | Lignes ajoutées | Lignes supprimées |
|---|---:|---:|
| README.md | 2 | 0 |
| VIEWER_EMBEDDING.md | 1 | 1 |
| client/kvm_present_win.pas | 139 | 44 |
| client/kvm_view_form.pas | 98 | 49 |
| client/kvm_viewer_i18n.pas | 7 | 6 |
| client/languages/LazDeskClient.en.po | 17 | 12 |
| client/languages/LazDeskClient.fr.po | 17 | 12 |
| client/languages/LazDeskClient.po | 11 | 6 |
| server/kvm_inject_win.pas | 5 | 9 |
| server/kvm_server.pas | 129 | 61 |
| shared/kvm_cli.pas | 2 | 2 |
| shared/kvm_wire.pas | 26 | 1 |
| tests/MANUAL_MONITOR_FUSION.md | 1 | 1 |
| tests/test_client_autocontrol_startup.py | 2 | 2 |
| tests/test_clipboard_sources.py | 1 | 1 |
| tests/test_monitor_fusion_detach_sources.py | 28 | 1 |
| tests/test_p123_win_present.lpr | 47 | 1 |
| tests/test_security_network.py | 10 | 5 |
| tests/test_special_keys_menu.py | 6 | 11 |
| tests/test_viewer_i18n.py | 1 | 1 |
| tests/test_wire.lpr | 14 | 0 |

Nouveaux fichiers : `LICENSE`, `tests/test_mormot_queue_lock_compat.py`, `tests/test_shared_control_sources.py`.

## Roadmap révisée

Les statuts décrivent les sources, non une validation en conditions réelles. Préserver les interfaces indépendantes du réseau, de LCL et de l'OS. Ne pas réimporter TKvmServer ou TKvmViewForm en bloc. Les nouveaux tests doivent accompagner chaque chantier.

| Priorité | Chantier | État actuel | Critère de sortie |
|---|---|---|---|
| P0.1 | Compilation et régression native | Bloqué ici (FPC/Lazarus absents) | 18 exemples, 3 applications, paquets et tests FPC compilés ; Windows/X11, puis Wayland/macOS ; tests clavier AZERTY et multi-écran réels |
| P0.2 | Contrôle partagé, dynamique, libérations | Code 0.3.9 ; opt-in | Deux contrôleurs sur vrai bureau, Ctrl/AltGr, boutons, déconnexion et récupération native ; absence de touches coincées |
| P0.3 | Reprise sûre du même bureau | Partielle depuis 0.3.2 | Distinguer indisponibilité temporaire et changement d'identité ; autorisation révoquée terminale ; ACK frais avant contrôle ; UAC sans injection dans le bureau sécurisé |
| P0.4 | Transport et latence | Fragments à fenêtre de 3, ACK/NACK, files bornées | Mesurer congestion, débit et mémoire, tester perte/retard et multi-client ; récupérer les tests historiques ; faire évoluer les crédits vidéo sans casser les références |
| P1.1 | Enregistrement des vraies sessions | Observateurs asynchrones 0.4.1, attache/détache, LDREC002 et marqueurs de participant | Observateur de session non bloquant ; distinguer demandes et résultats, consentement et pistes sensibles opt-in, références vidéo valides ; test client/serveur ; aucun hook global |
| P1.2 | Presse-papiers | Synchronisation optionnelle 0.4.0, anti-écho, droits séparés | Synchronisation optionnelle, anti-écho, transactions, limites, gestion native crBusy ; tests X11 et Windows |
| P1.3 | Capture native dédiée | Proxy de contexte natif 0.4.1, Windows/X11 opt-in ; RPC encore synchrones | Contextes capture/curseur/garde/injection correctement possédés et arrêtés ; mesure latence et garde réévalué avant publication |
| P1.4 | Multi-écran et ergonomie | Vues, fusion, détachement ; répartition locale 0.4.0 ; raccourcis groupés v8 | Répartition locale, raccourcis atomiques, rendu curseur natif Windows si pertinent, ajout/retrait sûr d'écran, Wayland/macOS dans la limite du portail |
| P1.5 | Instrumentation et moteur vidéo | Tuiles versionnées, JPEG parallèle, pool, rendu partiel, mesures et regroupement horizontal 0.4.0, métriques worker/file 0.4.1 | Métriques capture/encodage/transport/décodage/rendu ; regroupement de régions, plusieurs lots logiques en vol après validation des références |
| P2.1 | Profils adaptatifs et codecs | FPS/qualité globaux ; JPEG Pascal disponible | Profils mutualisés par clients, résolution et négociation codecs, coordonnées correctes ; codec logiciel sans perte supplémentaire (SynLZ à étudier) |
| P2.2 | Distribution autonome | Linkage statique historique non raccordé | Builds et packages documentés par OS/architecture, dépendances facultatives, licences et CI |
| P2.3 | Vidéo standard et lecteur | LDREC002, index en mémoire, GUI claire uniquement | AVI/MJPEG portable, export MP4 facultatif via FFmpeg, lecture chiffrée, indexation/seek asynchrones et index persistant |

Ordre recommandé : valider P0 avant de multiplier les fonctionnalités. Placer l'enregistrement de session devant les profils adaptatifs. Ne pas confondre capture vidéo locale (déjà disponible) et enregistrement des événements de prise en main (observateur optionnel depuis 0.4.0). Les frappes locales globales ne font pas partie de cette feuille de route.

## Décisions de la tranche

- Mode exclusif par défaut pour compatibilité des intégrations. En mode partagé, un seul pointeur physique ; les modificateurs restent partagés au niveau du système et des actions concurrentes peuvent interférer. En cas d'erreur native, libération globale de sécurité et invalidation des états logiques, sans rejouer les entrées.
- Autorisation de presse-papiers indépendante, contrairement à la nouvelle politique de LazDesk original. Aucun changement de TLS, OpenDirect ou de garde Linux.
- Reprise sur refus du garde non implémentée : ne pas traiter un refus de sécurité comme un changement de résolution. Protocole réseau v8 incompatible avec v7 ; LDREC002 inchangé, ancien lecteur susceptible d'ignorer le marqueur XOR.
- Les tests Python de sources ne prouvent pas la compilation Pascal. Les scénarios réels Windows, LCL et multi-client restent à exécuter. Ne pas considérer cette tranche comme une parité complète.
