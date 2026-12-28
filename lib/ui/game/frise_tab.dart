import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import 'episode_end_page.dart';
import '../common/components.dart';
import '../common/theme.dart';
import '../common/widgets.dart';

const _months = [
  'Janvier',
  'Février',
  'Mars',
  'Avril',
  'Mai',
  'Juin',
  'Juillet',
  'Août',
  'Septembre',
  'Octobre',
  'Novembre',
  'Décembre',
];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1].toLowerCase()}';

/// Affiche de secours pour les anciens épisodes (avant l'enregistrement des
/// affiches) : celle de Cinemeta, à partir de l'identifiant IMDb.
String? posterOf(Map<String, dynamic> e) {
  final p = e['poster'] as String?;
  if (p != null && p.isNotEmpty) return p;
  final id = e['metaId'] as String?;
  if (id != null && RegExp(r'^tt\d+$').hasMatch(id)) return 'https://images.metahub.space/poster/medium/$id/img';
  return null;
}

/// « Frise » : tout ce que vous avez regardé ensemble, du plus récent au plus
/// ancien, avec l'affiche, vos notes et vos commentaires.
class FriseTab extends StatelessWidget {
  const FriseTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final eps = (view['episodes'] as List).cast<Map<String, dynamic>>();
    if (eps.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Votre frise est vide pour l\'instant.\n'
            'Chaque épisode ou film regardé ensemble jusqu\'au bout y apparaîtra, avec vos notes.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textDim, fontSize: 16),
          ),
        ),
      );
    }
    // Un en-tête par mois.
    final rows = <Widget>[];
    String? month;
    for (var i = 0; i < eps.length; i++) {
      final e = eps[i];
      final d = DateTime.fromMillisecondsSinceEpoch((e['watchedTogetherAt'] as num).toInt());
      final m = '${_months[d.month - 1]} ${d.year}';
      if (m != month) {
        month = m;
        rows.add(_MonthHeader(m));
      }
      rows.add(_FriseItem(room: room, view: view, episode: e, date: d, last: i == eps.length - 1));
    }
    return ListView(
      padding: contentPadding(context, top: Space.sm),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
          ),
        ),
      ],
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
  );
}

class _FriseItem extends StatelessWidget {
  const _FriseItem({
    required this.room,
    required this.view,
    required this.episode,
    required this.date,
    required this.last,
  });

  final RoomController room;
  final Map<String, dynamic> view;
  final Map<String, dynamic> episode;
  final DateTime date;
  final bool last;

  String get _subtitle {
    final e = episode;
    if (e['isSeries'] == false) return 'Film';
    final s = e['season'], n = e['episode'];
    if (s != null && n != null) return 'Saison $s · Épisode $n';
    final title = e['title'] as String? ?? '';
    final i = title.indexOf(' · ');
    return i >= 0 ? title.substring(i + 3) : title;
  }

  @override
  Widget build(BuildContext context) {
    final e = episode;
    final mine = e['mine'] as Map?;
    final others = (e['others'] as Map? ?? const {}).cast<String, dynamic>();
    final otherIds = [
      for (final p in (view['players'] as List).cast<Map<dynamic, dynamic>>())
        if (p['id'] != view['me']) p['id'] as String,
    ].take(1);
    final moments = (e['moments'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Le fil de la frise : un point par épisode.
          SizedBox(
            width: 24,
            child: Column(
              children: [
                const SizedBox(height: 18),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.background, width: 2),
                  ),
                ),
                Expanded(child: Container(width: 2, color: last ? Colors.transparent : AppColors.surfaceHigh)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EpisodeEndPage(room: room, episodeKey: e['key'] as String),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: NetImage(
                            posterOf(e),
                            width: 72,
                            height: 108,
                            placeholder: ColoredBox(
                              color: AppColors.surfaceHigh,
                              child: Icon(e['isSeries'] == false ? Icons.movie : Icons.tv, color: AppColors.textDim),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e['seriesName'] as String? ?? e['title'] as String? ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '$_subtitle · ${_day(date)}',
                                style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                              ),
                              const SizedBox(height: 10),
                              _RatingLine(name: 'Toi', rating: mine, missing: 'Pas encore noté', showRate: true),
                              for (final id in otherIds)
                                _RatingLine(
                                  name: playerName(view, id),
                                  rating: others[id] is Map ? (others[id] as Map) : null,
                                  missing: others[id] == null
                                      ? 'Pas encore noté'
                                      : 'A noté 🤫 (visible quand tu auras noté)',
                                ),
                              if (e['bigDisagreement'] == true)
                                const Padding(
                                  padding: EdgeInsets.only(top: Space.sm),
                                  child: StatusChip(
                                    icon: Icons.bolt,
                                    label: 'Gros désaccord',
                                    color: AppColors.warning,
                                  ),
                                ),
                              for (final m in moments)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    '♡ ${m['mine'] == true ? 'Toi' : m['author']} · ${_clock((m['position'] as num).toDouble())}'
                                    '${m['note'] != null ? ' — « ${m['note']} »' : ''}',
                                    style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _clock(double seconds) {
    final d = Duration(seconds: seconds.round());
    String two(int v) => v.toString().padLeft(2, '0');
    return d.inHours > 0
        ? '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${d.inMinutes}:${two(d.inSeconds % 60)}';
  }
}

/// « Toi ★★★★☆ — « Génial » » ; ou « Pas encore noté ».
class _RatingLine extends StatelessWidget {
  const _RatingLine({required this.name, required this.rating, required this.missing, this.showRate = false});
  final String name;
  final Map<dynamic, dynamic>? rating;
  final String missing;
  final bool showRate;

  @override
  Widget build(BuildContext context) {
    final r = rating;
    final stars = (r?['stars'] as num?)?.toInt();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (stars != null)
                Stars(value: stars, size: 16)
              else
                Flexible(
                  child: Text(
                    showRate ? '$missing · toucher pour noter' : missing,
                    style: TextStyle(
                      color: showRate ? AppColors.amber : AppColors.textDim,
                      fontSize: 13,
                      fontWeight: showRate ? FontWeight.w700 : FontWeight.w400,
                      decoration: showRate ? TextDecoration.underline : null,
                      decorationColor: AppColors.amber,
                    ),
                  ),
                ),
            ],
          ),
          if (r?['comment'] != null)
            Padding(
              padding: const EdgeInsets.only(left: 64, top: 2),
              child: Text('« ${r!['comment']} »', style: const TextStyle(fontStyle: FontStyle.italic)),
            ),
        ],
      ),
    );
  }
}
