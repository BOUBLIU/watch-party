import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Installation d'une mise à jour sur Windows, sans script PowerShell.
///
/// L'ancienne version décompresse la nouvelle dans un dossier temporaire, puis
/// lance `Choupiflix.exe --choupiflix-install …` DEPUIS ce dossier et se ferme.
/// C'est donc toujours le code de la NOUVELLE version qui s'installe : une
/// correction de l'installation profite tout de suite à la mise à jour en cours.
///
/// Dans ce mode, aucune fenêtre ne s'ouvre (pas d'interface), le salon et le
/// lecteur ne démarrent pas : on attend la fin de l'ancienne version, on garde
/// une copie des fichiers remplacés, on copie, on relance, et c'est tout.
///
/// CONTRAT ENTRE VERSIONS : ces arguments ne doivent jamais changer de nom ni
/// de sens, car une version les envoie à la suivante.
class InstallArgs {
  InstallArgs({required this.pid, required this.target, required this.build});

  static const flag = '--choupiflix-install';

  /// Processus de l'ancienne version, à attendre.
  final int pid;

  /// Dossier de l'app à mettre à jour.
  final String target;

  /// Version installée (pour le journal).
  final int build;

  List<String> toArgs() => [flag, '--pid', '$pid', '--target', target, '--build', '$build'];

  /// null si l'app n'a pas été lancée en mode installation.
  static InstallArgs? parse(List<String> args) {
    if (args.isEmpty || args.first != flag) return null;
    String? value(String name) {
      final i = args.indexOf(name);
      return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
    }

    final pid = int.tryParse(value('--pid') ?? '');
    final target = value('--target');
    if (pid == null || target == null || target.isEmpty) return null;
    return InstallArgs(pid: pid, target: target, build: int.tryParse(value('--build') ?? '') ?? 0);
  }
}

/// Fichiers mis de côté quand ils ne pouvaient pas être remplacés (encore
/// ouverts) : supprimés par l'app au démarrage suivant.
const leftoverSuffix = '.choupiflix-old';

String _rel(String path, String root) {
  final r = path.substring(root.length);
  return r.startsWith(Platform.pathSeparator) || r.startsWith('/') ? r.substring(1) : r;
}

String _join(String dir, String rel) => '$dir${Platform.pathSeparator}$rel';

/// Fichiers d'un dossier, avec leur chemin relatif.
List<(String, File)> _files(Directory dir) {
  final root = dir.absolute.path;
  return [
    for (final f in dir.listSync(recursive: true, followLinks: false).whereType<File>())
      if (!f.path.endsWith(leftoverSuffix)) (_rel(f.absolute.path, root), f),
  ];
}

/// Copie un fichier à sa place. Un fichier qui ne peut pas être écrasé (encore
/// ouvert, antivirus…) est d'abord renommé à côté : Windows permet de renommer
/// un fichier en cours d'utilisation.
Future<void> placeFile(
  File from,
  String dest, {
  required void Function(String) log,
  int attempts = 6,
  Duration pause = const Duration(seconds: 2),
}) async {
  Directory(File(dest).parent.path).createSync(recursive: true);
  for (var i = 1; ; i++) {
    try {
      from.copySync(dest);
      return;
    } catch (e) {
      log('Attempt $i for $dest: $e');
      if (i >= attempts) rethrow;
      try {
        final d = File(dest);
        if (d.existsSync()) {
          d.renameSync('$dest.${DateTime.now().microsecondsSinceEpoch}$leftoverSuffix');
          log('Renamed aside: $dest');
        }
      } catch (e) {
        log('Rename failed: $e');
      }
      await Future<void>.delayed(pause);
    }
  }
}

