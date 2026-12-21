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
/// Même logique sur Android (installeur du système) et Windows (script qui
/// remplace les fichiers une fois l'app fermée, puis la relance).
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
    if (Platform.isWindows) unawaited(Future(removeLeftovers));
    Timer(const Duration(seconds: 8), check);
    _timer = Timer.periodic(const Duration(hours: 3), (_) => check());
  }

  /// Supprime les fichiers mis de côté par le script de mise à jour
  /// (`*.choupiflix-old`, encore utilisés pendant l'installation).
  static void removeLeftovers() {
    try {
      final appDir = File(Platform.resolvedExecutable).parent;
      for (final f in appDir.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.choupiflix-old')) continue;
        try {
          f.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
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

  /// Journal du script d'installation Windows (dans %TEMP%).
  static File get scriptLog => File('${Directory.systemTemp.path}${Platform.pathSeparator}choupiflix-update.log');

  /// Tout ce que PowerShell a affiché (erreurs comprises) pendant l'installation.
  static File get scriptTranscript =>
      File('${Directory.systemTemp.path}${Platform.pathSeparator}choupiflix-update-transcript.txt');

  /// Début d'une tentative dans [scriptLog], écrit par l'app juste avant de lancer le script.
  static const runHeader = '=== Choupiflix';

  /// Recopie dans le diagnostic ce que le script a fait lors de la dernière
  /// tentative, pour savoir à quelle étape l'installation a échoué.
  void _logInstallerTrace() {
    Diag.log('Mise à jour : la version $installedBuild est toujours là, échec de l\'installation');
    if (!Platform.isWindows) return;
    for (final line in installerReport(readText(scriptLog), readText(scriptTranscript))) {
      Diag.log('Mise à jour (script) : $line');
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
  /// erreurs affichées par PowerShell. Dit aussi clairement si le script ne
  /// s'est jamais lancé.
  static List<String> installerReport(String? log, String? transcript, {int max = 60}) {
    if (log == null) {
      return ['aucun journal (%TEMP%\\choupiflix-update.log introuvable) : le script ne s\'est pas lancé'];
    }
    final lines = const LineSplitter().convert(log).where((l) => l.trim().isNotEmpty).toList();
    final start = lines.lastIndexWhere((l) => l.startsWith(runHeader));
    final run = start < 0 ? lines : lines.sublist(start);
    final out = <String>[...run.skip(run.length > max ? run.length - max : 0)];
    if (start >= 0 && run.length == 1) {
      out.add('le script ne s\'est jamais lancé : PowerShell bloqué (antivirus, stratégie de l\'ordinateur) ?');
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
    final tmp = (await getTemporaryDirectory()).path;
    final staging = Directory('$tmp${Platform.pathSeparator}choupiflix-update-$build');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    await extractFileToDisk(zip.path, staging.path);
    final name = exe.uri.pathSegments.last;
    if (!File('${staging.path}${Platform.pathSeparator}$name').existsSync()) {
      throw UpdateError('Le paquet de mise à jour ne contient pas $name.');
    }
    final files = staging.listSync(recursive: true).whereType<File>().length;
    Diag.log('Mise à jour : app dans ${appDir.path}');
    Diag.log('Mise à jour : version $build décompressée dans ${staging.path} ($files fichiers)');
    final script = File('$tmp${Platform.pathSeparator}choupiflix-update.ps1')..writeAsStringSync(windowsUpdateScript);
    final args = [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      script.path,
      '-AppPid',
      '$pid',
      '-Source',
      staging.path,
      '-Target',
      appDir.path,
      '-Exe',
      name,
    ];
    // Début de tentative dans le journal du script : au prochain démarrage, on
    // saura si le script s'est lancé, et jusqu'où il est allé.
    try {
      scriptLog.writeAsStringSync(
        '$runHeader $installedBuild -> $build, ${DateTime.now().toIso8601String().substring(0, 19)}, '
        'app pid $pid, ${appDir.path}\n',
        mode: FileMode.append,
        flush: true,
      );
      if (scriptTranscript.existsSync()) scriptTranscript.deleteSync();
    } catch (e) {
      Diag.log('Mise à jour : journal du script impossible à écrire ($e)');
    }
    await beforeExit?.call();
    final Process ps;
    try {
      ps = await Process.start('powershell.exe', args, workingDirectory: tmp, mode: ProcessStartMode.detached);
    } catch (e) {
      Diag.log('Mise à jour : PowerShell impossible à lancer ($e)');
      throw UpdateError(
        'Impossible de lancer l\'installation (PowerShell refusé). '
        'Télécharge la nouvelle version depuis la page GitHub.',
      );
    }
    Diag.log('Mise à jour : PowerShell lancé (pid ${ps.pid}), fermeture pour installer la version $build');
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

/// Remplace les fichiers une fois Choupiflix fermé, puis le relance.
/// En cas d'échec, l'ancienne version est remise en place.
/// (ASCII uniquement : Windows PowerShell lit les scripts sans BOM en ANSI.)
const windowsUpdateScript = r'''
param([int]$AppPid, [string]$Source, [string]$Target, [string]$Exe)
$log = Join-Path $env:TEMP 'choupiflix-update.log'
function Log($m) { Add-Content -LiteralPath $log -Value ("{0:u} {1}" -f (Get-Date), $m) -Encoding UTF8 }
function Err($e) {
  $x = $e.Exception
  if ($x -eq $null) { return "$e" }
  return ('[{0} 0x{1:X8}] {2}' -f $x.GetType().Name, $x.HResult, $x.Message)
}
# Any error not handled below is written to the log with its line.
trap { Log ('Unexpected error at line {0}: {1}' -f $_.InvocationInfo.ScriptLineNumber, (Err $_)); continue }
try { Start-Transcript -LiteralPath (Join-Path $env:TEMP 'choupiflix-update-transcript.txt') -Force | Out-Null } catch {}
$exePath = Join-Path $Target $Exe
Log ('Script started: PowerShell {0}, user {1}, pid {2}' -f $PSVersionTable.PSVersion, $env:USERNAME, $PID)
Log "Update: $Source -> $Target"
Log ('Source has {0} files, exe present: {1}; target exe present: {2}' -f @(Get-ChildItem -LiteralPath $Source -Recurse -File -Force -ErrorAction SilentlyContinue).Count, (Test-Path -LiteralPath (Join-Path $Source $Exe)), (Test-Path -LiteralPath $exePath))

Log "Waiting for Choupiflix ($AppPid) to exit"
$app = Get-Process -Id $AppPid -ErrorAction SilentlyContinue
if (-not $app) { Log 'Choupiflix already closed' }
elseif (-not $app.WaitForExit(30000)) { Log 'Still running after 30 s' }
else { Log 'Choupiflix closed' }
# Any other Choupiflix still running from this folder (hidden window, second copy)
# keeps the files locked: close it.
for ($i = 1; $i -le 10; $i++) {
  $others = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exePath })
  if ($others.Count -eq 0) { break }
  Log ("Closing {0} running copy(ies): {1}" -f $others.Count, (($others | ForEach-Object { $_.Id }) -join ', '))
  $others | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 1
}
Start-Sleep -Seconds 1

# Which running programs have files of the app open (to explain a locked file).
function Log-Lockers {
  $found = $false
  foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
    try {
      $mods = @($p.Modules | Where-Object { $_.FileName -and $_.FileName.StartsWith($Target, [StringComparison]::OrdinalIgnoreCase) })
      if ($mods.Count -gt 0) { Log ('In use by {0} (pid {1}): {2}' -f $p.ProcessName, $p.Id, $mods[0].FileName); $found = $true }
    } catch {}
  }
  if (-not $found) { Log 'No program has the app files loaded (antivirus or cloud sync may hold them)' }
}

# Copies every file of $From into $To. A file that cannot be overwritten (still
# in use, antivirus scan...) is renamed aside first: Windows allows renaming a
# file in use. The leftovers (*.choupiflix-old) are deleted by the app.
function Copy-Tree($From, $To) {
  $root = (Get-Item -LiteralPath $From).FullName.TrimEnd('\', '/')
  $count = 0
  foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Force)) {
    $dest = Join-Path $To $f.FullName.Substring($root.Length).TrimStart('\', '/')
    $dir = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $done = $false
    for ($i = 1; $i -le 6 -and -not $done; $i++) {
      try {
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force -ErrorAction Stop
        $done = $true
      } catch {
        Log "Attempt ${i} for ${dest}: $(Err $_)"
        if ($i -eq 1) { Log-Lockers }
        try {
          if (Test-Path -LiteralPath $dest) {
            $aside = '{0}.{1}.choupiflix-old' -f (Split-Path -Leaf $dest), [DateTime]::Now.Ticks
            Rename-Item -LiteralPath $dest -NewName $aside -Force -ErrorAction Stop
            Log "Renamed aside: $dest"
          }
        } catch { Log "Rename failed: $(Err $_)" }
        Start-Sleep -Seconds 2
      }
    }
    if (-not $done) { throw "cannot write $dest" }
    $count++
  }
  Log "Copied $count files to $To"
}

$backup = Join-Path $env:TEMP 'choupiflix-previous-version'
$saved = $false
try {
  if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop }
  Copy-Tree $Target $backup
  $saved = $true
} catch { Log "Backup failed (installing anyway): $(Err $_)" }
try {
  Copy-Tree $Source $Target
  Log 'Files replaced'
} catch {
  Log "Update failed: $(Err $_)"
  if ($saved) {
    Log 'Restoring previous version'
    try { Copy-Tree $backup $Target } catch { Log "Restore failed: $(Err $_)" }
  }
}
# Normal window: without it, the app may start hidden like this script.
try {
  $p = Start-Process -FilePath $exePath -WorkingDirectory $Target -WindowStyle Normal -PassThru -ErrorAction Stop
  Log "Choupiflix started (pid $($p.Id))"
} catch { Log "Could not start Choupiflix: $(Err $_)" }
Remove-Item -LiteralPath $Source -Recurse -Force -ErrorAction SilentlyContinue
try { Stop-Transcript | Out-Null } catch {}
''';
