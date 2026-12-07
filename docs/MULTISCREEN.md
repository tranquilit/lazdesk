# Multi-écran (0.3.3)

## Périmètre

La sélection s'effectue côté viewer sur le bureau dont le partage a déjà été autorisé. Elle ne modifie pas la capture distante, les permissions ou le transport. Le flux complet reste transmis, même si un seul écran est affiché. La capture unique, le cache vidéo et le décodage sont communs aux fenêtres. La topologie est associée à une époque vidéo ; une disposition modifiée avec les mêmes écrans est resynchronisée. L'ajout/retrait d'un écran ou la révocation de la session restent terminaux pour le partage autorisé.

| Source | Description |
|---|---|
| Windows GDI/DXGI, X11 `--monitor=0` | Bureau virtuel et écrans physiques |
| Windows/X11, `--monitor=N` avec N > 0 | Uniquement l'écran autorisé |
| ScreenCaptureKit | Écran sélectionné |
| Wayland | Surface autorisée par le portail, sans topologie de moniteurs |
| `synthetic-dual` | Deux écrans 640 x 360, origine logique (-640,0) |
| Sources sans ILdCaptureLayout | Surface opaque |

Le worker de capture autonome n'expose pas encore de topologie native. Les limites de taille des images existantes ne changent pas. Le viewer autorise jusqu'à 16 fenêtres détachées (16 ressources de fenêtre par session).

## Recette IDE Lazarus

Recompiler les paquets et les projets serveur et viewer de la même version (sous-protocole `lazdesk-9`). Le bridge logind et le format des enregistrements restent inchangés.

```sh
./LazDeskServer --no-tls --bind=0.0.0.0 --backend=synthetic-dual --codec=raw --fps=15
```

Saisir SHARE, puis utiliser le token, RAW et Sans TLS dans le viewer. Ce mode non chiffré est destiné aux réseaux de test maîtrisés. La source synthétique ne contrôle pas un véritable bureau.

1. Vérifier la liste Bureau complet / écran 1 / écran 2 (origine négative pour le premier). Les deux moitiés du flux représentent les deux écrans.
2. Sélectionner chaque écran, redimensionner la fenêtre, vérifier le recadrage et les limites de l'image. Le flux reste commun.
3. Cliquer sur Fusion et cocher les écrans souhaités ; la disposition relative des écrans doit être conservée, les trous noirs ne doivent pas recevoir de clics.
4. Sélectionner un écran puis Détacher. La vue principale revient au bureau complet ; choisir ensuite un autre écran. Déplacer les fenêtres vers les écrans locaux voulus. F11 active/désactive le plein écran de la fenêtre ayant le focus. Fermer une fenêtre détachée la réintègre dans la vue principale. Ctrl+F11 reste transmis au bureau distant lorsque le contrôle est accordé.
5. Vérifier la fermeture et la reconnexion, la perte de focus lors d'un changement de fenêtre et la coalescence des rafraîchissements.
6. Répéter sur Windows et X11 avec `--monitor=0 --backend=auto --codec=jpeg --jpeg-backend=pascal --control` et les paramètres réseau/garde habituels. Vérifier clavier, souris, clics sur les bords des écrans, souris dans les zones masquées, écran à gauche ou au-dessus du principal, DPI et facteurs d'échelle différents.
7. Modifier la résolution ou la position d'un écran autorisé. Attendre la nouvelle image complète, vérifier les sélections et le contrôle. Ajouter ou retirer un écran : vérifier que le serveur arrête le partage comme auparavant.
8. Refaire la recette via TLS et OpenDirect. Comparer DIB Windows et import LCL avec `LAZDESK_RAW_IMAGE=0`.

Les tests Pascal et GUI n'ont pas été exécutés dans l'environnement de livraison. Les tests de la topologie, de la normalisation et des époques se trouvent dans `tests/test_core.lpr` ; les backends et widgetsets doivent être validés en réel.

## Suite P2

- Distribution autonome : proposer des modes de build portables, intégrer statiquement les bibliothèques facultatives lorsque possible, fournir les dépendances natives nécessaires selon OS/architecture, restaurer les recettes standalone et vérifier les licences.
- Profils par client : mesurer le réseau et partager un nombre borné de chaînes d'encodage (résolution, FPS, qualité) entre clients de capacités proches. Les caches et les références sont spécifiques aux profils. La transition doit imposer une nouvelle référence vidéo et préserver les coordonnées de contrôle.

## Evolution capture mutualisee

Le GUI permet maintenant de choisir un moniteur de preview et de l'appliquer au partage pendant les sessions. La source physique doit couvrir cette surface. La capture native multisurface et les grandes surfaces restent a traiter.
