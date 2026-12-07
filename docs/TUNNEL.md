# Exemple : prise en main distante par tunnel mORMot2 WebSocket

Le mode tunnel de LazDesk 0.2.2 utilise les classes `TTunnelRelay`,
`TTunnelLocalClient`, `TTunnelLocalServer` et `OpenDirect()` de mORMot2.
Il ne transporte pas du TCP/VNC : les messages binaires LazDesk v8 sont les
payloads OpenDirect. Il n'y a aucun listener TCP sur le poste partagé ni sur
le viewer, aucun port de forwarding et aucun serveur WebSocket LazDesk local.
Les deux extrémités établissent des connexions TCP sortantes (avec les ports
source éphémères ordinaires de l'OS) vers un seul port d'écoute sur le relais.

```text
 Poste partagé                     Relais                  Poste administrateur
 LazDeskServer              LazDeskRelay            LazDeskClient
 capture / injection              TTunnelRelay              affichage / saisie
 TLdRemoteServer                ITunnelAgent                TLdRemoteClient
 ILdTransport                   ITunnelConsole              ILdTransport
 TTunnelLocalClient  --- WS ---> écoute 8444 <--- WS ---   TTunnelLocalServer
           <=========== OpenDirect ECDHE + AES-GCM ===========>
           Port=0, Thread=nil                      Port=0, Thread=nil
```

Les flèches WS représentent les connexions sortantes, pas la direction des
messages (bidirectionnels). Le relais ne contient ni capture ni décodeur.

## Compilation

Utiliser l'archive mORMot2 fournie avec le projet, qui contient `OpenDirect`,
`WaitForHandshake`, `TunnelPrepare`, `TunnelAccept`, `TunnelCommit` et
`TunnelRollback`. Des versions plus anciennes peuvent ne pas avoir ces API.

```sh
python tools/build.py apps --mormot /chemin/mORMot2-master
```

Cette commande réenregistre les paquets et compile `LazDeskRelay`,
`LazDeskServer`, `LazDeskClient` et `local_preview`. Les trois premières
applications se trouvent respectivement sous `applications/relay`,
`applications/server` et `applications/client`. On peut également ouvrir les
`.lpi` correspondants dans Lazarus.

Pour le relais console seul (sans Lazarus/LCL ni backend natif) :

```sh
python tools/build.py relay --mormot /chemin/mORMot2-master
# exécutable dans build/LazDeskRelay/
```

## 1. Générer les deux secrets indépendants

Dans un environnement de test, utiliser deux valeurs aléatoires de 32 octets,
encodées en hexadécimal. Sous Linux, `openssl rand -hex 32` deux fois, ou
`LazDeskRelay --generate-secret` deux fois (sans démarrer le relais).
Ne pas réutiliser les exemples de mots de passe de mORMot2.

- `LAZDESK_RELAY_SECRET` : connu du relais, de l'agent et du viewer. Il sert au
  login REST `User` et permet de dériver une clé WebSocket distincte.
- `LAZDESK_TUNNEL_SECRET` : connu **uniquement** de l'agent et du viewer. Secret
  à renouveler pour chaque partage, transmis par un canal de confiance séparé
  du relais. Il authentifie les deux extrémités ECDHE et permet la protection
  AES-GCM des messages en transit. Le relais ne doit jamais le recevoir.
- Un token LazDesk différent, généré et affiché par l'agent après consentement,
  est demandé au viewer. Il circule à l'intérieur du tunnel et reste nécessaire.

Pour le test sur une machine Linux, définir les variables dans chaque terminal
avant de lancer le processus correspondant. Éviter l'historique du shell :
par exemple `read -rs LAZDESK_RELAY_SECRET; export LAZDESK_RELAY_SECRET` puis
Entrée après avoir collé la valeur, et de même pour `LAZDESK_TUNNEL_SECRET`.
Les variables d'environnement sont une commodité de démonstration, pas un
coffre de secrets. Sous PowerShell, `$env:LAZDESK_RELAY_SECRET = '...'` et
`$env:LAZDESK_TUNNEL_SECRET = '...'` avant de lancer les exécutables `.exe`.
Ne jamais inclure ces valeurs dans un dépôt, un journal ou une ligne de commande.

## 2. Démarrer le relais

Terminal A (seul `LAZDESK_RELAY_SECRET` est requis) :

```sh
cd applications/relay
./LazDeskRelay --port=8444
```

Par défaut, écoute uniquement sur `127.0.0.1:8444` pour une démonstration
locale. Pour une recette sur plusieurs machines, écouter sur l'adresse IP
du relais accessible depuis les deux postes, par exemple :

```sh
./LazDeskRelay --bind=192.168.1.10 --port=8444
```

Remplacer cette adresse d'exemple par l'adresse du relais. Autoriser le port
8444/TCP uniquement pour les postes de test sur le pare-feu du relais.
Ne pas exposer ce relais de démonstration à Internet ou à des utilisateurs
non fiables. Aucune ouverture de port entrant n'est requise chez l'agent ou
le viewer. Le relais ne conserve pas de base persistante ; les mots de passe
Admin/Supervisor par défaut sont remplacés par des valeurs aléatoires.

## 3. Démarrer l'agent de partage

Terminal B (les deux variables sont requises) :

```sh
cd applications/server
./LazDeskServer --relay=127.0.0.1 --relay-port=8444 \
  --backend=synthetic --codec=raw --fps=15
```

Saisir `SHARE` dans la console. L'agent affiche un ID de session du relais et
un token LazDesk. L'ID de routage public n'est pas un secret d'authentification.
Il est utilisable pendant la fenêtre d'attente de 120 secondes ; l'agent
vérifie son garde pendant l'attente et ferme le partage si l'opérateur annule.
L'ouverture cryptographique est limitée à 10 secondes par appel OpenDirect
(en plus des délais RPC). Entrée arrête le partage ; pendant la négociation
bloquante, l'annulation est prise en compte à son retour, avant d'envoyer
une image ou d'accepter une entrée.

Pour une capture native, commencer en lecture seule. Sous Linux, depuis la
racine du projet, compiler le garde logind :

```sh
sh native/session/build.sh
```

Le bridge doit être dans le répertoire de `LazDeskServer`. Depuis la version
0.2.3, une session X11/XRDP peut être identifiée même si le terminal n'est pas
rattaché à son scope logind, à condition que la correspondance UID + DISPLAY
soit unique et que la session soit active et non verrouillée. Depuis cette
session graphique :

```sh
cd applications/server
./LazDeskServer --relay=127.0.0.1 --relay-port=8444 \
  --backend=auto --codec=jpeg --fps=15
```

Pour plusieurs machines, `--relay` contient l'adresse du relais et non celle
de l'agent. Si la vérification de la session OS échoue, tester avec `synthetic`
avant de résoudre le problème logind. Depuis 0.2.5, `--allow-unverified-session`
est également accepté en mode tunnel. Le garde reste actif : seuls les états
non vérifiables (`lsUnsupported`) sont tolérés ; les refus explicites et la
perte d'une session déjà vérifiée restent bloquants. L'option s'applique
pendant l'attente du viewer, après le handshake et pendant le partage.
Le verrouillage ou la déconnexion peuvent rester indétectables lorsque la
session est non vérifiable. `--no-tls` reste refusé en mode tunnel.
Depuis 0.2.4, l'agent Linux peut utiliser explicitement
`--no-session-guard` pour un test supervisé sans logind (ni bridge C). Ce mode
ne garantit pas l'arrêt du partage lorsque le bureau est verrouillé ou que la
session RDP est déconnectée ; l'opérateur doit arrêter le partage avant de
quitter sa session. Le consentement `SHARE`, les secrets indépendants, le token,
le chiffrement OpenDirect et les contrôles natifs restants sont conservés.
Le tunnel n'a pas besoin de certificat TLS pour fonctionner.
La capture native doit être autorisée par l'OS. Après validation en lecture
seule, `--control` accorde clavier/souris et `--clipboard` le presse-papiers,
à condition que l'opérateur accepte le partage. Ne pas utiliser `--control`
avec la source synthétique (elle n'a pas d'injecteur physique).

## 4. Démarrer le viewer

Terminal C (les deux variables sont requises) :

```sh
cd applications/client
./LazDeskClient
```

1. Cocher `Tunnel mORMot2 (OpenDirect)` : le port par défaut passe à 8444,
   le certificat CA et l'option sans TLS sont désactivés.
2. Saisir l'adresse du relais, le port 8444 et l'ID de session de l'agent.
3. Saisir le token LazDesk affiché par l'agent ; choisir `RAW` pour le test
   synthétique ou `JPEG` pour le test natif ci-dessus.
4. Demander le contrôle seulement s'il est autorisé par l'agent.
5. Cliquer sur `Connexion`. Le statut actif doit afficher `OpenDirect ECDHE/GCM`.

Le viewer réutilise les événements d'entrée, le renderer LCL et les sessions
existantes. Il n'y a pas de client graphique spécifique au relais. Une session
est à usage unique dans cet exemple ; après fermeture, relancer l'agent,
confirmer de nouveau le partage et générer un nouveau secret de tunnel.

## 5. Intégration dans une application déjà connectée au relais

`lazdesk.transport.direct.OpenDirectTransport()` est indépendant de la création
des connexions WebSocket. L'hôte fournit un `TTunnelLocalClient` ou
`TTunnelLocalServer`, sa référence `ITunnelTransmit` conservée vivante, le
service `ITunnelAgent` / `ITunnelConsole`, la session et le secret partagé.
Le helper ouvre avec `[toEcdhe]`, vérifie le chiffrement et les deux ports zéro,
et retourne `ILdTransport`. L'hôte gère `TunnelPrepare` / `TunnelAccept`,
le handshake réciproque, `TunnelCommit` / `TunnelRollback` et la durée de vie.
Le helper historique `examples/direct_embedding.pas` délègue à cette fonction.

Avec le nouveau helper de plus haut niveau `TLdWebSocketTunnel` :

```pascal
// Agent, sur son thread propriétaire, après consentement de l'opérateur.
Link := TLdWebSocketTunnel.Create(RelayHost, '8444', RelaySecret, True);
try
  ID := Link.PrepareAgent;
  // Communiquer ID au viewer autorisé. Attendre en vérifiant le garde.
  if Link.WaitForPeer(10000) then
  begin
    Link.OpenAgent(TunnelSecret);
    Server.AddPeer(Link.Transport);
    // Boucle Server.Step tant que le garde, le partage et Link.Alive le permettent.
  end;
finally
  // Libérer les sessions/serveur avant leur connexion mORMot2 propriétaire.
  Server.Free;
  Link.Free;
end;
```

Le viewer crée le même objet avec `Agent=False`, appelle
`OpenConsole(ID, TunnelSecret)` puis passe `Link.Transport` à
`TLdRemoteClient.Create`. Le wrapper désactive l'auto-upgrade et la restauration
automatique des callbacks ; aucune reconnexion ne reprend un partage révoqué.
Les callbacks mORMot2 ne modifient pas directement le moteur ou la GUI : la
réception en clair est mise dans la boîte aux lettres bornée LazDesk.

## 6. Vérifications

```sh
python tools/build.py tunnel --mormot /chemin/mORMot2-master
```

Le test démarre un relais SOA WebSocket réel sur `127.0.0.1:18444` (port libre
nécessaire), ouvre les deux rôles `OpenDirect`, vérifie le canal authentifié,
les deux ports zéro, l'absence de thread de forwarding, la capture synthétique,
l'acquittement et l'injection fictive, la fermeture et la libération des
entrées. Il teste le mauvais secret de bout en bout, l'annulation avant
handshake et une nouvelle connexion après un échec. Aucun bureau réel n'est
capturé ni contrôlé par ce test. Le test est livré non exécuté (FPC absent).

Pour confirmer l'absence de listener sur les postes Linux :

```sh
ss -ltnp | grep LazDesk
ss -tnp | grep LazDesk
```

Le seul socket d'écoute attendu appartient à `LazDeskRelay`. Les deux
connexions établies doivent se diriger vers le relais, sur des ports source
éphémères. Une vérification équivalente est possible avec `netstat -ano` sous
Windows. Cette recette manuelle reste à effectuer.

## Limites et sécurité

- Le relais mORMot2 d'exemple utilise le WebSocket binaire chiffré par une clé
  partagée, sans TLS/X.509. Les messages OpenDirect sont chiffrés et authentifiés
  de bout en bout par ECDHE + AES-GCM et le secret indépendant ; la sécurité
  repose sur la génération et la distribution correctes de ce secret. Les
  métadonnées de connexion et l'ID de routage ne sont pas cachés au relais.
- Le relais peut interrompre ou retarder une session ; il ne doit pas être
  utilisé comme service public multi-tenant. Le modèle d'authentification
  partagé de cette démonstration ne fournit ni ACL par appareil ni quotas
  complets. En production, ajouter une identité par poste/utilisateur, une
  politique de routage, une limite de ressources et de sessions, TLS validé
  et une gestion appropriée des secrets. Aucun contournement des gardes natifs.
- Un agent de référence accepte une seule session de tunnel par consentement.
  Le moteur générique `TLdRemoteServer` conserve sa capacité multi-client ;
  une application hôte peut créer plusieurs tunnels distincts avec autorisation.
- LazDesk v4 conserve sa limite de 8 Mio par message et fragmente les grands
  corps vidéo sur OpenDirect. JPEG reste préférable pour le débit. Le format
  d’enregistrement ne change pas ; utiliser le même protocole v4 sur les deux extrémités.
- La négociation est synchrone dans le viewer de référence. Les délais sont
  bornés mais l'interface peut être bloquée pendant cette phase ; une interface
  de connexion asynchrone reste une amélioration à réaliser.
- Aucun test de compilation ou de réseau Pascal n'a été exécuté dans
  l'environnement de livraison. Les étapes ci-dessus sont la recette attendue,
  pas des résultats certifiés. Utiliser un réseau de test de confiance.

## Evolution capture mutualisee

Chaque tunnel OpenDirect conserve son proprietaire applicatif; associer son instance au PeerID de `TryAddPeer` et la liberer apres `RemovePeer` ou la disparition du peer. Le relay v8 est inchange.

## Authentification par certificats des extrémités

L'adaptateur `OpenDirectTransport` transmet les deux paramètres optionnels `SignCert` et `VerifyCert` (`ICryptCert`) à mORMot2. Ils sont également accessibles via `TLdWebSocketTunnel.OpenAgent` et `OpenConsole`. Le certificat de signature est local et contient la clé privée ; celui de vérification est le certificat public attendu du pair. Le secret du tunnel, le secret du relay et le token restent distincts et nécessaires. Le relay ne change pas.

Voir le [guide détaillé](../developer-docs/guides/tunnel-certificates.md) pour les paramètres, les formats, les variables d'environnement, le chargement à partir d'une PKI existante et la recette de test. L'authentification par certificat ne remplace pas la vérification TLS du relay, ni l'autorisation de partage du bureau.
