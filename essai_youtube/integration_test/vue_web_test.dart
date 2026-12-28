import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:essai_youtube/filtres.dart';
import 'package:essai_youtube/lecteur_youtube.dart';
import 'package:essai_youtube/suivi.dart';
import 'package:essai_youtube/vue_web.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// À lancer sous Windows : vérifie le vrai navigateur intégré.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dossier;
  late WebViewEnvironment web;

  setUpAll(() async {
    dossier = Directory.systemTemp.createTempSync('essai_youtube');
    web = (await environnement('${dossier.path}/navigateur'))!;
  });

  testWidgets('le script passe avant ceux de la page, dans la page', (t) async {
    final serveur = await HttpServer.bind('localhost', 0);
    serveur.listen((r) {
      r.response.headers.contentType = ContentType.html;
      r.response.write('<html><body><script>window.vu = window.marque || "rien";</script></body></html>');
      r.response.close();
    });
    final charge = Completer<InAppWebViewController>();
    await t.pumpWidget(
      MaterialApp(
        home: InAppWebView(
          webViewEnvironment: web,
          initialUrlRequest: URLRequest(url: WebUri('http://localhost:${serveur.port}/')),
          initialUserScripts: UnmodifiableListView([scriptDebut('window.marque = "avant";')]),
          onLoadStop: (c, _) => charge.isCompleted ? null : charge.complete(c),
        ),
      ),
    );
    final c = await charge.future.timeout(const Duration(seconds: 60));
    expect(await c.evaluateJavascript(source: 'window.vu'), 'avant');
    await t.pumpWidget(const SizedBox());
    await serveur.close(force: true);
  });

  testWidgets('la vidéo obéit à l\'app, sans aucun clic', (t) async {
    final page = File('test/pages/fausse_page.html').readAsStringSync();
    final serveur = await HttpServer.bind('localhost', 0);
    serveur.listen((r) {
      r.response.headers.contentType = ContentType.html;
      r.response.write(page);
      r.response.close();
    });
    final lecteur = LecteurYoutube();
    final suivi = Suivi((_, _, [_]) {});
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          environnement: web,
          filtres: Filtres('essai', '/* pas de filtres sur la fausse page */'),
          demande: (id: 'aqz-KE-bpKQ', numero: 1),
          suivi: suivi,
          lecteur: lecteur,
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
    await pendant(3000);
    expect(lecteur.rate, closeTo(1.05, 0.001));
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
    await t.pumpWidget(const SizedBox());
    await serveur.close(force: true);
  });

  testWidgets('vraie page YouTube : filtres téléchargés, vidéo signalée par la page', (t) async {
    final filtres = await DepotFiltres(File('${dossier.path}/filtres.js'), http.Client()).telecharger();
    final notes = <String>[];
    final suivi = Suivi((type, id, [detail]) => notes.add([type, id, ?detail].join(' | ')));
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(
          environnement: web,
          filtres: filtres,
          demande: (id: 'aqz-KE-bpKQ', numero: 1),
          suivi: suivi,
          lecteur: LecteurYoutube(),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 40));
    // Depuis les machines de GitHub, YouTube peut refuser la vidéo (« robot ») :
    // on exige seulement que la page parle à l'app, le reste est affiché.
    debugPrint('RÉSULTAT YOUTUBE (filtres ${filtres.commit.substring(0, 7)}) : $notes');
    expect(notes, contains('video | aqz-KE-bpKQ'));
    expect(Directory('${dossier.path}/navigateur').listSync(), isNotEmpty, reason: 'données du navigateur gardées');
    suivi.dispose();
    await t.pumpWidget(const SizedBox());
  });
}
