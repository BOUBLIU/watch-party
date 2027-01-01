import 'dart:convert';
import 'dart:io';

import '../game/engine.dart' show GameError;
import '../services/addons.dart';
import '../services/secret_links.dart';

/// Ce que le PC de l'hôte fait pour l'autre appareil, pour qu'il ait le moins
/// possible à faire et à stocker :
/// - chercher les sources avec l'addon de l'hôte (l'invité·e n'a pas besoin
///   du sien quand le salon est ouvert) ;
/// - garder une sauvegarde de sa bibliothèque (« Reprendre », « Ma liste ») ;
/// - garder son journal de diagnostic, lisible dans les réglages de l'hôte.
class HostServices {
  HostServices({required this.dir, required this.addonUrls, AddonService? addons}) : addons = addons ?? AddonService();

  /// Dossier des données de l'app sur le PC de l'hôte.
  final Directory dir;
  final List<String> Function() addonUrls;
  final AddonService addons;

  static const maxBackupBytes = 2 * 1024 * 1024;
  static const maxDiagLines = 3000;

  static bool handles(String action) => action.startsWith('host.');

  static String _safe(String userId) {
    final s = userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    if (s.isEmpty) throw GameError('Appareil inconnu.');
    return s.length > 64 ? s.substring(0, 64) : s;
  }

  File _backup(String userId) => File('${dir.path}/choupiflix-sauvegarde-${_safe(userId)}.json');
  File diagFile(String userId) => File('${dir.path}/choupiflix-journal-${_safe(userId)}.log');

  Future<Object?> handle(String userId, String name, String action, Map<dynamic, dynamic> data) async {
    switch (action) {
      case 'host.streams':
        final urls = addonUrls();
        if (urls.isEmpty) throw GameError('Le PC de l\'hôte n\'a pas d\'addon.');
        final type = data['type'], id = data['id'];
        if (type is! String || id is! String || id.length > 200) throw GameError('Paramètre manquant : id');
        final res = await addons.streams(urls, type == 'series' ? 'series' : 'movie', id, fresh: data['fresh'] == true);
        return {
          'streams': [
            for (final s in res.streams) {'addon': s.addonName, ...s.toJson()},
          ],
        };
      case 'host.libraryBackup':
        final lib = data['library'];
        if (lib is! Map) throw GameError('Paramètre manquant : library');
        final text = jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'name': name, 'library': lib});
        if (text.length > maxBackupBytes) throw GameError('Sauvegarde trop grosse.');
        final f = _backup(userId);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(f.path);
        return null;
      case 'host.libraryRestore':
        final f = _backup(userId);
        if (!f.existsSync()) return null;
        try {
          return jsonDecode(await f.readAsString());
        } catch (_) {
          return null;
        }
      case 'host.diag':
        final lines = [
          for (final l in (data['lines'] as List? ?? const []).take(maxDiagLines))
            if (l is String) LinkSecrets.redact(l.length > 2000 ? l.substring(0, 2000) : l),
        ];
        if (lines.isEmpty) return null;
        final f = diagFile(userId);
        final old = f.existsSync() ? await f.readAsLines() : <String>[];
        if (old.isEmpty) old.add('# Journal de $name');
        final all = [...old, ...lines];
        final keep = all.length > maxDiagLines ? [all.first, ...all.skip(all.length - maxDiagLines + 1)] : all;
        await f.writeAsString('${keep.join('\n')}\n', flush: true);
        return null;
    }
    throw GameError('Action inconnue : $action');
  }

  /// Journaux reçus des autres appareils : (prénom, fichier).
  List<({String name, File file})> diagnostics() {
    if (!dir.existsSync()) return const [];
    final out = <({String name, File file})>[];
    for (final f in dir.listSync().whereType<File>()) {
      final base = f.uri.pathSegments.last;
      if (!base.startsWith('choupiflix-journal-') || !base.endsWith('.log')) continue;
      var name = base;
      try {
        final first = f.readAsLinesSync().firstOrNull ?? '';
        if (first.startsWith('# Journal de ')) name = first.substring('# Journal de '.length);
      } catch (_) {
        // Première ligne illisible : on garde le nom du fichier.
      }
      out.add((name: name, file: f));
    }
    return out;
  }
}
