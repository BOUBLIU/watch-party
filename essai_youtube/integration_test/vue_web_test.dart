import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:youtube/youtube.dart';

/// Version des filtres donnée par la CI : GitHub refuse souvent cette question à ses propres machines (403).
const _versionFiltres = String.fromEnvironment('VERSION_FILTRES');

class _ClientFiltres extends http.BaseClient {
  final _vrai = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest requete) async =>
      requete.url.host == 'api.github.com' && _versionFiltres.isNotEmpty
      ? http.StreamedResponse(Stream.value(_versionFiltres.codeUnits), 200)
      : _vrai.send(requete);
}

/// Garde de quoi interroger la page, pour expliquer un échec.
class _Temoin extends LecteurYoutube {
  Future<Object?> Function(String js)? demander;
  final mesures = <String>[];
  @override
  void brancher(Future<Object?> Function(String js) executer, {Object? page}) {
    demander = executer;
    super.brancher(executer, page: page);
  }

  @override
  void recevoir(EtatLecture e) {
    mesures.add('${e.date % 100000}:${e.position.toStringAsFixed(3)}');
    super.recevoir(e);
  }
}

/// À lancer sous Windows ou Android : vérifie le vrai navigateur intégré.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dossier;
  late Navigateur web;

  setUpAll(() async {
    dossier = Directory.systemTemp.createTempSync('essai_youtube');
    web = (await Navigateur.creer('${dossier.path}/navigateur'))!;
  });

  testWidgets('le script passe avant ceux de la page, dans la page', (t) async {
    final serveur = await HttpServer.bind('localhost', 0);
    final vu = Completer<String>();
    serveur.listen((r) {
      if (r.uri.path == '/vu') vu.complete(r.uri.query);
      r.response.headers.contentType = ContentType.html;
      r.response.write(
        r.uri.path == '/vu'
            ? ''
            : '<html><body><script>fetch("/vu?" + (window.marque || "rien"));</script></body></html>',
      );
      r.response.close();
    });
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          navigateur: web,
          filtres: Filtres('essai', 'window.marque = "avant";'),
          demande: (id: null, numero: 1),
          site: 'http://localhost:${serveur.port}',
        ),
      ),
    );
    expect(await vu.future.timeout(const Duration(seconds: 60)), 'avant');
    await t.pumpWidget(const SizedBox());
    await serveur.close(force: true);
  });

  testWidgets('le monde isolé : change un script de la page avant qu\'il parte, et masque un élément', (t) async {
    final serveur = await HttpServer.bind('localhost', 0);
    final vu = Completer<String>();
    serveur.listen((r) {
      if (r.uri.path == '/vu') vu.complete(r.uri.query);
      // Comme YouTube : la page elle-même n'a pas le droit de changer un script.
      r.response.headers.set('content-security-policy', "require-trusted-types-for 'script'");
      r.response.headers.contentType = ContentType.html;
      r.response.write(
        r.uri.path == '/vu'
            ? ''
            : '<html><body><p class="pub">pub</p><p id="film">film</p><script>window.etat = "origine";</script>'
                  '<script>const v = (s) => document.querySelector(s).getClientRects().length;'
                  'fetch("/vu?" + window.etat + "-" + v(".pub") + "-" + v("#film") + "-" + typeof window.cache);'
                  '</script></body></html>',
      );
      r.response.close();
    });
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          navigateur: web,
          filtres: Filtres(
            'essai',
            '/* rien */',
            isole: """window.cache = 1; ${scriptMasquage(['.pub'])}
new MutationObserver((l) => l.forEach((m) => m.addedNodes.forEach((n) => {
  if (n.nodeName === 'SCRIPT' && n.textContent.includes('origine')) {
    n.textContent = trustedTypes.createPolicy('essai', {createScript: (s) => s}).createScript('window.etat = "change";');
  }
}))).observe(document, {childList: true, subtree: true});""",
          ),
          demande: (id: null, numero: 1),
          site: 'http://localhost:${serveur.port}',
        ),
      ),
    );
    // Script changé à temps, pub masquée, film visible, et rien de tout ça vu par la page
    // (sauf sous Android, où il n'y a pas de vrai monde isolé).
    final cache = Platform.isAndroid ? 'number' : 'undefined';
    expect(await vu.future.timeout(const Duration(seconds: 60)), 'change-0-1-$cache');
    await t.pumpWidget(const SizedBox());
    await serveur.close(force: true);
  });

  testWidgets('la vidéo obéit à l\'app, sans aucun clic', (t) async {
    final page = await rootBundle.loadString('test/pages/fausse_page.html');
    final serveur = await HttpServer.bind('localhost', 0);
    serveur.listen((r) {
      r.response.headers.contentType = ContentType.html;
      r.response.write(page);
      r.response.close();
    });
    final lecteur = _Temoin();
    final suspendu = ValueNotifier(false);
    final suivi = Suivi((_, _, [_]) {});
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          navigateur: web,
          filtres: Filtres('essai', '/* pas de filtres sur la fausse page */'),
          demande: (id: 'aqz-KE-bpKQ', numero: 1),
          suivi: suivi,
          lecteur: lecteur,
          suspendu: suspendu,
          site: 'http://localhost:${serveur.port}',
        ),
      ),
    );
    Future<void> attendre(String quoi, bool Function() vrai) async {
      final limite = DateTime.now().add(const Duration(seconds: 30));
      while (!vrai()) {
        if (DateTime.now().isAfter(limite)) fail('Toujours pas : $quoi');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    Future<void> pendant(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

    await attendre('vidéo prête', () => lecteur.duration > 0 && !lecteur.buffering);
    expect(lecteur.videoId, 'aqz-KE-bpKQ');
    await lecteur.play();
    await attendre('lecture', () => lecteur.playing && lecteur.position > 1);
    await lecteur.seek(30);
    expect(lecteur.position, closeTo(30, 0.5));
    await attendre('avance finie', () => !lecteur.buffering);
    await lecteur.setRate(1.05);
    // Le téléphone simulé, sans sortie son, s'arrête une demi-seconde en changeant de vitesse. La mesure
    // porte sur les 10 dernières secondes : on attend que cet arrêt en sorte.
    await pendant(Platform.isAndroid ? 13000 : 3000);
    expect(lecteur.rate, closeTo(1.05, 0.001));
    debugPrint('RÉSULTAT MESURES : ${lecteur.mesures.reversed.take(24).toList().reversed.join(' ')}');
    debugPrint('RÉSULTAT ESTIMATION : écart max ${((lecteur.ecartEstimation ?? -1) * 1000).round()} ms');
    // Ce que vise la synchro de Choupiflix (PlaybackSync.toleranceS).
    expect(lecteur.ecartEstimation, isNotNull);
    expect(lecteur.ecartEstimation, lessThan(0.04));
    await lecteur.pause();
    final arret = lecteur.position;
    await pendant(1000);
    expect(lecteur.playing, isFalse);
    expect(lecteur.position, closeTo(arret, 0.05));
    suivi.dispose();

    // Un film se lance : tout s'arrête et le reste, même si la page veut relancer.
    await lecteur.play();
    await attendre('reprise', () => lecteur.playing);
    suspendu.value = true;
    await attendre('arrêt', () => !lecteur.playing);
    await lecteur.play();
    await pendant(1500);
    expect(lecteur.playing, isFalse);
    suspendu.value = false;
    await pendant(500);
    expect(lecteur.playing, isFalse, reason: 'ne repart pas tout seul');
    await lecteur.play();
    await attendre('lecture de nouveau possible', () => lecteur.playing);
    await t.pumpWidget(const SizedBox());
    await serveur.close(force: true);
  });

  testWidgets('vraie page YouTube : filtres téléchargés, vidéo signalée par la page', (t) async {
    final filtres = await DepotFiltres(File('${dossier.path}/filtres.js'), _ClientFiltres()).telecharger();
    final notes = <String>[], adresses = <String>[];
    final temoin = _Temoin();
    final suivi = Suivi((type, id, [detail]) => notes.add([type, id, ?detail].join(' | ')));
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          navigateur: web,
          filtres: filtres,
          demande: (id: 'aqz-KE-bpKQ', numero: 1),
          suivi: suivi,
          lecteur: temoin,
          onAdresse: (a) => adresses.add('${a.host}${a.path}'),
          onPanne: (raison) => notes.add('panne : $raison'),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 40));
    final page = await temoin.demander?.call('''JSON.stringify({
      ou: location.host + location.pathname, titre: document.title, etat: document.readyState,
      pont: typeof (window.flutter_inappwebview || {}).callHandler, lecteur: !!document.querySelector('#movie_player'),
      texte: ((document.body || {}).innerText || '').slice(0, 300), navigateur: navigator.userAgent,
    })''');
    debugPrint('RÉSULTAT PAGE : $adresses $page');
    // Depuis les machines de GitHub, YouTube peut refuser la vidéo (« robot ») :
    // on exige seulement que la page parle à l'app, le reste est affiché.
    debugPrint('RÉSULTAT YOUTUBE (filtres ${filtres.commit.substring(0, 7)}) : $notes');
    if (adresses.any((a) => a.startsWith('www.google.com/sorry'))) {
      debugPrint('RÉSULTAT YOUTUBE : Google prend cette machine pour un robot, page jamais montrée');
      suivi.dispose();
      await t.pumpWidget(const SizedBox());
      return;
    }
    expect(notes, contains('video | aqz-KE-bpKQ'));
    if (Platform.isWindows) {
      expect(Directory('${dossier.path}/navigateur').listSync(), isNotEmpty, reason: 'données du navigateur gardées');
    }
    suivi.dispose();
    await t.pumpWidget(const SizedBox());
  });
}
