import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'diag.dart';

/// Où en est-on dans un film ou une série (pour « Reprendre »).
class WatchEntry {
  WatchEntry({
    required this.metaId,
    required this.type,
    required this.name,
    required this.videoId,
    required this.position,
    required this.duration,
    required this.updatedAt,
    this.poster,
    this.background,
    this.episodeLabel,
    this.finished = false,
  });

  final String metaId;
  final String type;
  final String name;
  final String videoId;
  final String? poster;
  final String? background;
  final String? episodeLabel;

  /// Secondes.
  final double position;
  final double duration;
  final int updatedAt;

  /// Épisode terminé : on proposera le suivant.
  final bool finished;

  double get fraction => duration > 0 ? (position / duration).clamp(0.0, 1.0) : 0;
  Duration get positionDuration => Duration(milliseconds: (position * 1000).round());

  Map<String, dynamic> toJson() => {
    'metaId': metaId,
    'type': type,
    'name': name,
    'videoId': videoId,
    'position': position,
    'duration': duration,
    'updatedAt': updatedAt,
    'poster': poster,
    'background': background,
    'episodeLabel': episodeLabel,
    'finished': finished,
  };

  static WatchEntry? fromJson(Object? j) {
    if (j is! Map || j['metaId'] == null || j['videoId'] == null) return null;
    return WatchEntry(
      metaId: j['metaId'].toString(),
      type: (j['type'] as String?) ?? 'movie',
      name: (j['name'] as String?) ?? '',
      videoId: j['videoId'].toString(),
      position: (j['position'] as num?)?.toDouble() ?? 0,
      duration: (j['duration'] as num?)?.toDouble() ?? 0,
      updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
      poster: j['poster'] as String?,
      background: j['background'] as String?,
      episodeLabel: j['episodeLabel'] as String?,
      finished: j['finished'] == true,
    );
  }
}

/// Bibliothèque locale : progression (« Reprendre ») et « Ma liste ».
/// Tout reste sur l'appareil.
class Library extends ChangeNotifier {
  Library._(this._prefs) {
    _load();
  }

  static Future<Library> load() async => Library._(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  /// Mode test : « Reprendre » et « Ma liste » à part (préfixe `test.`).
  String _prefix = '';
  bool get testProfile => _prefix.isNotEmpty;

  void useTestProfile(bool test) {
    final p = test ? 'test.' : '';
    if (p == _prefix) return;
    flush();
    _prefix = p;
    _entries.clear();
    _episodes.clear();
    _myList.clear();
    _removed.clear();
    _myListAt = 0;
    _load();
    notifyListeners();
  }

  /// Efface « Reprendre » et « Ma liste » du mode test (jamais les vrais).
  void clearTestProfile() {
    if (testProfile) {
      _saveTimer?.cancel();
      _entries.clear();
      _episodes.clear();
      _myList.clear();
    }
    if (testProfile) {
      _removed.clear();
      _myListAt = 0;
    }
    for (final k in const ['lib.entries', 'lib.episodes', 'lib.myList', 'lib.removed', 'lib.myListAt']) {
      _prefs.remove('test.$k');
    }
    notifyListeners();
  }

  final _entries = <String, WatchEntry>{};
  final _episodes = <String, double>{};
  final _myList = <String, MetaItem>{};

  /// Titres retirés de « Reprendre » (date) : une sauvegarde plus ancienne ne
  /// doit pas les faire revenir.
  final _removed = <String, int>{};

  /// Dernière modification de « Ma liste » (la plus récente l'emporte entière).
  int _myListAt = 0;

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Au-delà de cette proportion, c'est considéré comme vu.
  static const finishedAt = 0.92;

  void _load() {
    // Chaque partie est lue à part : une donnée abîmée ne fait pas perdre les
    // autres (sinon la sauvegarde suivante les effacerait).
    void part(String key, void Function(Object? json) read) {
      try {
        final raw = _prefs.getString('$_prefix$key');
        if (raw != null) read(jsonDecode(raw));
      } catch (_) {
        // Partie abîmée : ignorée, les autres sont gardées.
        Diag.log('Bibliothèque : « $key » illisible, ignorée');
      }
    }

    part('lib.entries', (e) {
      if (e is! Map) return;
      for (final v in e.values) {
        final entry = WatchEntry.fromJson(v);
        if (entry != null) _entries[entry.metaId] = entry;
      }
    });
    part('lib.episodes', (ep) {
      if (ep is! Map) return;
      ep.forEach((k, v) {
        if (v is num) _episodes[k.toString()] = v.toDouble();
      });
    });
    part('lib.myList', (l) {
      if (l is! List) return;
      for (final m in l) {
        final item = MetaItem.fromJson(m);
        if (item != null) _myList[item.id] = item;
      }
    });
    part('lib.removed', (r) {
      if (r is! Map) return;
      r.forEach((k, v) {
        if (v is num) _removed[k.toString()] = v.toInt();
      });
    });
    try {
      _myListAt = _prefs.getInt('${_prefix}lib.myListAt') ?? 0;
    } catch (_) {
      // Valeur d'un autre type (ancienne version) : « Ma liste » repart sans date.
    }
  }

  Timer? _saveTimer;

  /// Pendant la lecture, les écritures sont regroupées (une toutes les 15 s au
  /// plus) au lieu de réécrire les réglages à chaque mise à jour.
  void _saveSoon() {
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(seconds: 15), _save);
  }

