# Essai YouTube (partie 1) : plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** une app Windows d'essai qui ouvre une page YouTube normale avec les filtres uBlock, et compte ce qui casse.

**Architecture:** logique testable sans écran (lien, filtres, suivi, journal), une vue web qui l'utilise, un écran.
GitHub Actions teste sous Linux, puis compile et vérifie l'injection sous Windows.

**Tech Stack:** Flutter 3.50.1, `flutter_inappwebview` 6.2.0-beta.3, `http`, `path_provider`.

**Spec:** `docs/superpowers/specs/2026-12-28-essai-youtube-design.md`

## Global Constraints

- Tout dans `essai_youtube/` ; branche jamais fusionnée dans `main`, pas de PR.
- Aucun fichier uBlock (GPL) dans le dépôt ni dans le zip : téléchargés par l'app.
- Ordre d'assemblage : `scriptlet-begin.js`, `ublock-filters.js`, `scriptlet-end.js`, même commit, même identifiant.
- Injection au début du document, monde `page`, cadre principal seulement.
- Textes et commentaires en français ; pas de `catch (_) {}` sans justification.
- Hors sujet : commander la vidéo, synchro, Android, mise à jour quotidienne.

## Review Focus

- Pas de réseau au premier lancement : message clair et « Réessayer », jamais de page ouverte sans filtre (tâche 1).
- Téléchargement coupé ou identifiants différents : les filtres déjà gardés restent en place (tâche 1).
- Lecture automatique refusée par la vue web : vidéo chargée mais en pause, à ne pas compter en échec (tâche 2).
- Passage d'une vidéo à l'autre dans la page, sans rechargement : chaque vidéo comptée une fois (tâche 2).
- Message inattendu venu du code de YouTube : ignoré (tâche 2).

### Task 1: Lien et filtres

**Files:** Create `lib/lien_youtube.dart`, `lib/filtres.dart` ; Test `test/lien_youtube_test.dart`, `test/filtres_test.dart`

**Interfaces:** Produces
`String? idVideo(String texte)` ; `Uri pageVideo(String id)` ;
`class Filtres { final String commit; final String script; }` ;
`String assembler(String debut, String filtres, String fin)` (lève `FiltresInvalides`) ;
`class DepotFiltres(File fichier, http.Client client) { Future<Filtres?> lire(); Future<Filtres> telecharger(); }`

- [ ] Tests : liens `watch?v=`, `youtu.be/`, `shorts/`, `live/`, identifiant seul, texte quelconque → `null`, `youtube.com.pirate.fr` → `null`
- [ ] Tests : ordre d'assemblage ; identifiants différents → `FiltresInvalides` ; les trois adresses portent le commit lu ; erreur 404 → anciens filtres intacts ; `lire()` après `telecharger()` rend la même chose ; fichier abîmé → `null`
- [ ] Échec constaté, code, succès constaté, commit

### Task 2: Suivi et journal

**Files:** Create `lib/observation.dart`, `lib/suivi.dart`, `lib/journal.dart` ; Test `test/suivi_test.dart`, `test/journal_test.dart`

**Interfaces:** Produces
`sealed class Observation` : `VideoOuverte(id)`, `VideoPrete(id)`, `PubVue(id)`, `ErreurVideo(id, raison)` ;
`Observation? lireObservation(List<dynamic> args)` ; `const scriptObservation` (JS) ;
`class Suivi(void Function(String type, String id, [String? detail]) noter, {Duration delai = 20 s}) { void recevoir(Observation); void dispose(); }` ;
`class Journal(File) { void noter(type, id, [detail]); Bilan bilan(); }` ; `Bilan { int videos, pubs, echecs; }`

- [ ] Tests : prête avant 20 s → aucun échec ; rien en 20 s → un échec ; erreur → un seul échec ; deux vidéos → deux ouvertures ; même vidéo répétée → une ; pub notée ; messages malformés → `null` ; bilan relu depuis le fichier
- [ ] Échec constaté, code, succès constaté, commit
- [ ] Script d'observation essayé dans Chromium sur une fausse page (pub, erreur, changement de vidéo)

### Task 3: Vue web et écran

**Files:** Create `lib/vue_web.dart` ; Modify `lib/main.dart` ; Test `test/ecran_test.dart`

**Interfaces:** Consumes tâches 1 et 2. Produces
`List<UserScript> scriptsPage(String filtres)` ; `Future<WebViewEnvironment?> environnement(String dossier)`

- [ ] Tests d'écran : téléchargement raté → message + « Réessayer » ; lien invalide → message ; lien valide → identifiant transmis
- [ ] Échec constaté, code, succès constaté, `flutter analyze` propre, commit

### Task 4: Compilation Windows

**Files:** Create `.github/workflows/essai-youtube.yml`, `integration_test/injection_test.dart`, `README.md` ; Modify `analysis_options.yaml` (racine : exclure `essai_youtube/**`)

- [ ] Test d'intégration sous Windows : un script injecté par `scriptsPage` est vu par le premier script d'une page locale
- [ ] Tests, analyse, compilation, zip `essai-youtube-windows`
- [ ] Push, résultat de la CI constaté
