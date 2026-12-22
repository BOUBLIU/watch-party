import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'diag.dart';
import 'settings.dart';
import 'windows_installer.dart';

/// Numéro de build, fourni par GitHub Actions (0 = version de développement).
const buildNumber = int.fromEnvironment('BUILD_NUMBER');

/// Date du commit compilé (secondes depuis 1970) : sert à trier le « Quoi de neuf ».
const buildTime = int.fromEnvironment('BUILD_TIME');

/// APK signé avec la clé de Choupiflix (et non une clé de debug jetable).
const releaseSigned = bool.fromEnvironment('RELEASE_SIGNED');

/// Où la CI publie `version.json`, l'APK et le zip.
const updateBase = String.fromEnvironment(
  'UPDATE_URL',
  defaultValue: 'https://github.com/BOUBLIU/watch-party/releases/download/latest',
);

/// Page des téléchargements, en dernier recours.
const releasePage = 'https://github.com/BOUBLIU/watch-party/releases/tag/latest';

class UpdateError implements Exception {
  UpdateError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Un fichier téléchargeable, avec de quoi vérifier qu'il est arrivé entier.
class UpdateAsset {
  UpdateAsset({required this.url, required this.size, required this.sha256, this.signed = false});
  final String url;
  final int size;
  final String sha256;

  /// APK signé avec la clé de Choupiflix.
  final bool signed;

  static UpdateAsset? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = j['url'], size = j['size'], hash = j['sha256'];
    if (url is! String || size is! num || hash is! String) return null;
    return UpdateAsset(url: url, size: size.toInt(), sha256: hash.toLowerCase(), signed: j['signed'] == true);
  }
}

class Change {
  Change(this.time, this.subject);
  final int time;
  final String subject;
}

/// Contenu de `version.json`.
class ReleaseInfo {
  ReleaseInfo({required this.build, required this.time, required this.changes, this.android, this.windows});
  final int build;
  final int time;
  final List<Change> changes;
  final UpdateAsset? android;
  final UpdateAsset? windows;

  static ReleaseInfo? fromJson(Object? j) {
    if (j is! Map || j['build'] is! num) return null;
    return ReleaseInfo(
      build: (j['build'] as num).toInt(),
      time: (j['time'] as num?)?.toInt() ?? 0,
      changes: [
        for (final c in (j['commits'] as List? ?? const []))
          if (c is Map && c['subject'] is String) Change((c['time'] as num?)?.toInt() ?? 0, c['subject'] as String),
      ],
      android: UpdateAsset.fromJson(j['android']),
      windows: UpdateAsset.fromJson(j['windows']),
    );
  }

  /// Ce qui a changé depuis la version installée (compilée à [since]).
  List<String> changesSince(int since) => [
    for (final c in changes)
      if (since == 0 || c.time > since) c.subject,
  ];
}

/// Le fichier téléchargé est-il complet et intact ?
bool isIntact(List<int> bytesHash, int length, UpdateAsset asset) =>
    length == asset.size && bytesHash.map((b) => b.toRadixString(16).padLeft(2, '0')).join() == asset.sha256;

enum UpdatePhase { idle, downloading, installing, failed }

/// Vérifie s'il existe une version plus récente, la télécharge et l'installe.
/// Même logique sur Android (installeur du système) et Windows (la nouvelle
/// version, lancée depuis le dossier temporaire, remplace les fichiers une fois
/// l'app fermée, puis la relance).
class UpdateService extends ChangeNotifier {
  UpdateService(this.settings, {http.Client? client, this.installedBuild = buildNumber, this.installedTime = buildTime})
    : _http = client ?? http.Client();

  final Settings settings;
  final http.Client _http;
  final int installedBuild;
  final int installedTime;

  /// Appelé juste avant de quitter (Windows) : sauvegarde et fermeture du salon.
  Future<void> Function()? beforeExit;

  ReleaseInfo? latest;
  UpdatePhase phase = UpdatePhase.idle;
  double progress = 0;
  String? error;
  Timer? _timer;

  static bool get platformSupported => Platform.isAndroid || Platform.isWindows;

