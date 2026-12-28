import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:essai_youtube/filtres.dart';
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

  testWidgets('vraie page YouTube : filtres téléchargés, vidéo signalée par la page', (t) async {
    final filtres = await DepotFiltres(File('${dossier.path}/filtres.js'), http.Client()).telecharger();
    final notes = <String>[];
    final suivi = Suivi((type, id, [detail]) => notes.add([type, id, ?detail].join(' | ')));
    await t.pumpWidget(
      MaterialApp(
        home: PageYoutube(environnement: web, filtres: filtres, demande: (id: 'aqz-KE-bpKQ', numero: 1), suivi: suivi),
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
