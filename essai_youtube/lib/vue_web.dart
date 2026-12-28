import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'ecran.dart';
import 'filtres.dart';
import 'lien_youtube.dart';
import 'observation.dart';
import 'suivi.dart';

/// Un script lancé au tout début du document, avant ceux de la page, et dans
/// la page elle-même : dans un monde isolé, il ne verrait pas les données de YouTube.
UserScript scriptDebut(String source) => UserScript(
  source: source,
  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  contentWorld: ContentWorld.PAGE,
  forMainFrameOnly: true,
);

/// Le navigateur intégré, avec ses données (cookies, réglages) gardées dans [dossier].
/// `null` si WebView2 manque sur ce PC.
Future<WebViewEnvironment?> environnement(String dossier) async {
  if (await WebViewEnvironment.getAvailableVersion() == null) return null;
  return WebViewEnvironment.create(settings: WebViewEnvironmentSettings(userDataFolder: dossier));
}

/// La page normale d'une vidéo YouTube, filtres compris.
class PageYoutube extends StatefulWidget {
  const PageYoutube({
    super.key,
    required this.environnement,
    required this.filtres,
    required this.demande,
    required this.suivi,
  });
  final WebViewEnvironment environnement;
  final Filtres filtres;
  final Demande demande;
  final Suivi suivi;

  @override
  State<PageYoutube> createState() => _PageYoutubeState();
}

class _PageYoutubeState extends State<PageYoutube> {
  InAppWebViewController? _controleur;

  URLRequest get _requete => URLRequest(url: WebUri.uri(pageVideo(widget.demande.id)));

  @override
  void didUpdateWidget(PageYoutube ancien) {
    super.didUpdateWidget(ancien);
    if (ancien.demande != widget.demande) _controleur?.loadUrl(urlRequest: _requete);
  }

  @override
  void dispose() {
    widget.suivi.quitter();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InAppWebView(
    webViewEnvironment: widget.environnement,
    initialUrlRequest: _requete,
    initialUserScripts: UnmodifiableListView([scriptDebut(widget.filtres.script), scriptDebut(scriptObservation)]),
    initialSettings: InAppWebViewSettings(
      // Seule la page YouTube elle-même peut parler à l'app.
      javaScriptHandlersOriginAllowList: {r'https://www\.youtube\.com'},
      javaScriptHandlersForMainFrameOnly: true,
    ),
    onWebViewCreated: (c) {
      _controleur = c;
      c.addJavaScriptHandler(
        handlerName: canalObservation,
        callback: (JavaScriptHandlerFunctionData message) {
          final o = lireObservation(message.args);
          if (o != null) widget.suivi.recevoir(o);
        },
      );
    },
    onUpdateVisitedHistory: (_, url, _) {
      if (url?.host != 'www.youtube.com' || url?.path != '/watch') widget.suivi.quitter();
    },
    onRenderProcessGone: (_, _) => widget.suivi.recevoir(ErreurVideo(widget.demande.id, 'la page a planté')),
  );
}
