# Choupiflix

App Flutter (Windows + Android) pour regarder à deux des films et séries Stremio/TorBox, en lecture synchronisée.
Le PC de l'hôte fait tourner le salon (serveur WebSocket) ; l'invitée s'y connecte via Tailscale.

## Dossiers

- `lib/main.dart` : démarrage. `lib/models.dart` : modèles partagés (média, état de lecture, sources).
- `lib/room_controller.dart` + `lib/room/` : le cerveau de l'app (une extension par sujet) : lecteur,
  connexion au salon, sources, pistes, jeu, mode test.
- `lib/room/youtube_room.dart` : YouTube à deux, à part des films (pendant une vidéo YouTube, `current` est vide).
- `lib/sync/` : le salon côté réseau : serveur (PC de l'hôte), client, protocole, synchro de lecture.
- `lib/game/` : jeu (règles, paris, boutique, stats, swipe, goûts) ; valeurs dans `game/config.dart`.
- `lib/services/` : briques sans écran (réglages, addons, TMDB, mises à jour, journal, petite fenêtre…).
  Ne dépend jamais de `sync/` ni de `ui/`.
- `lib/ui/` : les écrans, par sujet : `common/` (thème, composants), `app/` (coque, démarrage, mises à jour),
  `catalog/` (accueil, fiches, sources), `player/` (lecteur), `room/` (salon, discussion), `game/`,
  `swipe/`, `settings/`, `youtube/` (onglet YouTube, Windows seulement).
- `packages/youtube/` : tout le code YouTube (navigateur intégré, filtres uBlock). Il ne connaît rien de
  Choupiflix ; seul `lib/ui/youtube/youtube_tab.dart` l'importe. `essai_youtube/` : son app d'essai.
- `test/` : même rangement que `lib/` (`game/`, `room/`, `services/`, `sync/`, `ui/`), plus `rules/` (règles du code).
- `android/`, `windows/` : code natif (petite fenêtre, commandes de lecture, installeur des mises à jour).
- `docs/ARCHITECTURE.md` : fonctionnement technique détaillé.

## Où ranger un nouveau fichier

- Un écran ou un widget → `lib/ui/<sujet>/` ; partagé par plusieurs sujets → `lib/ui/common/`.
- De la logique liée au salon ou au lecteur → `lib/room/` ; au jeu → `lib/game/` ; le reste → `lib/services/`.
- Un message du salon → `lib/sync/` (augmenter `protocolVersion` seulement si un message change de forme).
- Son test → le dossier correspondant de `test/`.

## Commandes

```bash
export PATH=/home/user/flutter-sdk/bin:$PATH   # ou le Flutter installé
flutter pub get
flutter analyze                                # doit dire « No issues found! »
flutter test                                   # tous verts
dart format lib test                           # largeur 120 (analysis_options.yaml) ; la CI refuse un fichier mal formaté
flutter run -d windows                         # ou : flutter run (Android branché)
```

GitHub Actions construit et teste chaque branche ; seule `main` est publiée comme mise à jour.

## Règles

- Un sujet par branche, jamais de push direct sur `main`, toujours une PR.
- Un bug corrigé = un test qui échoue sans la correction.
- `lib/room/`, `lib/sync/` ou `room_controller.dart` modifiés → un test dans la branche (sinon la CI échoue),
  ou une ligne « Sans test : <raison> » dans un message de commit.
- À vérifier à chaque changement : seul / en salon, hôte / invitée, mode test, relais, reconnexion,
  pause, fin d'épisode, petite fenêtre.
- Le mode test ne lit et n'écrit jamais les vraies données.
- Aucune clé (TorBox, TMDB…) envoyée à l'invitée ou écrite au journal (`LinkSecrets.redact`).
- Pas de `catch (_) {}` sans commentaire qui le justifie.
- Un écran affiche ; la logique va dans `room/`, `game/` ou `services/`.
- Au-delà de 600 lignes, se demander si le fichier doit être découpé.
- La validation se fait côté serveur, sur le PC de l'hôte.
- Ne jamais changer sans raison : noms des fichiers de données, clés SharedPreferences, noms des
  MethodChannel, textes affichés. Ne jamais committer le keystore ni son mot de passe.
- Textes de l'app et commentaires en français.
- Les règles de rangement (qui dépend de qui) sont vérifiées par `test/rules/layers_test.dart`.
- Les fichiers d'uBlock (GPL) ne sont jamais ajoutés au dépôt : chaque appareil les télécharge.
