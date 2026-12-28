import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'ecran.dart';
import 'filtres.dart';
import 'lecteur_youtube.dart';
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
  return WebViewEnvironment.create(
    settings: WebViewEnvironmentSettings(
      userDataFolder: dossier,
      // Sinon, « Lecture » venu de l'autre personne ne lancerait rien tant qu'on n'a pas cliqué dans la page.
      additionalBrowserArguments: '--autoplay-policy=no-user-gesture-required',
    ),
  );
}

/// La page normale d'une vidéo YouTube, filtres compris.
class PageYoutube extends StatefulWidget {
  const PageYoutube({
    super.key,
    required this.environnement,
    required this.filtres,
    required this.demande,
    required this.suivi,
    required this.lecteur,
    this.site = siteYoutube,
  });
  final WebViewEnvironment environnement;
  final Filtres filtres;
  final Demande demande;
  final Suivi suivi;
  final LecteurYoutube lecteur;

  /// Remplacé seulement par les essais, qui ont leur propre fausse page.
  final String site;

  @override
  State<PageYoutube> createState() => _PageYoutubeState();
}

class _PageYoutubeState extends State<PageYoutube> {
  InAppWebViewController? _controleur;

  URLRequest get _requete => URLRequest(url: WebUri.uri(pageVideo(widget.demande.id, site: widget.site)));

  @override
  void didUpdateWidget(PageYoutube ancien) {
    super.didUpdateWidget(ancien);
    if (ancien.demande != widget.demande) _controleur?.loadUrl(urlRequest: _requete);
  }

  @override
  void dispose() {
    widget.suivi.quitter();
    widget.lecteur.debrancher(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InAppWebView(
    webViewEnvironment: widget.environnement,
    initialUrlRequest: _requete,
    initialUserScripts: UnmodifiableListView([scriptDebut(widget.filtres.script), scriptDebut(scriptObservation)]),
    initialSettings: InAppWebViewSettings(
      // Seule la page YouTube elle-même peut parler à l'app.
      javaScriptHandlersOriginAllowList: {RegExp.escape(widget.site)},
      javaScriptHandlersForMainFrameOnly: true,
    ),
    onWebViewCreated: (c) {
      _controleur = c;
      widget.lecteur.brancher((js) => c.evaluateJavascript(source: js), page: this);
      c.addJavaScriptHandler(
        handlerName: canalObservation,
        callback: (JavaScriptHandlerFunctionData message) {
          final o = lireObservation(message.args);
          if (o is EtatLecture) {
            widget.lecteur.recevoir(o);
          } else if (o != null) {
            widget.suivi.recevoir(o);
          }
        },
      );
    },
    onUpdateVisitedHistory: (_, url, _) {
      if (url?.host != Uri.parse(widget.site).host || url?.path != '/watch') widget.suivi.quitter();
    },
    onRenderProcessGone: (_, _) => widget.suivi.recevoir(ErreurVideo(widget.demande.id, 'la page a planté')),
  );
}
