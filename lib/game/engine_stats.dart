part of 'engine.dart';

const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

double? _mean(Iterable<num> v) => v.isEmpty ? null : v.fold<double>(0, (t, x) => t + x) / v.length;

/// Test « dans l'année [year] » (toujours vrai sans année). Les bornes sont
/// calculées une fois : le test est appelé des milliers de fois par vue.
bool Function(int ms) _yearTest(int? year) {
  if (year == null) return (_) => true;
  final start = DateTime(year).millisecondsSinceEpoch, end = DateTime(year + 1).millisecondsSinceEpoch;
  return (ms) => ms >= start && ms < end;
}

/// Moments rangés par vidéo (dans l'ordre d'ajout), pour ne pas tout parcourir
/// à chaque moment affiché.
Map<String, List<Moment>> _momentsByVideo(Iterable<Moment> moments) {
  final out = <String, List<Moment>>{};
  for (final m in moments) {
    (out[m.videoId] ??= []).add(m);
  }
  return out;
}

DateTime _day(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(d.year, d.month, d.day);
}

/// Stats et souvenirs : temps passé ensemble, notes, paris gagnés, frise.
extension GameStats on GameEngine {
  /// Temps de lecture en séance avec les deux connectés (appelé par le serveur
  /// à intervalle régulier pendant la lecture).
  void recordTogether(int seconds, {required String metaId, required String videoId, required String title}) {
    if (seconds <= 0) return;
    final t = now();
    final last = data.segments.isEmpty ? null : data.segments.last;
    final gap = GameConfig.togetherTick.inMilliseconds * 2 + 1000;
    if (last != null && last.videoId == videoId && t - last.end <= gap) {
      last.end = t;
    } else {
      data.segments.add(Segment(start: t - seconds * 1000, end: t, metaId: metaId, videoId: videoId, title: title));
    }
    onQuietChange();
  }

  /// « Moment préféré » : position + note facultative.
  Moment addMoment(
    String userId, {
    required String videoId,
    required String metaId,
    required String type,
    required String title,
    required double position,
    String? note,
  }) {
    _player(userId);
    final n = note?.trim();
    if (n != null && n.length > GameConfig.commentMaxLength) {
      throw GameError('${GameConfig.commentMaxLength} caractères maximum.');
    }
    final m = Moment(
      id: _id('m'),
      userId: userId,
      videoId: videoId,
      metaId: metaId,
      type: type,
      title: title,
      position: position,
      note: (n == null || n.isEmpty) ? null : n,
      at: now(),
    );
    data.moments.add(m);
    if (_sharedWith(m) != null) notifyOthers(userId, 'Moment partagé ! Vous avez marqué le même passage de $title 💞');
    _changed();
    return m;
  }

  /// Autre joueur ayant marqué le même passage (à 30 s près). [byVideo] :
  /// moments déjà rangés par vidéo (voir [_momentsByVideo]).
  Moment? _sharedWith(Moment m, [Map<String, List<Moment>>? byVideo]) =>
      (byVideo == null ? data.moments : byVideo[m.videoId] ?? const <Moment>[])
          .where(
            (o) =>
                o.userId != m.userId &&
                o.videoId == m.videoId &&
                (o.position - m.position).abs() <= GameConfig.sharedMomentWindow.inSeconds,
          )
          .firstOrNull;

  /// Gagné / perdu pour un joueur sur un pari réglé (null : pas misé ou annulé).
  bool? _won(Bet b, String userId) {
    final w = b.wagers[userId];
    if (w == null || b.verdict == null || b.verdict == Verdict.annule) return null;
    return w.yes == (b.verdict == Verdict.realise);
  }

  /// Séances (lecture ensemble, coupée par une pause de plus de 30 min) puis
  /// soirées (séances espacées de moins de 2 h), triées dans le temps.
  List<({int start, int end})> _group(Iterable<({int start, int end})> spans, Duration gap) {
    final sorted = spans.toList()..sort((x, y) => x.start.compareTo(y.start));
    final out = <({int start, int end})>[];
    for (final s in sorted) {
      if (out.isNotEmpty && s.start - out.last.end < gap.inMilliseconds) {
        final last = out.removeLast();
        out.add((start: last.start, end: s.end > last.end ? s.end : last.end));
      } else {
        out.add(s);
      }
    }
    return out;
  }

