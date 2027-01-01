import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview_android/flutter_inappwebview_android.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';

import 'filtres.dart';
import 'lecteur_youtube.dart';
import 'lien_youtube.dart';
import 'observation.dart';
import 'suivi.dart';

/// Une page demandée : la vidéo [id], ou l'accueil si `null`. [numero] change
/// à chaque demande, pour pouvoir rouvrir la même.
typedef Demande = ({String? id, int numero});

/// Sous Windows, le navigateur est WebView2 ; sous Android, celui du téléphone.
bool get _android => defaultTargetPlatform == TargetPlatform.android;

/// Un script lancé au tout début du document, avant ceux de la page. Il tourne
/// dans la page elle-même (il voit les données de YouTube) ou, si [isole], dans
/// un monde à part : il voit la page, mais ni elle ni ses protections ne le voient.
///
/// Sous Android, le plugin n'a pas de vrai monde à part (une fenêtre cachée,
/// créée trop tard) : tout tourne dans la page, les filtres d'uBlock le permettent.
UserScript _scriptDebut(String source, {bool isole = false}) => UserScript(
  source: source,
  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  contentWorld: isole && !_android ? ContentWorld.world(name: 'filtres') : ContentWorld.PAGE,
  forMainFrameOnly: true,
);

/// Met en pause tout ce qui joue dans la page (vidéo, pub, aperçu), et ce qui
/// voudrait démarrer ensuite.
const _scriptSuspendre = '''
(() => {
  window.__suspendu = true;
  if (!window.__garde) {
    window.__garde = true;
    document.addEventListener('play', (e) => {
      if (window.__suspendu && e.target && e.target.pause) e.target.pause();
    }, true);
  }
  document.querySelectorAll('video, audio').forEach((m) => m.pause());
})()''';

/// La page peut de nouveau jouer (elle reste en pause tant qu'on ne relance pas).
const _scriptLiberer = 'window.__suspendu = false;';

/// Le navigateur intégré, avec ses données (cookies, réglages) dans un dossier.
class Navigateur {
  Navigateur._(this._dossier, this._environnement);
  final String _dossier;

  /// Windows seulement.
  final PlatformWebViewEnvironment? _environnement;

  /// Un seul par dossier, gardé d'une ouverture à l'autre. Il ne lance aucun
  /// processus tant qu'aucune page n'est ouverte.
  static final _ouverts = <String, Navigateur>{};

  /// `null` si WebView2 manque sur ce PC, ou si le navigateur du téléphone est
  /// trop ancien : les filtres passeraient après la page, donc après les pubs.
  ///
  /// Sous Android, cookies et réglages sont dans le dossier du système, le
  /// même pour toute l'app : [dossier] n'y change rien.
  static Future<Navigateur?> creer(String dossier) async {
    if (_ouverts[dossier] case final deja?) return deja;
    if (_android) {
      if (InAppWebViewPlatform.instance == null) AndroidInAppWebViewPlatform.registerWith();
      final fonctions = PlatformWebViewFeature.static();
      if (!await fonctions.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return null;
      return _ouverts[dossier] = Navigateur._(dossier, null);
    }
    if (InAppWebViewPlatform.instance == null) WindowsInAppWebViewPlatform.registerWith();
    final environnements = WindowsWebViewEnvironment.static();
    if (await environnements.getAvailableVersion() == null) return null;
    return _ouverts[dossier] = Navigateur._(
      dossier,
      await environnements.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: dossier,
          // Sinon, une lecture demandée par l'app ne lancerait rien tant qu'on n'a pas cliqué dans la page.
          additionalBrowserArguments: '--autoplay-policy=no-user-gesture-required',
        ),
      ),
    );
  }

  /// Après un plantage : le prochain [creer] repart de zéro.
  void oublier() => _ouverts.removeWhere((dossier, n) => dossier == _dossier && n == this);
}

/// Les boutons de navigation de l'app, reliés à la page ouverte.
class CommandesPage {
  PlatformInAppWebViewController? _controleur;

  Future<void> retour() => _essayer((c) => c.goBack());
  Future<void> accueil() => _essayer((c) => c.loadUrl(urlRequest: URLRequest(url: WebUri(siteYoutube))));