/// Remplace dans [target] les fichiers de la nouvelle version ([source]).
///
/// Seuls les fichiers que la mise à jour remplace sont copiés dans [backup]
/// avant, puis remis en place si la copie échoue : rien d'autre dans le dossier
/// de l'app n'est lu ni modifié. Renvoie vrai si la nouvelle version est en place.
Future<bool> replaceFiles({
  required Directory source,
  required Directory target,
  required Directory backup,
  required void Function(String) log,
  int attempts = 6,
  Duration pause = const Duration(seconds: 2),
}) async {
  final files = _files(source);
  log('Source has ${files.length} files');
  var saved = false;
  try {
    if (backup.existsSync()) backup.deleteSync(recursive: true);
    for (final (rel, _) in files) {
      final old = File(_join(target.path, rel));
      if (!old.existsSync()) continue;
      final copy = File(_join(backup.path, rel));
      copy.parent.createSync(recursive: true);
      old.copySync(copy.path);
    }
    saved = true;
  } catch (e) {
    log('Backup failed (installing anyway): $e');
  }
  try {
    for (final (rel, f) in files) {
      await placeFile(f, _join(target.path, rel), log: log, attempts: attempts, pause: pause);
    }
    log('Copied ${files.length} files to ${target.path}');
    return true;
  } catch (e) {
    log('Update failed: $e');
    if (saved) {
      log('Restoring previous version');
      try {
        for (final (rel, f) in _files(backup)) {
          await placeFile(f, _join(target.path, rel), log: log, attempts: attempts, pause: pause);
        }
      } catch (e) {
        log('Restore failed: $e');
      }
    }
    return false;
  }
}

/// Journal de l'installation (lu par l'app au démarrage suivant).
File installLogFile() => File(_join(Directory.systemTemp.path, 'choupiflix-update.log'));

/// Mode installation : appelé par `main` à la place de l'interface. Ne revient pas.
Future<Never> runWindowsInstall(InstallArgs a) async {
  final logFile = installLogFile();
  void log(String m) {
    try {
      logFile.writeAsStringSync(
        '${DateTime.now().toIso8601String().substring(0, 19)} $m\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Journal de l'installation non écrit : l'installation continue.
    }
  }

  try {
    final self = File(Platform.resolvedExecutable);
    final source = self.parent;
    final exeName = self.uri.pathSegments.last;
    final target = Directory(a.target);
    final exePath = _join(target.path, exeName);
    log('Installer started: version ${a.build}, pid $pid, from ${source.path}');
    log('Update: ${source.path} -> ${target.path}');
    log('Waiting for Choupiflix (${a.pid}) to exit');
    log(waitForOldVersion(a.pid, exePath));
    final ok = await replaceFiles(
      source: source,
      target: target,
      backup: Directory(_join(Directory.systemTemp.path, 'choupiflix-previous-version')),
      log: log,
    );
    if (ok) log('Files replaced');
    try {
      final p = await Process.start(exePath, const [], workingDirectory: target.path, mode: ProcessStartMode.detached);
      log('Choupiflix started (pid ${p.pid})');
    } catch (e) {
      log('Could not start Choupiflix: $e');
    }
  } catch (e) {
    log('Unexpected error: $e');
  }
  exit(0);
}

/// Attend la fermeture de l'ancienne version (30 s au plus), puis la ferme si
/// elle traîne encore (fenêtre fermée mais lecteur bloqué). Avant de fermer, on
/// vérifie que ce processus est bien Choupiflix, lancé depuis le dossier de
/// l'app : aucun autre programme ne peut être fermé. Renvoie une ligne pour le journal.
String waitForOldVersion(int processId, String exePath) {
  const synchronize = 0x00100000, terminate = 0x0001, queryLimited = 0x1000;
  const waitTimeout = 0x102;
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final openProcess = k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>(
      'OpenProcess',
    );
    final waitFor = k32.lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>('WaitForSingleObject');
    final terminateProcess = k32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>(
      'TerminateProcess',
    );
    final closeHandle = k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
    final queryName = k32
        .lookupFunction<
          Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
          int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
        >('QueryFullProcessImageNameW');

    final h = openProcess(synchronize | terminate | queryLimited, 0, processId);
    if (h == 0) return 'Choupiflix already closed';
    try {
      final buf = calloc<Uint16>(1024);
      final size = calloc<Uint32>()..value = 1024;
      String path;
      try {
        path = queryName(h, 0, buf.cast(), size) != 0 ? buf.cast<Utf16>().toDartString(length: size.value) : '';
      } finally {
        calloc.free(buf);
        calloc.free(size);
      }
      if (waitFor(h, 30000) != waitTimeout) return 'Choupiflix closed';
      if (path.toLowerCase() != File(exePath).absolute.path.toLowerCase()) {
        return 'Still running after 30 s, but $path is not $exePath: not touched';
      }
      terminateProcess(h, 0);
      waitFor(h, 5000);
      return 'Still running after 30 s: closed';
    } finally {
      closeHandle(h);
    }
  } catch (e) {
    // Sans accès au système : on laisse le temps à l'app de se fermer.
    sleep(const Duration(seconds: 5));
    return 'Could not watch the old version ($e), waited 5 s';
  }
}
