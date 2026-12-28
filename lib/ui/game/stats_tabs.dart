import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../room_controller.dart';
import '../catalog/detail_page.dart';
import '../common/components.dart';
import '../../game/config.dart';
import '../swipe/swipe_page.dart' show swipeGenres;
import '../common/theme.dart';
import 'together_page.dart' show formatDate;

String _hours(num h) => h >= 10
    ? '${h.round()} h'
    : (h >= 1 ? '${h.toStringAsFixed(1).replaceAll('.', ',')} h' : '${(h * 60).round()} min');

/// Nombre à la française : une décimale au plus, virgule, « 4 » plutôt que « 4,0 ».
String _num(num v) {
  final s = v.toStringAsFixed(1).replaceAll('.', ',');
  return s.endsWith(',0') ? s.substring(0, s.length - 2) : s;
}

String _stars(Object? v) => v == null ? '–' : '${_num(v as num)} ★';

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

String _pct(Object? v) => v == null ? '–' : '${((v as num) * 100).round()} %';
String _plural(num n, String one, [String? many]) => '${_num(n)} ${n > 1 ? (many ?? '${one}s') : one}';

String _delay(Object? hours) {
  if (hours == null) return '–';
  final h = hours as num;
  if (h < 1) return '${(h * 60).round()} min';
  if (h < 48) return '${h.round()} h';
  return _plural((h / 24).round(), 'jour');
}

/// « 21:05 » → « 21 h 05 ».
String _clock(Object? hm) => hm == null ? '–' : (hm as String).replaceFirst(':', ' h ');

/// Ce qu'une tuile montre : une valeur, ou « – » avec ce qu'il manque pour l'avoir.
class _Stat {
  const _Stat(this.icon, this.label, this.value, this.caption);
  final IconData icon;
  final String label;
  final String value;
  final String caption;
}

/// Une valeur par joueur ; [tags] distingue celui qui « gagne » la catégorie.
class _Duel {
  const _Duel(this.icon, this.label, this.values, {this.tags = const {}, this.caption, this.small = false});
  final IconData icon;
  final String label;
  final Map<String, String> values;
  final Map<String, String> tags;
  final String? caption;

  /// Valeurs écrites en toutes lettres (« 2 honorés · 1 en attente ») : police plus petite.
  final bool small;
}

/// Désigne le joueur au plus grand (ou plus petit) [key], s'il se démarque.
String? _leader(List<Map<dynamic, dynamic>> players, String key, {bool lowest = false}) {
  final known = players.where((p) => p[key] != null).toList();
  if (known.length < 2) return null;
  known.sort((x, y) => (x[key] as num).compareTo(y[key] as num));
  final top = lowest ? known.first : known.last;
  final other = lowest ? known[1] : known[known.length - 2];
  return top[key] == other[key] ? null : top['name'] as String;
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.label, required this.child});
  final IconData icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Container(
      constraints: const BoxConstraints(minHeight: 132),
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AppColors.textDim),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: AppColors.textDim, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          child,
        ],
      ),
    ),
  );
}

class _StatTile extends StatelessWidget {
  const _StatTile(this.stat);
  final _Stat stat;

  @override
  Widget build(BuildContext context) => _Card(
    icon: stat.icon,
    label: stat.label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          stat.value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: stat.value.length > 14 ? 20 : 26,
            fontWeight: FontWeight.w800,
            color: stat.value == '–' ? AppColors.textDim : null,
          ),
        ),
        const SizedBox(height: Space.xs),
        Text(
          stat.caption,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.35),
        ),
      ],
    ),
  );
}

class _DuelTile extends StatelessWidget {
  const _DuelTile(this.duel);
  final _Duel duel;

  @override
  Widget build(BuildContext context) => _Card(
    icon: duel.icon,
    label: duel.label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in duel.values.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: duel.small
                // Valeur en toutes lettres : sous le prénom, pour ne jamais l'écraser.
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.key, style: const TextStyle(fontSize: 13, color: AppColors.textDim)),
                      Text(e.value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.key,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                            if (duel.tags[e.key] case final tag?)
                              Text(
                                tag,
                                style: const TextStyle(
                                  color: AppColors.amber,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Space.sm),
                      Text(
                        e.value,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: e.value == '–' ? AppColors.textDim : null,
                        ),
                      ),
                    ],
                  ),
          ),
        if (duel.caption != null) ...[
          const SizedBox(height: Space.xs),
          Text(duel.caption!, style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.35)),
        ],
      ],
    ),
  );
}