  /// Le bouton « Retour » d'un téléphone : sort du plein écran, ou revient à
  /// la page d'avant. Faux s'il n'y a plus rien à quitter.
  Future<bool> reculer() async {
    final c = _controleur;
    if (c == null) return false;
    try {
      final pleinEcran = await c.evaluateJavascript(
        source:
            '(() => { const oui = !!document.fullscreenElement; if (oui) document.exitFullscreen(); return oui; })()',
      );
      if (pleinEcran == true) return true;
      if (!await c.canGoBack()) return false;
      await c.goBack();
      return true;
    } catch (e) {
      debugPrint('Page YouTube : retour sans effet ($e)'); // Page en train de se fermer.
      return false;
    }
  }

  Future<void> recharger() => _essayer((c) => c.reload());

  Future<void> _essayer(Future<void> Function(PlatformInAppWebViewController c) action) async {
    final c = _controleur;
    if (c == null) return;
    try {
      await action(c);
    } catch (e) {
      debugPrint('Page YouTube : bouton sans effet ($e)'); // Page en train de se fermer.
    }
  }
}

/// La page YouTube normale (accueil ou vidéo), filtres compris.
class PageYoutube extends StatefulWidget {
  const PageYoutube({
    super.key,
    required this.navigateur,
    required this.filtres,
    required this.demande,
    this.suivi,
    this.lecteur,
    this.commandes,
    this.suspendu,
    this.onAdresse,
    this.onPanne,
    this.site = siteYoutube,
  });
  final Navigateur navigateur;
  final Filtres filtres;
  final Demande demande;

  /// Sans [suivi] ni [lecteur], la page n'envoie rien à l'app.
  final Suivi? suivi;
  final LecteurYoutube? lecteur;
  final CommandesPage? commandes;

  /// Tant que c'est vrai, rien ne joue dans la page.
  final ValueListenable<bool>? suspendu;
  final void Function(Uri adresse)? onAdresse;

  /// La page ne s'ouvre pas ou a planté : elle est à refermer.
  final void Function(String raison)? onPanne;

  /// Remplacé seulement par les essais, qui ont leur propre fausse page.
  final String site;

  /// Un navigateur qui n'a rien ouvert au bout de ce temps est en panne.
  static const ouvertureMax = Duration(seconds: 30);

  @override
  State<PageYoutube> createState() => _PageYoutubeState();
}

class _PageYoutubeState extends State<PageYoutube> {
  PlatformInAppWebViewController? _controleur;
  late final PlatformInAppWebViewWidget _vue = _creerVue();
  Timer? _ouverture;
  Timer? _rappel;

  URLRequest get _requete {
    final id = widget.demande.id;
    return URLRequest(url: WebUri.uri(id == null ? Uri.parse(widget.site) : pageVideo(id, site: widget.site)));
  }

  @override
  void initState() {
    super.initState();
    widget.suspendu?.addListener(_suspendre);
    _ouverture = Timer(PageYoutube.ouvertureMax, () => _panne('Le navigateur intégré ne s\'ouvre pas.'));
  }

  @override
  void didUpdateWidget(PageYoutube ancien) {
    super.didUpdateWidget(ancien);
    if (ancien.suspendu != widget.suspendu) {
      ancien.suspendu?.removeListener(_suspendre);
      widget.suspendu?.addListener(_suspendre);
      _suspendre();
    }
    if (ancien.demande != widget.demande) unawaited(_controleur?.loadUrl(urlRequest: _requete));
  }

  @override
  void dispose() {
    _ouverture?.cancel();
    _rappel?.cancel();
    widget.suspendu?.removeListener(_suspendre);
    widget.suivi?.quitter();
    widget.lecteur?.debrancher(this);
    final commandes = widget.commandes;
    if (commandes?._controleur == _controleur) commandes?._controleur = null;
    _controleur = null;
    _vue.dispose();
    super.dispose();
  }

  void _panne(String raison) {
    if (mounted) widget.onPanne?.call(raison);
  }

  void _suspendre() {
    _rappel?.cancel();
    final suspendu = widget.suspendu?.value ?? false;
    unawaited(_executer(suspendu ? _scriptSuspendre : _scriptLiberer));
    // La page peut changer entre-temps (encore en train de charger, vidéo
    // suivante…) : on le lui redemande tant que ça dure.
    if (suspendu) _rappel = Timer.periodic(const Duration(seconds: 1), (_) => _executer(_scriptSuspendre));
  }

