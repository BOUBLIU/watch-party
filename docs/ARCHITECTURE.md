# Choupiflix : architecture

Fonctionnement technique de l'app. Pour l'installer et s'en servir, voir le [README](../README.md) ; pour les
règles de travail, [CLAUDE.md](../CLAUDE.md).

## Développer

```bash
flutter pub get
flutter analyze         # doit dire « No issues found! »
flutter test            # synchro, salon, relais, liens sans clé, jeu, sauvegardes, écrans
dart format lib test    # largeur 120 (analysis_options.yaml) ; la CI refuse un fichier mal formaté
flutter run -d windows  # ou : flutter run (téléphone Android branché)
```

## Publication

GitHub Actions construit et teste l'APK et le zip à chaque push, sur toutes les branches, avec le numéro de build `github.run_number`. **Seule `main` est publiée** (une branche d'essai n'est jamais proposée comme mise à jour), une publication à la fois, et seulement si le commit est toujours le dernier de `main` et plus récent que la version en ligne. Elle publie `version.json` (build, empreintes, derniers commits) dans la release `latest`, en dernier. L'APK est signé avec la clé dont le contenu (base64) et le mot de passe sont dans les Secrets du dépôt `ANDROID_KEYSTORE_BASE64` et `ANDROID_KEYSTORE_PASSWORD` (alias `choupiflix`). **Garde une copie du keystore** : sans lui, il faudrait de nouveau tout désinstaller. Le protocole du salon a un numéro (`lib/sync/protocol.dart`), à augmenter seulement quand un message change de forme.

## Rangement du code