/// Grille de tuiles : 3 colonnes sur grand écran, 2 sur tablette, 1 sur téléphone étroit.
class _Grid extends StatelessWidget {
  const _Grid(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final columns = c.maxWidth >= 760 ? 3 : (c.maxWidth >= 420 ? 2 : 1);
      final width = (c.maxWidth - Space.md * (columns - 1)) / columns;
      return Wrap(
        spacing: Space.md,
        runSpacing: Space.md,
        children: [for (final w in children) SizedBox(width: width, child: w)],
      );
    },
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.subtitle, this.children);
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.xxl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(title, subtitle: subtitle),
        ...children,
      ],
    ),
  );
}

/// Classement des séries par note moyenne, avec une barre sur 5.
class _Ranking extends StatelessWidget {
  const _Ranking(this.rows);
  final List<Map<dynamic, dynamic>> rows;

  @override
  Widget build(BuildContext context) => _Card(
    icon: Icons.leaderboard_outlined,
    label: 'Classement des séries',
    child: Column(
      children: [
        for (final (i, r) in rows.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(color: AppColors.textDim, fontWeight: FontWeight.w700),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r['seriesName'] as String, overflow: TextOverflow.ellipsis),
                      Text(
                        _plural(r['episodes'] as num, 'épisode noté', 'épisodes notés'),
                        style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  flex: 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: (r['average'] as num) / 5,
                      minHeight: 6,
                      color: AppColors.amber,
                      backgroundColor: AppColors.surfaceHigh,
                    ),
                  ),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    _stars(r['average']),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Les statistiques du couple, en six sections. Tout est recalculé par le serveur.
class StatsBlock extends StatelessWidget {
  const StatsBlock({super.key, required this.stats});
  final Map<String, dynamic> stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final players = (s['players'] as Map).values.cast<Map<dynamic, dynamic>>().toList();
    Map<String, String> per(String Function(Map<dynamic, dynamic> p) f) => {
      for (final p in players) p['name'] as String: f(p),
    };

    final binge = s['bingeRecord'] as Map?;
    final streak = s['weekStreak'] as Map;
    final day = s['favoriteDay'] as Map?;
    final fastest = s['fastestSeries'] as Map?;
    final compat = s['compatibility'] as Map?;
    final dis = s['biggestDisagreement'] as Map?;
    final best = s['bestEpisode'] as Map?;
    final ranking = (s['seriesRanking'] as List).cast<Map<dynamic, dynamic>>();
    final collapse = s['collapse'] as Map?;
    final long = s['longshot'] as Map?;
    final unpredictable = s['unpredictable'] as Map?;
    final bought = s['mostBought'] as Map?;
    final fidelity = s['fidelity'] as Map?;
    final swipe = s['swipe'] as Map?;
    final taste = ((swipe?['taste'] as Map?) ?? const {}).map(
      (k, v) => MapEntry('$k', (v as List).map((x) => k == 'genres' ? swipeGenres[x] ?? '$x' : '$x').join(', ')),
    );

    final severe = _leader(players, 'averageRating', lowest: true);
    final generous = _leader(players, 'averageRating');
    final irma = _leader(players, 'winRate');
    final bold = _leader(players, 'averageStake');
    final fastestSeller = _leader(players, 'honorDelayHours', lowest: true);

    final hasDisagreement = dis != null && (dis['gap'] as num) > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Le chiffre phare, puis le résumé en une ligne.
        Semantics(
          header: true,
          child: Text(
            '${_hours(s['hoursTogether'] as num)} de séries ensemble',
            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: AppColors.accentText, height: 1.1),
          ),
        ),
        const SizedBox(height: Space.sm),
        Text(
          [
            _plural(s['sessions'] as num, 'séance'),
            _plural(s['episodesTogether'] as num, 'épisode vu', 'épisodes vus'),
            if ((s['moviesTogether'] as num) > 0) _plural(s['moviesTogether'] as num, 'film'),
          ].join(' · '),
          style: const TextStyle(color: AppColors.textDim, fontSize: 15),
        ),

        _Section('Visionnage', 'Temps de lecture avec vous deux connectés au salon.', [
          _Grid([
            _StatTile(
              _Stat(
                Icons.check_circle_outline,
                'Épisodes vus ensemble',
                '${s['episodesTogether']}',
                'lus à au moins 90 % en séance',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.flag_outlined,
                'Séries terminées ensemble',
                '${s['seriesFinished']}',
                'dernier épisode vu à deux',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.local_fire_department_outlined,
                'Record de binge',
                binge == null ? '–' : _plural(binge['episodes'] as num, 'épisode'),
                binge == null
                    ? 'Le plus d\'épisodes en une soirée apparaîtra ici.'
                    : 'en une soirée, le ${formatDate(binge['at'] as int, time: false)}',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.calendar_month_outlined,
                'Semaines d\'affilée',
                _plural(streak['current'] as num, 'semaine'),
                (streak['record'] as num) == 0
                    ? 'Au moins une séance par semaine pour lancer la série.'
                    : 'en cours · record : ${_plural(streak['record'] as num, 'semaine')}',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.event_outlined,
                'Soir préféré',
                day == null ? '–' : day['day'] as String,
                day == null ? 'Le jour où vous lancez le plus de séances.' : _plural(day['sessions'] as num, 'séance'),
              ),
            ),
            _StatTile(
              _Stat(
                Icons.schedule_outlined,
                'Heure moyenne',
                _clock(s['averageStartTime']),
                'de lancement de vos séances',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.speed_outlined,
                'Série la plus vite terminée',
                fastest == null ? '–' : _plural(fastest['days'] as num, 'jour'),
                fastest == null
                    ? 'Terminez une série ensemble.'
                    : '${fastest['seriesName']}, du premier au dernier épisode',
              ),
            ),
          ]),
        ]),

        _Section('Notes', 'Seules les notes dévoilées (vous avez noté tous les deux) comptent.', [
          _Grid([
            _StatTile(
              _Stat(
                Icons.favorite_outline,
                'Compatibilité',
                _pct(compat?['rate']),
                compat == null
                    ? 'Notez un épisode tous les deux.'
                    : '${compat['agree']} épisodes sur ${compat['total']} notés à 1 point près',
              ),
            ),
            _DuelTile(
              _Duel(
                Icons.star_outline,
                'Note moyenne',
                per((p) => _stars(p['averageRating'])),
                tags: {?severe: 'le plus sévère', ?generous: 'le plus généreux'},
              ),
            ),
            _StatTile(
              _Stat(
                Icons.thumbs_up_down_outlined,
                'Plus gros désaccord',
                hasDisagreement ? (dis['ratings'] as Map).entries.map((e) => '${e.key} ${e.value} ★').join(' · ') : '–',
                hasDisagreement ? dis['title'] as String : 'Aucun désaccord pour l\'instant.',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.emoji_events_outlined,
                'Épisode le mieux noté',
                _stars(best?['average']),
                best == null ? 'Notez un épisode tous les deux.' : best['title'] as String,
              ),
            ),
            _StatTile(
              _Stat(
                Icons.trending_down,
                'Série qui s\'est effondrée',
                collapse == null ? '–' : '−${_num(collapse['drop'] as num)} ★',
                collapse == null
                    ? 'Il faut au moins ${GameConfig.collapseMinEpisodes} épisodes notés dans une série.'
                    : '${collapse['seriesName']} : ${_num(collapse['first'] as num)} ★ sur les 3 premiers, '
                          '${_num(collapse['last'] as num)} ★ sur les 3 derniers',
              ),
            ),
          ]),
          if (ranking.isNotEmpty) ...[const SizedBox(height: Space.md), _Ranking(ranking)],
        ]),

        _Section('Paris', 'Sur les paris tranchés (hors annulés).', [
          _Grid([
            _DuelTile(
              _Duel(
                Icons.auto_awesome_outlined,
                'Madame Irma · paris gagnés',
                per((p) => _pct(p['winRate'])),
                tags: {?irma: '🔮 Madame Irma'},
                caption: players.map((p) => '${p['name']} : ${p['betsWon']}/${p['betsSettled']}').join(' · '),
              ),
            ),
            _DuelTile(
              _Duel(
                Icons.casino_outlined,
                'Le plus téméraire · mise moyenne',
                per((p) => p['averageStake'] == null ? '–' : '${_num(p['averageStake'] as num)} pts'),
                tags: {?bold: 'le plus téméraire'},
              ),
            ),
            _StatTile(
              _Stat(
                Icons.rocket_launch_outlined,
                'Plus grosse cote gagnée',
                long == null ? '–' : '×${_num(long['odds'] as num)}',
                long == null
                    ? 'Gagnez un pari pour la voir ici.'
                    : '« ${long['text']} » · ${long['by']}, +${long['gain']} pts',
              ),
            ),
            _StatTile(
              _Stat(
                Icons.shuffle,
                'Série la plus imprévisible',
                unpredictable == null ? '–' : unpredictable['seriesName'] as String,
                unpredictable == null
                    ? 'Il faut au moins ${GameConfig.unpredictableMinBets} paris tranchés sur une série.'
                    : '${_pct(unpredictable['winRate'])} de paris gagnés sur ${unpredictable['bets']} paris',
              ),
            ),
          ]),
        ]),

        _Section('Boutique', 'Les points de chacun et les bons échangés.', [
          _Grid([
            _DuelTile(_Duel(Icons.add_circle_outline, 'Points gagnés', per((p) => '+${p['pointsEarned']}'))),
            _DuelTile(_Duel(Icons.remove_circle_outline, 'Points dépensés', per((p) => '−${p['pointsSpent']}'))),
            _DuelTile(
              _Duel(
                Icons.confirmation_number_outlined,
                'Bons à honorer',
                per((p) => '${_plural(p['vouchersHonored'] as num, 'honoré')} · ${p['vouchersPending']} en attente'),
                caption: 'Les bons que chacun a vendus à l\'autre.',
                small: true,
              ),
            ),
            _DuelTile(
              _Duel(
                Icons.timer_outlined,
                'Délai moyen pour honorer un bon',
                per((p) => _delay(p['honorDelayHours'])),
                tags: {?fastestSeller: 'le plus rapide'},
              ),
            ),
            _StatTile(
              _Stat(
                Icons.shopping_bag_outlined,
                'Article le plus acheté',
                bought == null ? '–' : bought['title'] as String,
                bought == null
                    ? 'Aucun achat pour l\'instant.'
                    : 'acheté ${_plural(bought['count'] as num, 'fois', 'fois')}',
              ),
            ),
          ]),
        ]),

        _Section('Pacte', 'Sur les séries sous pacte.', [
          _Grid([
            _StatTile(
              _Stat(
                Icons.handshake_outlined,
                'Taux de fidélité',
                _pct(fidelity?['rate']),
                fidelity == null
                    ? 'Signez un pacte sur une série.'
                    : '${fidelity['together']} épisodes vus ensemble sur ${fidelity['total']}',
              ),
            ),
            _DuelTile(
              _Duel(
                Icons.style_outlined,
                'Jokers · trahisons',
                per(
                  (p) => '${_plural(p['jokersUsed'] as num, 'joker')} · ${_plural(p['betrayals'] as num, 'trahison')}',
                ),
                caption: 'Une trahison : un épisode vu sans l\'autre, sans joker.',
                small: true,
              ),
            ),
          ]),
        ]),

        if (swipe != null)
          _Section('Swipe', 'Vos votes restent secrets : seuls les matchs comptent ici.', [
            _Grid([
              _StatTile(
                _Stat(
                  Icons.favorite_outline,
                  'Taux de match',
                  _pct(swipe['matchRate']),
                  (swipe['bothVoted'] as num) == 0
                      ? 'Votez tous les deux sur les mêmes titres.'
                      : '${_plural(swipe['matches'] as num, 'match', 'matchs')} sur '
                            '${_plural(swipe['bothVoted'] as num, 'titre')} votés par vous deux',
                ),
              ),
              _StatTile(
                _Stat(
                  Icons.play_circle_outline,
                  'Matchs regardés',
                  '${swipe['watched']} / ${swipe['matches']}',
                  'regardés ensemble après le match',
                ),
              ),
              _DuelTile(
                _Duel(
                  Icons.style_outlined,
                  'Votes · coups de cœur',
                  per(
                    (p) =>
                        '${_plural((p['swipeVotes'] as num?) ?? 0, 'vote')} · '
                        '${_plural((p['swipeLoves'] as num?) ?? 0, 'coup de cœur', 'coups de cœur')}',
                  ),
                  small: true,
                ),
              ),
              _StatTile(
                _Stat(
                  Icons.auto_awesome_outlined,
                  'Vos goûts à deux',
                  taste['genres'] ?? '–',
                  taste.isEmpty
                      ? 'Notez et votez : Choupiflix apprend ce que vous aimez tous les deux.'
                      : [
                          if (taste['directors'] != null) 'De ${taste['directors']}',
                          if (taste['cast'] != null) 'avec ${taste['cast']}',
                        ].join(' · ').ifEmpty('les genres que vous aimez tous les deux'),
                ),
              ),
            ]),
          ]),
      ],
    );
  }
}