  /// Toutes les stats, recalculées à partir des données enregistrées
  /// (aucun compteur tenu à part). [year] : bilan d'une année ;
  /// [metaId] : une seule série (carte de fin de série).
  Map<String, dynamic> stats({int? year, String? metaId}) {
    final inYear = _yearTest(year);
    bool inScope(int at, String m) => inYear(at) && (metaId == null || m == metaId);
    final together = data.episodes.values
        .where((e) => e.watchedTogetherAt != null && inScope(e.watchedTogetherAt!, e.info.metaId))
        .toList();
    final episodes = together.where((e) => e.info.isSeries).toList();
    final segs = data.segments.where((s) => inScope(s.start, s.metaId)).toList();
    final seconds = segs.fold(0, (t, s) => t + s.seconds);
    final finished = episodes.where((e) => e.info.isFinale).toList();
    final players = _couple;

    // ---------------------------------------------------------- Visionnage
    final sessions = _group(segs.map((s) => (start: s.start, end: s.end)), GameConfig.sessionGap);
    final evenings = _group(sessions, GameConfig.eveningGap);

    // Record de binge : le plus d'épisodes finis pendant une même soirée.
    Map<String, dynamic>? binge;
    const margin = 15 * 60 * 1000;
    for (final ev in evenings) {
      final n = episodes.where((e) => e.watchedTogetherAt! >= ev.start && e.watchedTogetherAt! <= ev.end + margin);
      if (n.isNotEmpty && (binge == null || n.length > (binge['episodes'] as int))) {
        binge = {'episodes': n.length, 'at': ev.start};
      }
    }

    // Semaines d'affilée avec au moins une séance (semaines du lundi au dimanche).
    DateTime monday(int ms) {
      final d = _day(ms);
      return DateTime(d.year, d.month, d.day - (d.weekday - 1));
    }

    final weeks = {for (final s in sessions) monday(s.start)}.toList()..sort();
    var record = 0, run = 0;
    for (var i = 0; i < weeks.length; i++) {
      final consecutive = i > 0 && weeks[i].difference(weeks[i - 1]).inHours.abs() < 24 * 7 + 2;
      run = consecutive ? run + 1 : 1;
      if (run > record) record = run;
    }
    // La série en cours compte tant que la dernière séance date de cette
    // semaine ou de la précédente.
    final thisWeek = monday(now());
    final current = weeks.isNotEmpty && thisWeek.difference(weeks.last).inDays <= 7 ? run : 0;

    // Soir préféré et heure moyenne de lancement (moyenne circulaire :
    // 23 h et 1 h donnent minuit, pas midi).
    final perDay = List.filled(7, 0);
    var sx = 0.0, sy = 0.0;
    for (final s in sessions) {
      final d = DateTime.fromMillisecondsSinceEpoch(s.start);
      perDay[d.weekday - 1]++;
      final angle = (d.hour * 60 + d.minute) / 1440 * 2 * math.pi;
      sx += math.cos(angle);
      sy += math.sin(angle);
    }
    String? favoriteDay;
    var favoriteCount = 0;
    for (var i = 0; i < 7; i++) {
      if (perDay[i] > favoriteCount) {
        favoriteCount = perDay[i];
        favoriteDay = _days[i];
      }
    }
    String? startTime;
    if (sessions.isNotEmpty) {
      var minutes = (math.atan2(sy, sx) / (2 * math.pi) * 1440).round();
      minutes = ((minutes % 1440) + 1440) % 1440;
      startTime = '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
    }

    // Série la plus vite terminée : jours entre le premier et le dernier épisode.
    Map<String, dynamic>? fastest;
    for (final fin in finished) {
      final first = episodes
          .where((e) => e.info.metaId == fin.info.metaId)
          .map((e) => e.watchedTogetherAt!)
          .reduce(math.min);
      final days = _day(fin.watchedTogetherAt!).difference(_day(first)).inHours ~/ 24 + 1;
      if (fastest == null || days < (fastest['days'] as int)) {
        fastest = {'seriesName': fin.info.seriesName, 'days': days};
      }
    }

    // --------------------------------------------------------------- Notes
    // Seulement les notes révélées (les deux ont voté) : rien de secret ne fuit.
    final rated = together.where((e) => ratingsRevealed(e) && e.ratings.length >= 2).toList();
    double avgOf(EpisodeRec e) => _mean(e.ratings.values.map((r) => r.stars))!;
    int gapOf(EpisodeRec e) {
      final s = e.ratings.values.map((r) => r.stars);
      return s.reduce(math.max) - s.reduce(math.min);
    }

    final compatible = rated.where((e) => gapOf(e) <= GameConfig.compatibleGap).length;

    Map<String, dynamic>? disagreement;
    final best = _bestEpisode(rated);
    for (final e in rated) {
      if (disagreement == null || gapOf(e) > (disagreement['gap'] as int)) {
        disagreement = {
          'title': e.info.title,
          'gap': gapOf(e),
          'ratings': {for (final r in e.ratings.entries) nameOf(r.key): r.value.stars},
        };
      }
    }

    // Classement des séries et série qui s'est effondrée.
    final bySeries = <String, List<EpisodeRec>>{};
    for (final e in rated.where((e) => e.info.isSeries)) {
      bySeries.putIfAbsent(e.info.metaId, () => []).add(e);
    }
    final ranking = [
      for (final list in bySeries.values)
        {'seriesName': list.first.info.seriesName, 'average': _mean(list.map(avgOf)), 'episodes': list.length},
    ]..sort((x, y) => (y['average'] as double).compareTo(x['average'] as double));
    Map<String, dynamic>? collapse;
    for (final list in bySeries.values.where((l) => l.length >= GameConfig.collapseMinEpisodes)) {
      list.sort((x, y) {
        final s = (x.info.season ?? 0).compareTo(y.info.season ?? 0);
        if (s != 0) return s;
        final ep = (x.info.episode ?? 0).compareTo(y.info.episode ?? 0);
        return ep != 0 ? ep : x.watchedTogetherAt!.compareTo(y.watchedTogetherAt!);
      });
      const w = GameConfig.collapseWindow;
      final first = _mean(list.take(w).map(avgOf))!;
      final last = _mean(list.skip(list.length - w).map(avgOf))!;
      if (first - last > 0 && (collapse == null || first - last > (collapse['drop'] as double))) {
        collapse = {'seriesName': list.first.info.seriesName, 'first': first, 'last': last, 'drop': first - last};
      }
    }

    // --------------------------------------------------------------- Paris
    final betsInScope = data.bets.where((b) => inScope(b.createdAt, b.metaId)).toList();
    final settledBets = data.bets
        .where((b) => b.settledAt != null && inScope(b.settledAt!, b.metaId) && b.verdict != Verdict.annule)
        .toList();

    Map<String, dynamic>? longshot;
    var maxOdds = 0;
    for (final b in settledBets) {
      for (final p in players) {
        if (_won(b, p) != true) continue;
        final w = b.wagers[p]!;
        final odds = GameEngine.oddsTenths(w.yes ? b.probability : 1 - b.probability);
        if (odds > maxOdds) {
          maxOdds = odds;
          longshot = {
            'text': b.text,
            'odds': odds / 10,
            'by': nameOf(p),
            'gain': GameEngine.payout(w.stake, odds),
            'seriesName': b.seriesName,
          };
        }
      }
    }

    // Série la plus imprévisible : le plus faible taux de mises gagnées.
    Map<String, dynamic>? unpredictable;
    final betsBySeries = <String, List<Bet>>{};
    for (final b in settledBets) {
      betsBySeries.putIfAbsent(b.metaId, () => []).add(b);
    }
    for (final list in betsBySeries.values.where((l) => l.length >= GameConfig.unpredictableMinBets)) {
      final results = [
        for (final b in list)
          for (final p in players) ?_won(b, p),
      ];
      if (results.isEmpty) continue;
      final rate = results.where((r) => r).length / results.length;
      if (unpredictable == null || rate < (unpredictable['winRate'] as double)) {
        unpredictable = {'seriesName': list.first.seriesName, 'winRate': rate, 'bets': list.length};
      }
    }

    // ------------------------------------------------------------ Boutique
    final vouchers = data.vouchers.where((v) => inYear(v.createdAt) && metaId == null).toList();
    Map<String, dynamic>? mostBought;
    final bought = <String, int>{};
    for (final v in vouchers) {
      bought[v.title] = (bought[v.title] ?? 0) + 1;
    }
    for (final e in bought.entries) {
      if (mostBought == null || e.value > (mostBought['count'] as int)) {
        mostBought = {'title': e.key, 'count': e.value};
      }
    }

    // --------------------------------------------------------------- Pacte
    // Fidélité : épisodes des séries sous pacte vus ensemble sans joker ni
    // trahison, sur tous les épisodes de ces séries vus pendant le pacte.
    final pactKeys = <String>{}, soloKeys = <String>{};
    for (final pact in data.pacts.values.where((p) => p.activatedAt != null)) {
      if (metaId != null && pact.metaId != metaId) continue;
      final from = pact.activatedAt!, to = pact.endedAt ?? now();
      for (final e in episodes.where((e) => e.info.metaId == pact.metaId)) {
        if (e.watchedTogetherAt! >= from && e.watchedTogetherAt! <= to) pactKeys.add(e.key);
      }
      for (final ev in data.pactEvents.where((ev) => ev.metaId == pact.metaId && inYear(ev.at))) {
        soloKeys.add(ev.episodeKey);
      }
    }
    final pactTotal = pactKeys.union(soloKeys).length;
    final faithful = pactKeys.difference(soloKeys).length;

    // ---------------------------------------------------------------- Swipe
    // Taux de match : sur les titres que vous avez votés tous les deux.
    final sw = data.swipe;
    final bothVoted = metaId != null
        ? 0
        : sw.votes.values
              .where((v) => players.every(v.containsKey) && inYear(v.values.map((x) => x.at).reduce(math.max)))
              .length;
    final swMatches = sw.matches.where((m) => inYear(m.at) && (metaId == null || m.metaId == metaId)).toList();
    // Dernier épisode vu ensemble de chaque série, calculé une fois.
    final lastTogether = <String, int>{};
    for (final e in data.episodes.values) {
      final at = e.watchedTogetherAt;
      final last = lastTogether[e.info.metaId];
      if (at != null && (last == null || at > last)) lastTogether[e.info.metaId] = at;
    }
    final watchedMatches = swMatches.where((m) => (lastTogether[m.metaId] ?? m.at - 1) >= m.at).length;

    // ---------------------------------------------------------- Par joueur
    // Paris de la série demandée, par référence de mouvement (« `bet:id` »).
    final seriesBetRefs = metaId == null
        ? null
        : {
            for (final b in data.bets)
              if (b.metaId == metaId) 'bet:${b.id}',
          };
    final perPlayer = <String, Map<String, dynamic>>{};
    for (final p in players) {
      final ratings = together.map((e) => e.ratings[p]?.stars).whereType<int>().toList();
      final settled = settledBets.where((b) => _won(b, p) != null).toList();
      final wins = settled.where((b) => _won(b, p) == true).toList();
      final gains = data.ledger
          .where((e) => e.userId == p && e.reason.startsWith('Pari gagné') && inYear(e.at))
          .where((e) => seriesBetRefs == null || seriesBetRefs.contains(e.ref))
          .fold(0, (t, e) => t + e.amount);
      final stakes = [for (final b in betsInScope) ?b.wagers[p]?.stake];
      // Points gagnés / dépensés : chaque pari compte pour son résultat net
      // (une mise rendue n'est ni un gain ni une dépense).
      var earned = 0, spent = 0;
      final perBet = <String, int>{};
      for (final e in data.ledger.where((e) => e.userId == p && inYear(e.at))) {
        if (e.reason == 'Solde de départ' || e.reason.startsWith('Fusion des profils')) continue;
        if (e.ref != null && e.ref!.startsWith('bet:')) {
          perBet[e.ref!] = (perBet[e.ref!] ?? 0) + e.amount;
        } else if (e.amount > 0) {
          earned += e.amount;
        } else {
          spent -= e.amount;
        }
      }
      for (final net in perBet.values) {
        if (net > 0) earned += net;
        if (net < 0) spent -= net;
      }
      final sold = vouchers.where((v) => v.sellerId == p).toList();
      final delays = [
        for (final v in sold)
          if (v.honoredAt != null) v.honoredAt! - v.createdAt,
      ];
      perPlayer[p] = {
        'name': nameOf(p),
        'averageRating': _mean(ratings),
        'ratings': ratings.length,
        'betsSettled': settled.length,
        'betsWon': wins.length,
        'winRate': settled.isEmpty ? null : wins.length / settled.length,
        'betGains': gains,
        'wagers': stakes.length,
        'averageStake': _mean(stakes),
        'pointsEarned': earned,
        'pointsSpent': spent,
        'purchases': vouchers.where((v) => v.buyerId == p).length,
        'vouchersHonored': sold.where((v) => v.honoredAt != null).length,
        'vouchersPending': sold.where((v) => v.status == VoucherStatus.pending).length,
        'honorDelayHours': delays.isEmpty ? null : _mean(delays)! / 3600000,
        'jokersUsed': data.pactEvents
            .where((e) => e.type == 'joker' && e.userId == p && inScope(e.at, e.metaId))
            .length,
        'swipeVotes': sw.votes.values.where((v) => v[p] != null && inYear(v[p]!.at)).length,
        'swipeLoves': sw.votes.values.where((v) => v[p]?.choice == SwipeChoice.love && inYear(v[p]!.at)).length,
        'betrayals': data.pactEvents
            .where((e) => e.type == 'betrayal' && e.userId == p && inScope(e.at, e.metaId))
            .length,
      };
    }

    final bestBettor = _bestBettor(settledBets, (p) => perPlayer[p]!['betGains'] as int);

    return {
      'year': year,
      // Visionnage
      'hoursTogether': seconds / 3600,
      'episodesTogether': episodes.length,
      'moviesTogether': together.length - episodes.length,
      'seriesFinished': finished.length,
      'sessions': sessions.length,
      'bingeRecord': binge,
      'weekStreak': {'current': current, 'record': record},
      'favoriteDay': favoriteDay == null ? null : {'day': favoriteDay, 'sessions': favoriteCount},
      'averageStartTime': startTime,
      'fastestSeries': fastest,
      // Notes
      'ratedTogether': rated.length,
      'compatibility': rated.isEmpty
          ? null
          : {'rate': compatible / rated.length, 'agree': compatible, 'total': rated.length},
      'biggestDisagreement': disagreement,
      'bestEpisode': best,
      'seriesRanking': ranking,
      'collapse': collapse,
      // Paris
      'betsSettled': settledBets.length,
      'bestBettor': bestBettor == null ? null : nameOf(bestBettor),
      'longshot': longshot,
      'unpredictable': unpredictable,
      // Boutique
      'mostBought': mostBought,
      // Pacte
      'fidelity': pactTotal == 0 ? null : {'rate': faithful / pactTotal, 'together': faithful, 'total': pactTotal},
      // Swipe
      'swipe': {
        'bothVoted': bothVoted,
        'matches': swMatches.length,
        'matchRate': bothVoted == 0 ? null : swMatches.length / bothVoted,
        'watched': watchedMatches,
        'taste': sw.taste,
      },
      'players': perPlayer,
    };
  }