| Dossier / fichier | Rôle |
|---|---|
| `lib/main.dart` | Démarrage de l'app |
| `lib/models.dart` | Modèles partagés : média, état de lecture, sources, membres, messages |
| `lib/room_controller.dart` | Cerveau de l'app : lecteur, état partagé, correction de dérive. Découpé en extensions dans `lib/room/` |
| `lib/room/` | `playback` (ouvrir, lecture, pause, avance), `connection` (salon, reconnexion), `sources` (source de secours, épisode suivant), `tracks` (pistes, décalages, volume, commandes du système), `game_link` (jeu), `host_link` (sauvegardes, journal, sources et swipe hors ligne gardés chez l'hôte), `test_mode` |
| `lib/sync/sync_server.dart` | Serveur du salon (WebSocket `/ws` et relais `/stream`), intégré à l'app du PC de l'hôte |
| `lib/sync/sync_client.dart` | Connexion au salon et estimation du décalage d'horloge |
| `lib/sync/playback_sync.dart` | Recalage du lecteur sur l'état partagé (vitesse ±5 %, saut au-delà) |
| `lib/sync/host_services.dart` | Ce que le PC de l'hôte fait pour l'invitée : chercher les sources avec son addon, garder « Reprendre » / « Ma liste » et son journal |
| `lib/sync/protocol.dart` | Numéro du protocole du salon |
| `lib/services/addons.dart` | Protocole des addons Stremio (catalogue, métadonnées, sources, sous-titres) |
| `lib/services/source_picker.dart`, `episodes.dart` | Choix automatique de la meilleure source, source de remplacement, épisodes |
| `lib/services/secret_links.dart` | Liens sans clé : références, suivi des redirections, masquage dans le journal |
| `lib/services/room_code.dart` | Code du salon |
| `lib/services/library.dart` | Progression (« Reprendre ») et « Ma liste » |
| `lib/services/update.dart`, `windows_installer.dart` | Mises à jour : `version.json`, téléchargement vérifié, installation Android et Windows |
| `lib/services/pip.dart`, `media_controls.dart` | Petite fenêtre (Windows, Android) et commandes de lecture du système (Android) |
| `lib/services/swipe_sources.dart`, `meta_cache.dart`, `tmdb.dart` | Cartes du swipe, fiches TMDB (cache), X-Ray |
| `lib/game/` | Jeu : règles (`engine.dart`, `engine_stats.dart`), swipe (`swipe.dart`), algo de goût (`taste.dart`), données (`model.dart`), sauvegarde (`store.dart`), actions (`api.dart`), propositions de pacte à montrer (`pact_invites.dart`), lecture typée de la vue du jeu pour les écrans (`views.dart`, contrat vérifié par `test/game/views_test.dart`), valeurs (`config.dart`) |
| `lib/ui/common/` | Thème, composants et widgets partagés, couleur des affiches |
| `lib/ui/app/` | Coque (onglets), animation de lancement, premier lancement, bandeau du mode test, fenêtres de mise à jour |
| `lib/ui/catalog/` | Accueil, Films/Séries, fiche, choix des sources |
| `lib/ui/player/` | Lecteur (`player_page.dart`) et ses morceaux : barre de progression, épisode suivant, réglages, boutons, surimpressions, petite fenêtre PC (`pip_view.dart`), X-Ray |
| `lib/ui/room/` | Regarder ensemble, discussion |
| `lib/ui/game/` | Onglet « Nous » : frise, paris, boutique, pacte, stats, fin d'épisode |
| `lib/ui/swipe/`, `lib/ui/settings/` | Swipe, Réglages |
| `android/`, `windows/` | Code natif : petite fenêtre et commandes de lecture (`MainActivity.kt`), installeur, fenêtre Windows |
| `test/` | Même rangement que `lib/` : `game/`, `room/`, `services/`, `sync/`, `ui/` ; `rules/` vérifie les règles du code |

`lib/services/` ne dépend ni de `lib/sync/`, ni de `lib/room/`, ni de `lib/ui/` ; `lib/game/` ne dépend que de lui-même ; `lib/sync/` ne dépend ni de `lib/room/` ni de `lib/ui/`. Vérifié par `test/rules/layers_test.dart`.

## Protocole du salon

`hello` → `welcome{state, chat}`, puis `load` / `play` / `pause` / `seek` → `state` diffusé à tous. Il y a aussi `chat`, `reaction`, `status{buffering}` et `ping`/`pong` pour l'horloge. La position partagée vaut `position + (maintenant_serveur − updatedAt)` pendant la lecture.

Messages ajoutés depuis : `ready{version}` (vidéo ouverte : le salon démarre quand tout le monde l'est),
`nextCancel` et `nextHold` (compte à rebours de l'épisode suivant), `game` (jeu). Le numéro du protocole
(`lib/sync/protocol.dart`) n'augmente que quand un message change de forme ; deux appareils de numéros
différents refusent de se connecter.

## Clé TorBox et liens

- La liste des sources envoyée à l'invitée contient des références (`choupiflix-src:…`), pas les liens.
- Au lancement, le PC de l'hôte suit la redirection et ne partage que le lien final s'il ne contient aucune clé ;
  sinon l'invitée lit via le relais (`choupiflix-relay:`).
- Chaque appareil reçoit aussi la source d'origine telle qu'elle apparaît dans sa liste (`MediaInfo.origin`),
  pour reconnaître une source qui lâche.
- `Diag.log` masque les clés (`LinkSecrets.redact`).

## Données sur le PC de l'hôte

- `choupiflix-jeu.json` : le jeu. Une copie datée par jour dans `choupiflix-jeu-sauvegardes/` (7 gardées) ;
  fichier illisible mis de côté sous un nom daté. Le mode test utilise `choupiflix-jeu-test.json`, sans copie.
- `choupiflix-meta.json` : cache des fiches TMDB (30 jours, peut être supprimé).
- `choupiflix-sauvegarde-….json` : copie de « Reprendre » et « Ma liste » de chaque appareil.

## Mises à jour Windows

C'est la **nouvelle version qui s'installe elle-même** : décompressée dans `%TEMP%`, elle est lancée sans fenêtre, attend la fermeture de l'ancienne (et la ferme au bout de 30 s si elle reste bloquée, après avoir vérifié que c'est bien Choupiflix), garde une copie des seuls fichiers qu'elle remplace, copie, puis relance l'app en fenêtre visible. Si la copie échoue, l'ancienne version est remise en place. Pas de script PowerShell (ce type de script est souvent bloqué par les antivirus). Un fichier encore utilisé est mis de côté puis remplacé ; les restes, les dossiers décompressés et les téléchargements déjà installés sont nettoyés au démarrage suivant, sans jamais parcourir d'autres dossiers. Le journal est dans `%TEMP%\choupiflix-update.log` ; si l'installation échoue, la dernière tentative est recopiée dans le diagnostic au démarrage suivant (lignes « Mise à jour (installation) »).

## Onglet YouTube

Réglage `youtubeTab`, éteint par défaut. Pour regarder seul·e, ou à deux avec « Regarder ensemble ».

- **Séparation** : `packages/youtube` (navigateur, filtres, session) ne connaît rien de l'app. Seul
  `lib/ui/youtube/youtube_tab.dart` l'importe (vérifié par `test/rules/youtube_test.dart`).
- **Filtres** : trois parties d'uBlock Origin Lite, prises au même commit. Les scripts « main » tournent dans la page et
  retirent les pubs des réponses de YouTube. Les scripts « isolated » tournent dans un monde isolé et changent les
  scripts de YouTube avant leur départ (pubs collées dans la vidéo, lecture bloquée). Les listes « specific » disent
  quelles cartes sponsorisées masquer (`masquage.dart`). Le blocage réseau d'uBlock n'est pas repris.
- **Démarrage à la demande** : Flutter enregistre normalement tous les plugins au lancement. Ici,
  `windows/runner/youtube_plugin.cpp` garde celui du navigateur de côté et ne charge sa DLL (`/DELAYLOAD`) qu'à la
  première ouverture de l'onglet (canal `choupiflix/youtube`). Une fois chargé, il reste en mémoire jusqu'à la
  fermeture de l'app, mais quitter l'onglet ferme la page et les processus du navigateur.
- **Android** : le navigateur est celui du système (Android System WebView), qui ne démarre qu'avec la page. Il n'a pas
  de vrai monde isolé : tous les scripts d'uBlock tournent dans la page, sur `m.youtube.com`. Ses cookies sont
  communs à toute l'app, donc pas de YouTube en mode test. « Retour » quitte le plein écran, puis la page, puis
  l'onglet. App plus à l'écran : la page s'arrête et le salon se met en pause (`YoutubeRoom.away`).
- **Pannes** : WebView2 absent (ou navigateur d'Android trop ancien), plugin, filtres, connexion, plantage de la page ou du navigateur → un message et
  « Réessayer » dans l'onglet. Limite : un plantage du plugin lui-même (dans le processus de l'app) fermerait l'app.
- **Film** : tant que l'écran du lecteur est ouvert (`playerOpen`, dans `shell.dart`), tout reste en pause dans la page,
  pubs comprises. Elle ne repart pas toute seule après.
- **À deux** : le salon transporte un média `youtube:<identifiant>` (et un titre), vérifié par le serveur ; ni lien à
  chercher, ni relais. `lib/room/youtube_room.dart` pilote la page avec la même synchro que les films
  (`PlaybackSync`). `RoomController.current` est alors vide, ce qui met au repos sources, jeu et « Reprendre ».
  Une pub compte comme un chargement : l'autre attend. La page signale les gestes de la personne (un vrai clic ou une
  vraie touche juste avant) ; tout autre changement est corrigé par la synchro. À la fin, seul l'hôte enchaîne.
  Sans onglet (éteint), l'appareil se dit prêt tout de suite : personne ne l'attend.
- **Données** : dossier `youtube` à côté de celles de l'app (`youtube-test` en mode test) : `navigateur/` (cookies),
  `filtres.js`, `filtres.js.precedents` (version d'avant) et `filtres.js.ecartes` (version dont on est revenu, que la
  vérification quotidienne ne remet pas).

## Swipe : l'algo des cartes

Tout est calculé sur le PC de l'hôte, à chaque nouveau paquet (toutes les 12 h, après 30 nouveaux votes, ou quand il ne reste presque plus de cartes).

1. **Ce que chacun aime**, titre par titre, de −2 à +2 : note − 3 (5★ = +2), Oui +1, Non −1, Coup de cœur +2, moment préféré +0,5, abandon −0,5 (commencé ensemble, plus rien depuis 3 semaines).
2. **Fiches TMDB** de ces titres : genres, réalisateurs (créateurs pour une série), 5 acteurs principaux, 10 mots-clés, recommandations. Gardées 30 jours dans `choupiflix-meta.json`, à côté des données du jeu (ce n'est qu'un cache, on peut le supprimer).
3. **Profil de chacun** : un poids par genre, réalisateur, acteur, mot-clé = somme des signaux des titres où il apparaît ÷ (nombre de titres + 2). Un acteur croisé une fois compte moins qu'un réalisateur adoré cinq fois.
4. **Score d'un titre pour vous deux** = le score du **moins enthousiaste** des deux (pas de film qui plaît à l'un et fait fuir l'autre), plus un bonus de qualité (note TMDB), un bonus s'il est recommandé par plusieurs titres que vous avez aimés, et un bonus s'il est dans « Ma liste » de l'un de vous.
5. **Le paquet** : les 40 meilleurs, plus 10 cartes au hasard (1 sur 5) pour découvrir autre chose. Chaque carte dit pourquoi elle est là : « Parce que vous avez aimé X », « De Christopher Nolan », « Avec … », « Dans vos listes », « Pour changer un peu ».

Sans clé TMDB, l'algo apprend seulement vos genres préférés à partir des cartes. Tous les réglages (poids, bonus, seuils) sont dans `lib/game/config.dart` ; le calcul dans `lib/game/taste.dart` et `lib/game/swipe.dart`.