  /// Les versions de développement ne se mettent jamais à jour toutes seules.
  bool get enabled => installedBuild > 0 && platformSupported;

  UpdateAsset? get asset => latest == null ? null : (Platform.isAndroid ? latest!.android : latest!.windows);

  bool get available => enabled && latest != null && latest!.build > installedBuild && asset != null;

  /// Sur Android, un APK signé avec une autre clé ne peut pas remplacer l'app :
  /// il faut désinstaller une fois (passage à la clé de Choupiflix).
  bool get needsReinstall => Platform.isAndroid && !(releaseSigned && (asset?.signed ?? false));

  /// La fenêtre « Quoi de neuf » ne revient pas pour une version écartée.
  bool get shouldPrompt => available && settings.skippedUpdate != latest!.build;

  List<String> get changes => latest?.changesSince(installedTime) ?? const [];

  void start() {
    if (!enabled) return;
    // Un peu plus tard : l'installeur qui vient de relancer l'app peut encore
    // tenir ses fichiers quelques secondes.
    Timer(const Duration(seconds: 30), () => unawaited(cleanUp()));
    Timer(const Duration(seconds: 8), check);
    _timer = Timer.periodic(const Duration(hours: 3), (_) => check());
  }

  /// Dossier temporaire où une nouvelle version est décompressée (Windows).
  static const stagingPrefix = 'choupiflix-update-';

