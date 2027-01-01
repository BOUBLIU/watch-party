// Essai de l'onglet YouTube dans le vrai Choupiflix, sur un téléphone simulé (lancé
// par .github/workflows/essai-youtube.yml, jamais dans l'app publiée) :
//   flutter build apk --release -t tool/essai_youtube_android.dart
// Le résultat sort dans le journal du téléphone, lignes « ESSAI ».
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:watch_party/main.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/room_controller.dart';
import 'package:watch_party/services/diag.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/sync/sync_client.dart';
import 'package:watch_party/sync/sync_server.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

var _echecs = 0;

// ignore: avoid_print
void _noter(String ligne) => print('ESSAI $ligne');

void _verifier(String quoi, bool vrai) {
  _noter('${vrai ? 'OK    ' : 'ECHEC '} $quoi');
  if (!vrai) _echecs++;
}

T? _trouver<T extends Widget>([bool Function(T w)? ok]) {
  T? trouve;
  void visiter(Element e) {
    if (trouve != null) return;
    final w = e.widget;
    w is T && (ok == null || ok(w)) ? trouve = w : e.visitChildren(visiter);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visiter);
  return trouve;
}

Future<bool> _attendre(bool Function() vrai, {int secondes = 60}) async {
  for (var i = 0; i < secondes * 4; i++) {
    if (vrai()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return false;
}

/// Ce que voit l'app du réseau, pour expliquer une panne : chaque adresse de chaque site, puis l'API.
Future<void> _reseau() async {
  for (final site in ['api.github.com', 'github.com', 'raw.githubusercontent.com', 'www.youtube.com']) {
    try {
      for (final adresse in await InternetAddress.lookup(site)) {
        final debut = DateTime.now();
        String resultat;
        try {
          (await Socket.connect(adresse, 443, timeout: const Duration(seconds: 5))).destroy();
          resultat = 'ok';
        } on SocketException catch (e) {
          resultat = e.osError?.message ?? e.message;
        }
        final duree = DateTime.now().difference(debut).inMilliseconds;
        _noter('       réseau : $site ${adresse.address} : $resultat ($duree ms)');
      }
    } on SocketException catch (e) {
      _noter('       réseau : $site introuvable (${e.message})');
    }
  }
  try {
    final api = await http.get(Uri.https('api.github.com', '/repos/uBlockOrigin/uBOL-home/commits/main'));
    _noter('       GitHub répond : ${api.statusCode}');
  } on http.ClientException catch (e) {
    _noter('       GitHub injoignable : ${e.message}');
  }
}

/// Le bouton « Retour », tel qu'Android le transmet.
void _retour() {
  const canal = SystemChannels.navigation;
  ServicesBinding.instance.channelBuffers.push(
    canal.name,
    canal.codec.encodeMethodCall(const MethodCall('popRoute')),
    (_) {},
  );
}

/// La page du navigateur est à l'écran.
bool _page() => _trouver<AndroidViewSurface>() != null;

/// Le navigateur d'Android garde ses données ici dès qu'il démarre.
bool _navigateurLance(Directory app) => Directory('${app.path}/app_webview').existsSync();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Diag.init();
  FlutterError.onError = (d) => _verifier('aucune erreur d\'affichage : ${d.exceptionAsString()}', false);
  final (settings, library) = await (Settings.load(), Library.load()).wait;
  settings
    ..onboarded = true
    ..launchAnimation = false
    ..autoTailscale = false;
  final room = RoomController(settings, library);
  runApp(WatchPartyApp(room: room));
  try {
    await _essai(settings, room).timeout(const Duration(minutes: 6));
  } catch (e, pile) {
    _verifier('essai mené au bout : $e\n$pile', false);
  }
  _noter('FIN $_echecs');
}

Future<void> _essai(Settings settings, RoomController room) async {
  final app = Directory.systemTemp.parent;
  await Future<void>.delayed(const Duration(seconds: 6));
  _verifier('éteint par défaut', !settings.youtubeTab.value);
  _verifier('éteint : pas d\'onglet', _trouver<Text>((t) => t.data == 'YouTube') == null);
  _verifier('éteint : aucun navigateur', !_navigateurLance(app));

  // Les serveurs d'essai dépassent souvent la limite de l'API de GitHub : l'app doit s'en passer.
  await _reseau();

  // Le salon de l'autre, avec la vraie connexion.
  final serveur = SyncServer();
  await serveur.start(port: 0);
  final autre = SyncClient(host: '127.0.0.1', port: serveur.port!, code: serveur.code);
  await autre.connect(name: 'Boub', isHost: true);
  await room.join('127.0.0.1:${serveur.port}', serveur.code);
  _verifier('salon rejoint', await _attendre(() => room.inRoom));

  settings.youtubeTab.value = true;
  await Future<void>.delayed(const Duration(seconds: 1));
  _verifier('allumé, pas ouvert : aucun navigateur', !_navigateurLance(app));
  void lancer(String id) => autre.send({'type': 'load', 'media': MediaInfo.youtube(id, title: 'Essai').toJson()});
  lancer('aqz-KE-bpKQ');
  _verifier('vidéo du salon : l\'onglet s\'ouvre tout seul', await _attendre(() => _trouver<YoutubeTab>() != null));
  _verifier('vidéo du salon : page affichée', await _attendre(_page));
  if (_trouver<Text>((t) => t.data == 'YouTube indisponible') != null) {
    final journal = await File('${(await getApplicationSupportDirectory()).path}/diagnostic.log').readAsLines();
    journal.where((l) => l.contains('YouTube :')).forEach(_noter);
    return _verifier('pas de panne', false);
  }
  // YouTube refuse souvent les serveurs d'essai, parfois sans même montrer sa page : noté, sans faire échouer.
  _noter('       la page dit montrer la vidéo : ${await _attendre(() => room.youtube.watching)}');
  _verifier('suivie, sans film en cours', room.youtube.together && room.current == null);
  // Quitté avant que la vidéo soit prête, l'onglet laisse l'autre regarder : on attend la lecture.
  final lecture = await _attendre(() => room.remote.playing, secondes: 30);
  _noter('       attente : ${room.youtube.waitingFor}, lecture : $lecture');

  // « Retour » : d'abord dans la page, puis l'accueil de Choupiflix, sans fermer l'app.
  var retours = 0;
  while (_trouver<YoutubeTab>() != null && retours++ < 10) {
    _retour();
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  _verifier('Retour mène à l\'accueil ($retours fois)', _trouver<YoutubeTab>() == null);
  _verifier('onglet quitté : page fermée', !_page());
  if (lecture) _verifier('onglet quitté : salon en pause', !room.remote.playing);

  lancer('dQw4w9WgXcQ');
  _verifier('une autre vidéo : l\'onglet se rouvre', await _attendre(_page));
  settings.youtubeTab.value = false;
  await Future<void>.delayed(const Duration(seconds: 2));
  _verifier('éteint : onglet retiré', _trouver<Text>((t) => t.data == 'YouTube') == null && !_page());
  await room.leave();
  await autre.close();
  await serveur.stop();
}