  /// Écrit tout de suite ce qui attend (à la pause, en quittant le lecteur).
  void flush() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _save();
    }
  }

  void _save() {
    _prefs.setString('${_prefix}lib.entries', jsonEncode(_entries.map((k, v) => MapEntry(k, v.toJson()))));
    _prefs.setString('${_prefix}lib.episodes', jsonEncode(_episodes));
    _prefs.setString(
      '${_prefix}lib.myList',
      jsonEncode([
        for (final m in _myList.values) {'id': m.id, 'type': m.type, 'name': m.name, 'poster': m.poster},
      ]),
    );
    _prefs.setString('${_prefix}lib.removed', jsonEncode(_removed));
    _prefs.setInt('${_prefix}lib.myListAt', _myListAt);
  }

  /// « Reprendre » : du plus récent au plus ancien.
  List<WatchEntry> get continueWatching => _entries.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  WatchEntry? entryFor(String metaId) => _entries[metaId];

  /// Progression d'un épisode (0 à 1), ou null s'il n'a jamais été lancé.
  double? episodeProgress(String videoId) => _episodes[videoId];

  /// Enregistre la position. Appelé régulièrement pendant la lecture.
  void record(MediaInfo m, double position, double duration) {
    final metaId = m.metaId;
    if (metaId == null || duration < 60 || position < 0) return;
    final fraction = position / duration;
    final finished = fraction >= finishedAt;
    // On ne garde pas les tout débuts (film lancé puis arrêté par erreur).
    if (!finished && position < 15) return;
    final videoId = m.videoId ?? metaId;
    _episodes[videoId] = finished ? 1.0 : fraction;
    if (finished && m.metaType != 'series') {
      _entries.remove(metaId);
      _removed[metaId] = _now();
    } else {
      _removed.remove(metaId);
      _entries[metaId] = WatchEntry(
        metaId: metaId,
        type: m.metaType ?? 'movie',
        name: m.name ?? m.title,
        videoId: videoId,
        position: position,
        duration: duration,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        poster: m.poster,
        background: m.background,
        episodeLabel: m.episodeLabel,
        finished: finished,
      );
    }
    finished ? _save() : _saveSoon();
    notifyListeners();
  }

  /// Retire de « Reprendre » ; renvoie l'entrée pour pouvoir l'annuler.
  WatchEntry? remove(String metaId) {
    final removed = _entries.remove(metaId);
    if (removed == null) return null;
    _removed[metaId] = _now();
    _save();
    notifyListeners();
    return removed;
  }

  /// Annule [remove].
  void restore(WatchEntry entry) {
    _entries[entry.metaId] = entry;
    _removed.remove(entry.metaId);
    _save();
    notifyListeners();
  }

  // ------------------------------------------------------------ Ma liste

  List<MetaItem> get myList => _myList.values.toList().reversed.toList();
  bool inMyList(String id) => _myList.containsKey(id);

  void toggleMyList(MetaItem item) {
    if (_myList.remove(item.id) == null) _myList[item.id] = item;
    _myListAt = _now();
    _save();
    notifyListeners();
  }

  // ------------------------------------------------- Sauvegarde sur l'hôte

  bool get isEmpty => _entries.isEmpty && _episodes.isEmpty && _myList.isEmpty;

  /// Tout ce qu'il faut pour reconstruire la bibliothèque sur un autre appareil.
  Map<String, dynamic> exportJson() => {
    'entries': [for (final e in _entries.values) e.toJson()],
    'episodes': _episodes,
    'myList': [
      for (final m in _myList.values) {'id': m.id, 'type': m.type, 'name': m.name, 'poster': m.poster},
    ],
    'myListAt': _myListAt,
    'removed': _removed,
  };

  /// Fusionne une sauvegarde (celle gardée par le PC de l'hôte) : pour chaque
  /// titre, la position la plus récente l'emporte ; un titre retiré depuis
  /// ne revient pas. Renvoie vrai si quelque chose a changé.
  bool merge(Object? backup) {
    if (backup is! Map) return false;
    var changed = false;
    final removed = backup['removed'];
    if (removed is Map) {
      removed.forEach((k, v) {
        final id = k.toString(), at = (v as num?)?.toInt() ?? 0;
        if (at > (_removed[id] ?? 0)) {
          _removed[id] = at;
          if ((_entries[id]?.updatedAt ?? at) < at) {
            _entries.remove(id);
            changed = true;
          }
        }
      });
    }
    for (final j in (backup['entries'] as List? ?? const [])) {
      final e = WatchEntry.fromJson(j);
      if (e == null || (_removed[e.metaId] ?? 0) >= e.updatedAt) continue;
      final mine = _entries[e.metaId];
      if (mine == null || mine.updatedAt < e.updatedAt) {
        _entries[e.metaId] = e;
        changed = true;
      }
    }
    final eps = backup['episodes'];
    if (eps is Map) {
      eps.forEach((k, v) {
        final f = (v as num?)?.toDouble();
        if (f != null && f > (_episodes[k.toString()] ?? -1)) {
          _episodes[k.toString()] = f;
          changed = true;
        }
      });
    }
    final listAt = (backup['myListAt'] as num?)?.toInt() ?? 0;
    final list = backup['myList'];
    if (list is List && (listAt > _myListAt || (_myList.isEmpty && _myListAt == 0 && list.isNotEmpty))) {
      _myList.clear();
      for (final m in list) {
        final item = MetaItem.fromJson(m);
        if (item != null) _myList[item.id] = item;
      }
      _myListAt = listAt;
      changed = true;
    }
    if (changed) {
      _save();
      notifyListeners();
    }
    return changed;
  }
}