  Future<void> _executer(String js) async {
    try {
      await _controleur?.evaluateJavascript(source: js);
    } catch (e) {
      debugPrint('Page YouTube : commande sans effet ($e)'); // Page en train de changer ou de se fermer.
    }
  }

  void _creee(PlatformInAppWebViewController c) {
    _ouverture?.cancel();
    // Refermée pendant sa création : le plugin la détruit juste après.
    if (!mounted) return;
    _controleur = c;
    widget.commandes?._controleur = c;
    if (widget.suspendu?.value ?? false) _suspendre();
    if (widget.suivi == null && widget.lecteur == null) return;
    widget.lecteur?.brancher((js) => c.evaluateJavascript(source: js), page: this);
    c.addJavaScriptHandler(
      handlerName: canalObservation,
      callback: (JavaScriptHandlerFunctionData message) {
        final o = lireObservation(message.args);
        if (o == null) return;
        widget.lecteur?.observer(o);
        if (o is! EtatLecture) widget.suivi?.recevoir(o);
      },
    );
  }

  void _plantage() {
    final id = widget.demande.id;
    if (mounted && id != null) widget.suivi?.recevoir(ErreurVideo(id, 'la page a planté'));
    _panne('La page YouTube a planté.');
  }

  static final _horsLigne = {
    WebResourceErrorType.CANNOT_CONNECT_TO_HOST,
    WebResourceErrorType.HOST_LOOKUP,
    WebResourceErrorType.NETWORK_CONNECTION_LOST,
    WebResourceErrorType.NOT_CONNECTED_TO_INTERNET,
    WebResourceErrorType.RESET,
    WebResourceErrorType.SERVER_UNREACHABLE,
    WebResourceErrorType.TIMEOUT,
  };

  /// Sur un téléphone, YouTube envoie vers sa version mobile.
  late final Set<String> _sites = {widget.site, if (widget.site == siteYoutube) siteYoutubeMobile};

  /// Un lien vers une autre app (YouTube, magasin…) ne fait pas quitter la page.
  static NavigationActionPolicy _suivre(NavigationAction action) =>
      const {'http', 'https', 'about'}.contains(action.request.url?.scheme)
      ? NavigationActionPolicy.ALLOW
      : NavigationActionPolicy.CANCEL;

  PlatformInAppWebViewWidget _creerVue() => PlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams(
      webViewEnvironment: widget.navigateur._environnement,
      initialUrlRequest: _requete,
      initialUserScripts: UnmodifiableListView([
        _scriptDebut(widget.filtres.script),
        if (widget.filtres.isole.isNotEmpty) _scriptDebut(widget.filtres.isole, isole: true),
        if (widget.suivi != null || widget.lecteur != null) _scriptDebut(scriptObservation),
      ]),
      initialSettings: InAppWebViewSettings(
        // Seule la page YouTube elle-même peut parler à l'app.
        javaScriptHandlersOriginAllowList: {for (final site in _sites) RegExp.escape(site)},
        javaScriptHandlersForMainFrameOnly: true,
        // Sous Windows, c'est une option du navigateur lui-même.
        mediaPlaybackRequiresUserGesture: !_android,
        useShouldOverrideUrlLoading: _android ? true : null,
      ),
      shouldOverrideUrlLoading: _android ? (_, action) async => _suivre(action) : null,
      onWebViewCreated: (c) => _creee(c as PlatformInAppWebViewController),
      onUpdateVisitedHistory: (_, url, _) {
        if (!mounted) return;
        if (!_sites.any((site) => Uri.parse(site).host == url?.host) || url?.path != '/watch') {
          widget.suivi?.quitter();
          widget.lecteur?.quitter();
        }
        if (url != null) widget.onAdresse?.call(url.uriValue);
      },
      onReceivedError: (_, requete, erreur) {
        if ((requete.isForMainFrame ?? true) && _horsLigne.contains(erreur.type)) {
          _panne('YouTube ne répond pas. Vérifie la connexion internet.');
        }
      },
      // `onProcessFailed` dirait les deux, mais le plugin Windows ne le transmet pas.
      onRenderProcessGone: (_, _) => _plantage(), // tout le navigateur
      onWebContentProcessDidTerminate: (_) => _plantage(), // la page seule
    ),
  );

  @override
  Widget build(BuildContext context) => _vue.build(context);
}