  /// Épisode le mieux noté parmi [rated] (notes révélées) : le premier en cas d'égalité.
  Map<String, dynamic>? _bestEpisode(Iterable<EpisodeRec> rated) {
    Map<String, dynamic>? best;
    for (final e in rated) {
      final average = _mean(e.ratings.values.map((r) => r.stars))!;
      if (best == null || average > (best['average'] as double)) {
        best = {'title': e.info.title, 'key': e.key, 'average': average};
      }
    }
    return best;
  }

  /// Meilleur parieur sur [settledBets] : meilleur taux de réussite, puis plus
  /// gros gains ([gains] : points gagnés par joueur sur ces paris).
  String? _bestBettor(List<Bet> settledBets, int Function(String userId) gains) {
    String? best;
    var bestRate = 0.0, bestGains = 0;
    for (final p in _couple) {
      final settled = settledBets.where((b) => _won(b, p) != null).length;
      if (settled == 0) continue;
      final rate = settledBets.where((b) => _won(b, p) == true).length / settled;
      final g = gains(p);
      if (best == null || rate > bestRate || (rate == bestRate && g > bestGains)) {
        best = p;
        bestRate = rate;
        bestGains = g;
      }
    }
    return best;
  }

  /// Fil de souvenirs, créé automatiquement à partir des données.
  List<Map<String, dynamic>> memories({int? year}) {
    final out = <Map<String, dynamic>>[];
    final inYear = _yearTest(year);
    void add(int at, String icon, String title, [String? subtitle]) {
      if (inYear(at)) out.add({'at': at, 'icon': icon, 'title': title, 'subtitle': ?subtitle});
    }

    final segs = data.segments.toList()..sort((x, y) => x.start.compareTo(y.start));
    if (segs.isNotEmpty) add(segs.first.start, '🎬', 'Première séance ensemble', segs.first.title);
    // Paliers d'heures : 10 h, 50 h, 100 h, puis toutes les 100 h.
    var total = 0;
    var next = 0;
    int milestone(int i) => i < GameConfig.hourMilestones.length
        ? GameConfig.hourMilestones[i]
        : GameConfig.hourMilestones.last + GameConfig.hourMilestoneStep * (i - GameConfig.hourMilestones.length + 1);
    for (final s in segs) {
      final before = total;
      total += s.seconds;
      while (total >= milestone(next) * 3600) {
        final needed = milestone(next) * 3600 - before;
        add(s.start + needed * 1000, '⏱️', '${milestone(next)} h de séries ensemble');
        next++;
      }
    }
    for (final e in data.episodes.values.where((e) => e.info.isFinale && e.watchedTogetherAt != null)) {
      add(e.watchedTogetherAt!, '🏁', 'Série terminée : ${e.info.seriesName}');
    }
    for (final l in data.ledger.where(
      (l) => l.reason.startsWith('Pari gagné') && l.amount >= GameConfig.bigWinMemory,
    )) {
      add(l.at, '🎰', '${nameOf(l.userId)} gagne ${l.amount} points', l.reason.replaceFirst('Pari gagné : ', ''));
    }
    for (final v in data.vouchers.where((v) => v.confirmedAt != null)) {
      add(v.confirmedAt!, '🎟️', 'Bon honoré : ${v.title}', '${nameOf(v.sellerId)} pour ${nameOf(v.buyerId)}');
    }
    // Moments partagés : chaque paire (les deux ont marqué le même passage) une
    // fois. On ne compare que les moments d'une même vidéo, et les paires
    // gardent l'ordre d'ajout des moments.
    final ms = data.moments;
    final byVideo = <String, List<int>>{};
    for (var i = 0; i < ms.length; i++) {
      (byVideo[ms[i].videoId] ??= []).add(i);
    }
    final pairs = <(int, int)>[];
    for (final idx in byVideo.values) {
      for (var u = 0; u < idx.length; u++) {
        for (var v = u + 1; v < idx.length; v++) {
          final x = ms[idx[u]], y = ms[idx[v]];
          if (x.userId == y.userId) continue;
          if ((x.position - y.position).abs() > GameConfig.sharedMomentWindow.inSeconds) continue;
          pairs.add((idx[u], idx[v]));
        }
      }
    }
    pairs.sort((p, q) => p.$1 != q.$1 ? p.$1.compareTo(q.$1) : p.$2.compareTo(q.$2));
    for (final (i, j) in pairs) {
      final x = ms[i], y = ms[j];
      add(x.at > y.at ? x.at : y.at, '💞', 'Moment partagé : ${x.title}', x.note ?? y.note);
    }
    out.sort((x, y) => (y['at'] as int).compareTo(x['at'] as int));
    return out;
  }

