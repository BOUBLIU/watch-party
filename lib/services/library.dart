import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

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
    for (final k in const ['lib.entries', 'lib.episodes', 'lib.myList']) {
      _prefs.remove('test.$k');
    }
    notifyListeners();
  }

  final _entries = <String, WatchEntry>{};
  final _episodes = <String, double>{};
  final _myList = <String, MetaItem>{};

  /// Au-delà de cette proportion, c'est considéré comme vu.
  static const finishedAt = 0.92;

  void _load() {
    try {
      final e = jsonDecode(_prefs.getString('${_prefix}lib.entries') ?? '{}') as Map;
      for (final v in e.values) {
        final entry = WatchEntry.fromJson(v);
        if (entry != null) _entries[entry.metaId] = entry;
      }
      final ep = jsonDecode(_prefs.getString('${_prefix}lib.episodes') ?? '{}') as Map;
      ep.forEach((k, v) => _episodes[k.toString()] = (v as num).toDouble());
      final l = jsonDecode(_prefs.getString('${_prefix}lib.myList') ?? '[]') as List;
      for (final m in l) {
        final item = MetaItem.fromJson(m);
        if (item != null) _myList[item.id] = item;
      }
    } catch (_) {
      // Données corrompues : on repart de zéro plutôt que de planter.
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
    } else {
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
    _save();
    notifyListeners();
    return removed;
  }

  /// Annule [remove].
  void restore(WatchEntry entry) {
    _entries[entry.metaId] = entry;
    _save();
    notifyListeners();
  }

  // ------------------------------------------------------------ Ma liste

  List<MetaItem> get myList => _myList.values.toList().reversed.toList();
  bool inMyList(String id) => _myList.containsKey(id);

  void toggleMyList(MetaItem item) {
    if (_myList.remove(item.id) == null) _myList[item.id] = item;
    _save();
    notifyListeners();
  }
}