class StatsTab extends StatefulWidget {
  const StatsTab({super.key, required this.view});
  final Map<String, dynamic> view;

  @override
  State<StatsTab> createState() => _StatsTabState();
}

class _StatsTabState extends State<StatsTab> {
  // En décembre, on ouvre sur le bilan de l'année.
  bool _year = DateTime.now().month == 12;

  @override
  Widget build(BuildContext context) {
    final all = widget.view['stats'] as Map<String, dynamic>;
    final year = widget.view['yearStats'] as Map<String, dynamic>;
    final swiped = ((all['swipe'] as Map?)?['bothVoted'] as num? ?? 0) > 0;
    if ((all['sessions'] as num) == 0 && !swiped) {
      return const EmptyState(
        icon: Icons.insights_outlined,
        title: 'Pas encore de statistiques',
        message: 'Lancez une séance ensemble : heures, épisodes, notes et paris apparaîtront ici.',
      );
    }
    return ListView(
      padding: contentPadding(context),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            segments: [
              const ButtonSegment(value: false, label: Text('Depuis le début')),
              ButtonSegment(value: true, label: Text('En ${year['year']}')),
            ],
            selected: {_year},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _year = v.first),
          ),
        ),
        const SizedBox(height: Space.xl),
        AnimatedSwitcher(
          duration: Motion.normal,
          child: StatsBlock(key: ValueKey(_year), stats: _year ? year : all),
        ),
      ],
    );
  }
}