  /// Carte de fin de série, pour chaque série terminée ensemble. Les données
  /// sont rangées par série en un seul passage (et non une fois par série).
  List<Map<String, dynamic>> seriesCards() {
    final out = <Map<String, dynamic>>[];
    final finales = data.episodes.values.where((e) => e.info.isFinale && e.watchedTogetherAt != null).toList();
    if (finales.isEmpty) return out;
    final together = <String, List<EpisodeRec>>{};
    for (final e in data.episodes.values.where((e) => e.watchedTogetherAt != null)) {
      (together[e.info.metaId] ??= []).add(e);
    }
    final settled = <String, List<Bet>>{};
    final betSeries = <String, String>{};
    for (final b in data.bets) {
      betSeries['bet:${b.id}'] = b.metaId;
      if (b.settledAt != null && b.verdict != Verdict.annule) (settled[b.metaId] ??= []).add(b);
    }
    // Points gagnés aux paris, par joueur puis par série.
    final gains = <String, Map<String, int>>{};
    for (final e in data.ledger) {
      final series = e.ref == null ? null : betSeries[e.ref];
      if (series == null || !e.reason.startsWith('Pari gagné')) continue;
      final mine = gains[e.userId] ??= {};
      mine[series] = (mine[series] ?? 0) + e.amount;
    }
    final moments = <String, List<Moment>>{};
    for (final m in data.moments) {
      (moments[m.metaId] ??= []).add(m);
    }
    for (final fin in finales) {
      final id = fin.info.metaId;
      final eps = together[id]!;
      final bettor = _bestBettor(settled[id] ?? const [], (p) => gains[p]?[id] ?? 0);
      final ratings = eps.expand((e) => e.ratings.values.map((r) => r.stars)).toList();
      out.add({
        'metaId': id,
        'seriesName': fin.info.seriesName,
        'start': eps.map((e) => e.watchedTogetherAt!).reduce((x, y) => x < y ? x : y),
        'end': fin.watchedTogetherAt,
        'episodes': eps.length,
        'averageRating': ratings.isEmpty ? null : ratings.reduce((x, y) => x + y) / ratings.length,
        'bestEpisode': _bestEpisode(eps.where((e) => ratingsRevealed(e) && e.ratings.length >= 2)),
        'bestBettor': bettor == null ? null : nameOf(bettor),
        'moments': [
          for (final m in moments[id] ?? const <Moment>[]) {'title': m.title, 'position': m.position, 'note': m.note},
        ],
      });
    }
    out.sort((x, y) => (y['end'] as int).compareTo(x['end'] as int));
    return out;
  }