  /// Ménage après une mise à jour : fichiers mis de côté pendant
  /// l'installation, versions décompressées et téléchargements déjà installés.
  Future<void> cleanUp() async {
    try {
      final tmp = await getTemporaryDirectory();
      await removeDownloads(Directory('${tmp.path}${Platform.pathSeparator}updates'), installedBuild);
    } catch (_) {}
    if (!Platform.isWindows) return;
    await removeLeftovers(File(Platform.resolvedExecutable).parent);
    try {
      await for (final e in Directory.systemTemp.list(followLinks: false)) {
        final base = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (e is Directory && base.startsWith(stagingPrefix) || e is File && base == 'choupiflix-update.ps1') {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Supprime les fichiers mis de côté pendant l'installation (`*.choupiflix-old`).
  /// Seulement à côté de l'exe et dans `data` : rien d'autre n'est parcouru,
  /// même si l'app est rangée dans un dossier plein d'autres fichiers.
  static Future<void> removeLeftovers(Directory appDir) async {
    for (final (dir, recursive) in [
      (appDir, false),
      (Directory('${appDir.path}${Platform.pathSeparator}data'), true),
    ]) {
      try {
        if (!dir.existsSync()) continue;
        await for (final f in dir.list(recursive: recursive, followLinks: false)) {
          if (f is File && f.path.endsWith(leftoverSuffix)) {
            try {
              await f.delete();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
  }

  /// Supprime les paquets téléchargés (`choupiflix-N.apk/zip`) déjà installés.
  static Future<void> removeDownloads(Directory dir, int installed) async {
    if (!dir.existsSync()) return;
    final name = RegExp(r'choupiflix-(\d+)\.(apk|zip)$');
    await for (final f in dir.list(followLinks: false)) {
      final n = int.tryParse(name.firstMatch(f.path)?.group(1) ?? '');
      if (f is File && n != null && n <= installed) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> check() async {
    if (!enabled || phase == UpdatePhase.downloading || phase == UpdatePhase.installing) return;
    try {
      final r = await _http
          .get(Uri.parse('$updateBase/version.json?b=$installedBuild'))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw UpdateError('HTTP ${r.statusCode}');
      final info = ReleaseInfo.fromJson(jsonDecode(utf8.decode(r.bodyBytes)));
      if (info == null) throw UpdateError('version.json illisible');
      latest = info;
      notifyListeners();
    } catch (e) {
      Diag.log('Mise à jour : vérification impossible ($e)');
    }
  }

  void skip() {
    if (latest != null) settings.skippedUpdate = latest!.build;
    notifyListeners();
  }

  /// Au démarrage : la mise à jour lancée la dernière fois a-t-elle réussi ?
  /// Renvoie un message à afficher, ou null.
  String? takeOutcome() {
    final pending = settings.pendingUpdate;
    if (pending == 0 || !enabled) return null;
    settings.pendingUpdate = 0;
    if (installedBuild < pending) _logInstallerTrace();
    return installedBuild >= pending
        ? 'Choupiflix est à jour (version $installedBuild).'
        : 'La mise à jour n\'a pas pu s\'installer. Tu peux réessayer depuis Réglages → Mise à jour.';
  }

  /// Journal de l'installation Windows (dans %TEMP%), écrit par l'installeur.
  static File get scriptLog => installLogFile();

  /// Ce que PowerShell affichait pendant l'installation (versions 27 et avant,
  /// qui installaient avec un script : utile au passage vers l'installeur intégré).
  static File get scriptTranscript =>
      File('${Directory.systemTemp.path}${Platform.pathSeparator}choupiflix-update-transcript.txt');

  /// Début d'une tentative dans [scriptLog], écrit par l'app juste avant de lancer l'installation.
  static const runHeader = '=== Choupiflix';

  /// Recopie dans le diagnostic ce que l'installation a fait lors de la dernière
  /// tentative, pour savoir à quelle étape l'installation a échoué.
  void _logInstallerTrace() {
    Diag.log('Mise à jour : la version $installedBuild est toujours là, échec de l\'installation');
    if (!Platform.isWindows) return;
    for (final line in installerReport(readText(scriptLog), readText(scriptTranscript))) {
      Diag.log('Mise à jour (installation) : $line');
    }
  }

  /// Lit un fichier texte quel que soit son encodage (UTF-8, UTF-16 de
  /// PowerShell, ou ANSI) ; null s'il n'existe pas ou est illisible.
  static String? readText(File f) {
    try {
      if (!f.existsSync()) return null;
      return decodeText(f.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  static String decodeText(List<int> b) {
    if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
      return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) b[i] | (b[i + 1] << 8)]);
    }
    final start = b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF ? 3 : 0;
    return utf8.decode(b.sublist(start), allowMalformed: true);
  }

  /// Lignes à recopier : celles de la dernière tentative du journal, puis les
  /// erreurs affichées par PowerShell (anciennes versions). Dit aussi
  /// clairement si l'installation ne s'est jamais lancée.
  static List<String> installerReport(String? log, String? transcript, {int max = 60}) {
    if (log == null) {
      return ['aucun journal (%TEMP%\\choupiflix-update.log introuvable) : l\'installation ne s\'est pas lancée'];
    }
    final lines = const LineSplitter().convert(log).where((l) => l.trim().isNotEmpty).toList();
    final start = lines.lastIndexWhere((l) => l.startsWith(runHeader));
    final run = start < 0 ? lines : lines.sublist(start);
    final out = <String>[...run.skip(run.length > max ? run.length - max : 0)];
    if (start >= 0 && run.length == 1) {
      out.add('l\'installation ne s\'est jamais lancée : bloquée par l\'antivirus ?');
    }
    if (transcript != null) {
      final errors = const LineSplitter()
          .convert(transcript)
          .map((l) => l.trim())
          .where(
            (l) =>
                RegExp(r'error|exception|denied|refus|cannot|impossible|line:|ligne', caseSensitive: false).hasMatch(l),
          )
          .toList();
      for (final e in errors.skip(errors.length > 20 ? errors.length - 20 : 0)) {
        out.add('PowerShell : $e');
      }
    }
    return out;
  }

  /// Télécharge, vérifie, puis lance l'installation.
  Future<void> install() async {
    final a = asset;
    final info = latest;
    if (a == null || info == null || phase == UpdatePhase.downloading || phase == UpdatePhase.installing) return;
    phase = UpdatePhase.downloading;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final file = await _download(a, info.build);
      phase = UpdatePhase.installing;
      notifyListeners();
      settings.pendingUpdate = info.build;
      if (Platform.isAndroid) {
        await _installAndroid(file);
        // L'installeur du système prend la main ; l'app sera relancée par lui.
        phase = UpdatePhase.idle;
        notifyListeners();
      } else {
        await _installWindows(file, info.build);
      }
    } catch (e) {
      settings.pendingUpdate = 0;
      Diag.log('Mise à jour : échec ($e)');
      phase = UpdatePhase.failed;
      error = e is UpdateError ? e.message : 'Téléchargement impossible. Vérifie ta connexion et réessaie.';
      notifyListeners();
    }
  }

  Future<File> _download(UpdateAsset a, int build) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final file = File('${dir.path}/choupiflix-$build.${Platform.isAndroid ? 'apk' : 'zip'}');
    final response = await _http.send(http.Request('GET', Uri.parse(a.url))).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) throw UpdateError('Le téléchargement a échoué (HTTP ${response.statusCode}).');
    final sink = file.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        final p = a.size == 0 ? 0.0 : received / a.size;
        if (p - progress >= 0.01 || p >= 1) {
          progress = p.clamp(0, 1);
          notifyListeners();
        }
      }
    } finally {
      await sink.close();
    }
    hasher.close();
    if (!isIntact(digest.value!.bytes, received, a)) {
      file.deleteSync();
      throw UpdateError('Le fichier reçu est incomplet ou abîmé. Réessaie dans un instant.');
    }
    return file;
  }

  static const _channel = MethodChannel('choupiflix/update');

  Future<void> _installAndroid(File apk) async {
    final allowed = await _channel.invokeMethod<bool>('canInstall') ?? false;
    if (!allowed) {
      await _channel.invokeMethod('openInstallSettings');
      throw UpdateError(
        'Autorise « Installer des applis inconnues » pour Choupiflix dans l\'écran qui vient de s\'ouvrir, '
        'puis appuie de nouveau sur « Mettre à jour ».',
      );
    }
    await _channel.invokeMethod('install', {'path': apk.path});
  }

  Future<void> _installWindows(File zip, int build) async {
    final exe = File(Platform.resolvedExecutable);
    final appDir = exe.parent;
    // Un dossier protégé (Program Files…) ne peut pas être modifié sans droits d'administrateur.
    try {
      final probe = File('${appDir.path}${Platform.pathSeparator}.choupiflix-test')..writeAsStringSync('ok');
      probe.deleteSync();
    } catch (_) {
      throw UpdateError(
        'Choupiflix est dans un dossier protégé. Déplace-le dans Documents, '
        'ou télécharge la nouvelle version depuis la page GitHub.',
      );
    }
    final staging = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}$stagingPrefix$build');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    await extractFileToDisk(zip.path, staging.path);
    final name = exe.uri.pathSegments.last;
    final installer = File('${staging.path}${Platform.pathSeparator}$name');
    if (!installer.existsSync()) throw UpdateError('Le paquet de mise à jour ne contient pas $name.');
    final files = staging.listSync(recursive: true).whereType<File>().length;
    Diag.log('Mise à jour : app dans ${appDir.path}');
    Diag.log('Mise à jour : version $build décompressée dans ${staging.path} ($files fichiers)');
    // Début de tentative dans le journal : au prochain démarrage, on saura si
    // l'installation s'est lancée, et jusqu'où elle est allée.
    try {
      scriptLog.writeAsStringSync(
        '$runHeader $installedBuild -> $build, ${DateTime.now().toIso8601String().substring(0, 19)}, '
        'app pid $pid, ${appDir.path}\n',
        mode: FileMode.append,
        flush: true,
      );
      if (scriptTranscript.existsSync()) scriptTranscript.deleteSync();
    } catch (e) {
      Diag.log('Mise à jour : journal d\'installation impossible à écrire ($e)');
    }
    await beforeExit?.call();
    // La NOUVELLE version s'installe elle-même : lancée depuis le dossier
    // temporaire, elle attend notre fermeture, remplace les fichiers et se relance.
    final Process p;
    try {
      p = await Process.start(
        installer.path,
        InstallArgs(pid: pid, target: appDir.path, build: build).toArgs(),
        workingDirectory: staging.path,
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      Diag.log('Mise à jour : installation impossible à lancer ($e)');
      throw UpdateError(
        'Impossible de lancer l\'installation (bloquée par l\'antivirus ?). '
        'Télécharge la nouvelle version depuis la page GitHub.',
      );
    }
    Diag.log('Mise à jour : installation lancée (pid ${p.pid}), fermeture pour installer la version $build');
    exit(0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
