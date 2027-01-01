import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:youtube/youtube.dart';

/// La partie Android du plugin, que l'app ajoute elle-même : on garde ce qu'on lui demande.
class FauxAndroid extends InAppWebViewPlatform {
  bool scriptsAuDebut = true;
  late PlatformInAppWebViewWidgetCreationParams page;
  int detruites = 0;

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(PlatformInAppWebViewWidgetCreationParams params) {
    page = params;
    return _FausseVue(params, () => detruites++);
  }

  @override
  PlatformWebViewFeature createPlatformWebViewFeatureStatic() => _FaussesFonctions(scriptsAuDebut);
}

class _FausseVue extends PlatformInAppWebViewWidget {
  _FausseVue(super.params, this._detruite) : super.implementation();
  final void Function() _detruite;
  @override
  Widget build(BuildContext context) => const SizedBox();
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) => controller as T;
  @override
  void dispose() => _detruite();
}

class _FaussesFonctions extends PlatformWebViewFeature {
  _FaussesFonctions(this._scriptsAuDebut) : super.implementation(const PlatformWebViewFeatureCreationParams());
  final bool _scriptsAuDebut;
  @override
  Future<bool> isFeatureSupported(WebViewFeature feature) async =>
      feature == WebViewFeature.DOCUMENT_START_SCRIPT && _scriptsAuDebut;
}

void main() {
  const android = TargetPlatformVariant({TargetPlatform.android});
  late FauxAndroid faux;
  late List<Uri> adresses;

  Future<void> ouvrir(WidgetTester t) async {
    faux = FauxAndroid();
    InAppWebViewPlatform.instance = faux;
    adresses = [];
    await t.pumpWidget(
      PageYoutube(
        navigateur: (await Navigateur.creer('/ouvrir'))!,
        filtres: Filtres('essai', '/* filtres */', isole: '/* isolé */'),
        demande: (id: 'aqz-KE-bpKQ', numero: 1),
        suivi: Suivi((_, _, [_]) {}),
        onAdresse: adresses.add,
      ),
    );
  }

  Future<void> fermer(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    expect(faux.detruites, 1);
  }

  testWidgets('tous les scripts sont dans la page : Android n\'a pas de vrai monde isolé', variant: android, (t) async {
    await ouvrir(t);
    final scripts = faux.page.initialUserScripts!.toList();
    expect(scripts.take(2).map((s) => s.source), ['/* filtres */', '/* isolé */']);
    expect(scripts, hasLength(3));
    expect(scripts.map((s) => s.contentWorld), everyElement(ContentWorld.PAGE));
    expect(scripts.map((s) => s.injectionTime), everyElement(UserScriptInjectionTime.AT_DOCUMENT_START));
    await fermer(t);
  });

  testWidgets('la page mobile parle à l\'app, pas les autres sites', variant: android, (t) async {
    await ouvrir(t);
    final permis = faux.page.initialSettings!.javaScriptHandlersOriginAllowList!;
    bool permise(String origine) => permis.any((p) => RegExp('^(?:$p)\$').hasMatch(origine));
    expect(permise('https://www.youtube.com'), isTrue);
    expect(permise('https://m.youtube.com'), isTrue);
    expect(permise('https://mxyoutube.com'), isFalse);
    expect(permise('https://accounts.google.com'), isFalse);
    expect(faux.page.initialSettings!.mediaPlaybackRequiresUserGesture, isFalse);
    await fermer(t);
  });

  testWidgets('un lien ne sort pas de la page : ni app YouTube, ni magasin', variant: android, (t) async {
    await ouvrir(t);
    expect(faux.page.initialSettings!.useShouldOverrideUrlLoading, isTrue);
    Future<NavigationActionPolicy?> suivre(String url) async => faux.page.shouldOverrideUrlLoading!(
      null,
      NavigationAction(request: URLRequest(url: WebUri(url)), isForMainFrame: true),
    );
    expect(await suivre('https://m.youtube.com/watch?v=aqz-KE-bpKQ'), NavigationActionPolicy.ALLOW);
    expect(await suivre('intent://www.youtube.com/watch#Intent;scheme=vnd.youtube;end'), NavigationActionPolicy.CANCEL);
    expect(await suivre('vnd.youtube:aqz-KE-bpKQ'), NavigationActionPolicy.CANCEL);
    expect(await suivre('market://details?id=com.google.android.youtube'), NavigationActionPolicy.CANCEL);
    await fermer(t);
  });

  testWidgets('navigateur du téléphone trop ancien : dit, plutôt que de laisser passer les pubs', variant: android, (
    t,
  ) async {
    InAppWebViewPlatform.instance = FauxAndroid()..scriptsAuDebut = false;
    expect(await Navigateur.creer('/ancien'), isNull);
  });
}
