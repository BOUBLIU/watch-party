// Essai de l'onglet YouTube dans le vrai Choupiflix, sous Windows (lancé par
// .github/workflows/essai-youtube.yml, jamais dans l'app publiée) :
//   flutter build windows --release -t tool/essai_onglet_youtube.dart
//   $env:RESULTAT = "resultat.txt"; Choupiflix.exe
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:watch_party/main.dart';
import 'package:watch_party/models.dart';
import 'package:watch_party/room_controller.dart';
import 'package:watch_party/services/diag.dart';
import 'package:watch_party/services/library.dart';
import 'package:watch_party/services/settings.dart';
import 'package:watch_party/ui/app/shell.dart';
import 'package:watch_party/ui/youtube/youtube_tab.dart';

final _lignes = <String>[];

void _noter(String ligne) {
  _lignes.add(ligne);
  File(Platform.environment['RESULTAT'] ?? 'resultat.txt').writeAsStringSync('${_lignes.join('\n')}\n', flush: true);
}

void _verifier(String quoi, bool vrai) {
  _noter('${vrai ? 'OK    ' : 'ECHEC '} $quoi');
  if (!vrai) exitCode = 1;
}

/// La DLL du navigateur intégré est-elle chargée dans Choupiflix ?
bool _pluginCharge() {
  final handle = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Pointer Function(Pointer<Utf16>), Pointer Function(Pointer<Utf16>)>('GetModuleHandleW');
  final nom = 'flutter_inappwebview_windows_plugin.dll'.toNativeUtf16();
  try {
    return handle(nom) != nullptr;
  } finally {
    calloc.free(nom);
  }
}

/// Processus du navigateur ouverts par l'onglet.
Future<int> _processus() async {
  final r = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    "@(Get-CimInstance Win32_Process -Filter \"Name='msedgewebview2.exe'\" | "
        "Where-Object { \$_.CommandLine -like '*youtube-test*' }).Count",
  ]);
  return int.tryParse('${r.stdout}'.trim()) ?? -1;
}

T? _trouver<T extends Widget>([bool Function(T w)? ok]) => _element<T>(ok)?.widget as T?;

Element? _element<T extends Widget>([bool Function(T w)? ok]) {
  Element? trouve;
  void visiter(Element e) {
    if (trouve != null) return;
    final w = e.widget;
    if (w is T && (ok == null || ok(w))) {
      trouve = e;
    } else {
      e.visitChildren(visiter);
    }
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visiter);
  return trouve;
}

Rect _cadre(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Deux minutes de silence (WAV, 8 kHz) : un « film » sans réseau ni fichier à télécharger.
File _filmMuet() {
  const rate = 8000, bytes = rate * 120;
  final header = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  header.setUint32(4, 36 + bytes, Endian.little);
  text(8, 'WAVEfmt ');
  header
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate, Endian.little)
    ..setUint16(32, 1, Endian.little)
    ..setUint16(34, 8, Endian.little);
  text(36, 'data');
  header.setUint32(40, bytes, Endian.little);
  return File('${Directory.systemTemp.path}/choupiflix-essai.wav')
    ..writeAsBytesSync([...header.buffer.asUint8List(), ...Uint8List(bytes)..fillRange(0, bytes, 128)]);
}