class _SeriesCard extends StatelessWidget {
  const _SeriesCard({required this.card});
  final Map<dynamic, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final best = card['bestEpisode'] as Map?;
    final moments = (card['moments'] as List).cast<Map<dynamic, dynamic>>();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('🏁 ${card['seriesName']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(
            'Du ${formatDate(card['start'] as int, time: false)} au ${formatDate(card['end'] as int, time: false)} · '
            '${card['episodes']} épisodes · ${_stars(card['averageRating'])} de moyenne',
            style: const TextStyle(color: AppColors.textDim),
          ),
          if (best != null) Text('Meilleur épisode : ${best['title']} (${_stars(best['average'])})'),
          if (card['bestBettor'] != null) Text('Meilleur parieur : ${card['bestBettor']} 🏆'),
          if (moments.isNotEmpty)
            Text(
              'Moments préférés : ${moments.map((m) => m['note'] ?? _time(m['position'] as num)).join(' · ')}',
              style: const TextStyle(color: AppColors.textDim),
            ),
        ],
      ),
    );
  }
}

String _time(num seconds) {
  final d = Duration(seconds: seconds.round());
  final h = d.inHours,
      m = d.inMinutes.remainder(60).toString().padLeft(2, '0'),
      s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Fil de souvenirs + moments préférés (on peut y retourner d'un appui).
class MemoriesTab extends StatelessWidget {
  const MemoriesTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final memories = (view['memories'] as List).cast<Map<dynamic, dynamic>>();
    final moments = (view['moments'] as List).cast<Map<dynamic, dynamic>>();
    final cards = (view['seriesCards'] as List).cast<Map<dynamic, dynamic>>();
    return ListView(
      padding: contentPadding(context),
      children: [
        if (cards.isNotEmpty) ...[
          const SectionTitle('Séries terminées'),
          for (final c in cards) _SeriesCard(card: c),
          const SizedBox(height: 20),
        ],
        if (moments.isNotEmpty) ...[
          const Text('Moments préférés', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text(
            'Pendant la lecture, le bouton ♡ marque un passage. Marqué par vous deux à 30 s près : moment partagé 💞',
            style: TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 8),
          for (final m in moments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(m['shared'] == true ? '💞' : '♡', style: const TextStyle(fontSize: 24)),
              title: Text('${m['title']} · ${_time(m['position'] as num)}'),
              subtitle: Text('${m['author']}${m['note'] != null ? ' : « ${m['note']} »' : ''}'),
              trailing: const Icon(Icons.play_circle_outline),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DetailPage(
                    room: room,
                    item: MetaItem(
                      id: m['metaId'] as String,
                      type: m['type'] as String? ?? 'series',
                      name: m['title'] as String,
                    ),
                    autoPlay: true,
                    startVideoId: m['videoId'] as String,
                    startAt: (m['position'] as num).toDouble(),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
        ],
        const Text('Votre histoire', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (memories.isEmpty)
          const Text(
            'Vos premiers souvenirs apparaîtront ici : première séance, paliers d\'heures, séries terminées, gros paris gagnés…',
            style: TextStyle(color: AppColors.textDim),
          ),
        for (final m in memories)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Column(
                    children: [
                      Text(m['icon'] as String, style: const TextStyle(fontSize: 24)),
                      Expanded(child: Container(width: 2, color: AppColors.surfaceHigh)),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        if (m['subtitle'] != null)
                          Text(m['subtitle'] as String, style: const TextStyle(color: AppColors.textDim)),
                        Text(
                          formatDate(m['at'] as int, time: false),
                          style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