  Map<String, dynamic> _momentView(Moment m, Map<String, List<Moment>> byVideo) => {
    ...m.toJson(),
    'author': nameOf(m.userId),
    'shared': _sharedWith(m, byVideo) != null,
  };

  Map<String, dynamic> _voucherView(Voucher v) => {
    ...v.toJson(),
    'late': isLate(v),
    'buyerName': nameOf(v.buyerId),
    'sellerName': nameOf(v.sellerId),
    'canRemind':
        v.status == VoucherStatus.pending &&
        (v.lastReminderAt == null || now() - v.lastReminderAt! >= GameConfig.voucherReminderInterval.inMilliseconds),
  };

  /// Points gagnés par [me] sur chaque pari, par référence (« `bet:id` ») :
  /// un seul passage sur les mouvements pour tous les paris de la vue.
  Map<String, int> _betGains(String me) {
    final out = <String, int>{};
    for (final e in data.ledger) {
      final ref = e.ref;
      if (ref == null || e.userId != me || !e.reason.startsWith('Pari gagné')) continue;
      out[ref] = (out[ref] ?? 0) + e.amount;
    }
    return out;
  }

  Map<String, dynamic> _betView(Bet bet, String me, Map<String, int> betGains) {
    final everyone = _couple;
    final allClaimed = everyone.every(bet.claims.containsKey);
    final hidden = bet.status == BetStatus.open;
    final gains = betGains['bet:${bet.id}'] ?? 0;
    return {
      'id': bet.id,
      'text': bet.text,
      'authorId': bet.authorId,
      'authorName': bet.authorId == null ? null : nameOf(bet.authorId!),
      'byMe': bet.authorId == me,
      'probability': bet.probability,
      'seriesName': bet.seriesName,
      'sourceKey': bet.sourceKey,
      'targetKey': bet.targetKey,
      'targetLabel': bet.targetLabel,
      'oddsYes': GameEngine.oddsYes(bet.probability),
      'oddsNo': GameEngine.oddsNo(bet.probability),
      'status': bet.status.name,
      'awaitingResults': bet.awaitingResults,
      'mine': bet.wagers[me]?.toJson(),
      // Les choix de l'autre restent secrets tant que le pari est ouvert.
      'others': {
        for (final w in bet.wagers.entries)
          if (w.key != me) w.key: hidden ? {'placed': true} : w.value.toJson(),
      },
      'myClaim': bet.claims[me],
      'otherClaims': {
        for (final c in bet.claims.entries)
          if (c.key != me) c.key: allClaimed ? c.value : 'answered',
      },
      'disputed': bet.disputed,
      'verdict': bet.verdict?.wire,
      'explanation': bet.explanation,
      'decidedBy': bet.decidedBy,
      'gain': gains,
    };
  }
}