Future<bool> _attendre(FutureOr<bool> Function() vrai, {int secondes = 40}) async {
  for (var i = 0; i < secondes * 4; i++) {
    if (await vrai()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return false;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Diag.init();
  FlutterError.onError = (d) => _verifier('aucune erreur d\'affichage : ${d.exceptionAsString()}', false);
  final (settings, library) = await (Settings.load(), Library.load()).wait;
  settings
    ..onboarded = true
    ..launchAnimation = false
    ..autoTailscale = false
    ..testMode = true; // jamais les vraies données
  final room = RoomController(settings, library);
  runApp(WatchPartyApp(room: room));
  try {
    await _essai(settings, room).timeout(const Duration(minutes: 4));
  } catch (e, pile) {
    _verifier('essai mené au bout : $e\n$pile', false);
  }
  _noter('FIN $exitCode');
  exit(exitCode);
}

Future<void> _essai(Settings settings, RoomController room) async {
  final dossier = Directory('${(await getApplicationSupportDirectory()).path}/youtube-test');
  await Future<void>.delayed(const Duration(seconds: 8));
  _verifier('éteint par défaut', !settings.youtubeTab.value);
  _verifier('éteint : pas d\'onglet', _trouver<Text>((t) => t.data == 'YouTube') == null);
  _verifier('éteint : plugin pas chargé', !_pluginCharge());
  _verifier('éteint : aucun navigateur', await _processus() == 0);
  _verifier('éteint : aucun fichier', !dossier.existsSync());

  settings.youtubeTab.value = true;
  await Future<void>.delayed(const Duration(seconds: 2));
  _verifier('allumé, pas ouvert : plugin pas chargé', !_pluginCharge());

  void ouvrirOnglet(String nom) => _trouver<TextButton>((b) {
    final c = b.child;
    return c is AnimatedContainer && c.child is Text && (c.child! as Text).data == nom;
  })!.onPressed!();
  bool page() => _element<Texture>() != null;

  for (final tour in ['1re', '2e']) {
    ouvrirOnglet('YouTube');
    _verifier('$tour ouverture : page affichée', await _attendre(page));
    final panne = _trouver<Text>((t) => t.data == 'YouTube indisponible');
    if (panne != null) return _verifier('pas de panne', false);
    _verifier(
      '$tour ouverture : plugin et navigateur lancés',
      _pluginCharge() && await _attendre(() async => await _processus() > 0),
    );
    final barre = _cadre(_element<RoomPill>()!), onglet = _cadre(_element<YoutubeTab>()!);
    final image = _cadre(_element<Texture>()!);
    _noter('       barre jusqu\'à ${barre.bottom.round()}, page $image');
    _verifier('$tour ouverture : page sous la barre', onglet.top >= barre.bottom && image.top >= barre.bottom);
    if (tour == '1re') {
      openPlayer(room);
      await Future<void>.delayed(const Duration(seconds: 4));
      _verifier('lecteur de film ouvert par-dessus, page gardée', playerOpen.value && room.watching);
      navigatorKey.currentState!.pop();
      _verifier('lecteur refermé', await _attendre(() => !playerOpen.value));
    }
    ouvrirOnglet('Films');
    _verifier('$tour sortie : navigateur fermé', await _attendre(() async => await _processus() == 0));
  }

  // À deux : lancée dans le salon (celui du mode test), la vidéo ouvre l'onglet toute seule.
  _verifier('salon de test ouvert', await _attendre(() => room.inRoom));
  final video = MediaInfo.youtube('aqz-KE-bpKQ', title: 'Essai');
  await room.launch(video);
  _verifier('vidéo du salon : onglet ouvert tout seul', await _attendre(() => _element<YoutubeTab>() != null && page()));
  _verifier('vidéo du salon : suivie, sans film en cours', room.youtube.together && room.current == null);
  // YouTube refuse souvent les serveurs d'essai : noté, sans faire échouer.
  _noter('       la page dit montrer la vidéo : ${await _attendre(() => room.youtube.watching)}');
  await room.launch(MediaInfo(title: 'Essai', url: '${_filmMuet().uri}', metaType: 'movie'));
  _verifier('film lancé : le lecteur s\'ouvre', await _attendre(() => playerOpen.value && room.current != null));
  _verifier('film lancé : YouTube ne commande plus', !room.youtube.together);
  await Future<void>.delayed(const Duration(seconds: 3));
  await room.launch(video);
  _verifier('YouTube de nouveau : le lecteur se referme', await _attendre(() => !playerOpen.value));
  _verifier('YouTube de nouveau : onglet affiché', await _attendre(page) && room.current == null);
  // Quitté avant que la vidéo soit prête, l'onglet laisse l'autre regarder : on attend la lecture.
  final lecture = await _attendre(() => room.remote.playing);
  _noter('       le salon joue : $lecture');
  ouvrirOnglet('Films');
  _verifier('onglet quitté : navigateur fermé', await _attendre(() async => await _processus() == 0));
  if (lecture) _verifier('onglet quitté : salon en pause', !room.remote.playing);

  settings.youtubeTab.value = false;
  await Future<void>.delayed(const Duration(seconds: 1));
  _verifier('éteint : onglet retiré', _trouver<Text>((t) => t.data == 'YouTube') == null);
}
