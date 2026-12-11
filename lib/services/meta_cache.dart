import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../game/config.dart';
import '../game/taste.dart';

/// Fiches TMDB du swipe, gardées 30 jours sur le PC de l'hôte
/// (`choupiflix-meta.json`) : l'algo n'a pas à tout retélécharger à chaque
/// paquet. Ce n'est qu'un cache : le supprimer ne perd rien.
class MetaCache {
  MetaCache(this.file, {int Function()? clock}) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Null : en mémoire seulement (tests, mode test).
  final File? file;
  final int Function() _clock;

  final _metas = <String, TitleMeta>{};

  /// `movie:123` → identifiant IMDb.
  final _tmdb = <String, String>{};

  /// Titres sans fiche (inconnus de TMDB, pas d'identifiant IMDb) → date.
  final _missing = <String, int>{};
  bool _loaded = false;
  bool _dirty = false;
  Timer? _save;

  static const _missingDays = 7;
  int get _ttl => GameConfig.metaCacheDays * Duration.millisecondsPerDay;

  void _load() {
    if (_loaded) return;
    _loaded = true;
    final f = file;
    if (f == null || !f.existsSync()) return;
    try {
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return;
      final now = _clock();
      for (final m in (j['metas'] as List? ?? const [])) {
        if (m is! Map) continue;
        final meta = TitleMeta.fromJson(m.cast<String, dynamic>());
        if (meta.id.isEmpty || now - meta.fetchedAt > _ttl) continue;
        _metas[meta.id] = meta;
        _tmdb[_key(meta.type, meta.tmdbId)] = meta.id;
      }
      final missing = j['missing'];
      if (missing is Map) {
        for (final e in missing.entries) {
          final at = (e.value as num?)?.toInt() ?? 0;
          if (now - at < _missingDays * Duration.millisecondsPerDay) _missing['${e.key}'] = at;
        }
      }
    } catch (_) {
      // Cache abîmé : on repart de zéro.
    }
  }

  static String _key(String type, int tmdbId) => '${type == 'series' ? 'tv' : 'movie'}:$tmdbId';

  bool _fresh(TitleMeta m) => _clock() - m.fetchedAt < _ttl;

  TitleMeta? get(String imdbId) {
    _load();
    final m = _metas[imdbId];
    return m != null && _fresh(m) ? m : null;
  }

  TitleMeta? byTmdb(String type, int tmdbId) {
    _load();
    final id = _tmdb[_key(type, tmdbId)];
    return id == null ? null : get(id);
  }

  /// Déjà cherché récemment sans succès.
  bool missing(String key) {
    _load();
    final at = _missing[key];
    return at != null && _clock() - at < _missingDays * Duration.millisecondsPerDay;
  }

  static String tmdbKey(String type, int tmdbId) => _key(type, tmdbId);

  void put(TitleMeta m) {
    _load();
    _metas[m.id] = m;
    _tmdb[_key(m.type, m.tmdbId)] = m.id;
    _missing.remove(m.id);
    _scheduleSave();
  }

  void markMissing(String key) {
    _load();
    _missing[key] = _clock();
    _scheduleSave();
  }

  void _scheduleSave() {
    _dirty = true;
    if (file == null) return;
    _save?.cancel();
    _save = Timer(const Duration(seconds: 5), flush);
  }

  /// Écrit le cache (fichier temporaire puis renommage : jamais à moitié écrit).
  Future<void> flush() async {
    _save?.cancel();
    final f = file;
    if (f == null || !_dirty) return;
    _dirty = false;
    final now = _clock();
    final json = jsonEncode({
      'metas': [
        for (final m in _metas.values)
          if (now - m.fetchedAt < _ttl) m.toJson(),
      ],
      'missing': _missing,
    });
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // Disque plein ou dossier en lecture seule : tant pis, ce n'est qu'un cache.
    }
  }
}
