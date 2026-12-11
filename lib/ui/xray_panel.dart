import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../room_controller.dart';
import '../services/tmdb.dart';
import 'detail_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Panneau X-Ray : à la pause, en haut à gauche de la vidéo. Infos de la scène
/// (épisode / film), puis les acteurs ; un clic ouvre la fiche de l'acteur.
class XRayPanel extends StatefulWidget {
  const XRayPanel({super.key, required this.room, required this.media, required this.onClose, this.width});

  final RoomController room;
  final MediaInfo media;
  final VoidCallback onClose;

  /// Largeur voulue (fiche) ; sinon proportionnelle à l'écran (lecteur).
  final double? width;

  @override
  State<XRayPanel> createState() => _XRayPanelState();
}

class _XRayPanelState extends State<XRayPanel> {
  late Future<XRayInfo> _info = _load();
  bool _expanded = false;

  Future<XRayInfo> _load() =>
      widget.room.tmdb.available ? widget.room.tmdb.xray(widget.media) : Future.error(TmdbUnavailable());

  @override
  void didUpdateWidget(XRayPanel old) {
    super.didUpdateWidget(old);
    if (old.media.videoId != widget.media.videoId || old.media.metaId != widget.media.metaId) {
      _info = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = widget.width != null
        ? widget.width!.clamp(240.0, size.width - 32)
        : (size.width * 0.42).clamp(260.0, 400.0);
    // Absorbe les clics : cliquer dans le panneau ne relance pas la vidéo.
    return GestureDetector(
      onTap: () {},
      onDoubleTap: () {},
      child: Container(
        width: width,
        constraints: BoxConstraints(maxHeight: size.height * 0.72),
        decoration: BoxDecoration(
          color: const Color(0xE6101010),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24)],
        ),
        child: FutureBuilder<XRayInfo>(
          future: _info,
          builder: (context, snap) {
            final header = Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
              child: Row(
                children: [
                  const Text(
                    'X-RAY',
                    style: TextStyle(color: AppColors.redText, fontWeight: FontWeight.w900, letterSpacing: 2),
                  ),
                  const Spacer(),
                  IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close, size: 20), onPressed: widget.onClose),
                ],
              ),
            );
            if (snap.connectionState != ConnectionState.done) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  header,
                  const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
                ],
              );
            }
            if (snap.hasError) {
              final e = snap.error;
              final text = e is TmdbUnavailable
                  ? (widget.room.isHost || !widget.room.inRoom
                        ? 'Ajoute ta clé TMDB dans Réglages → X-Ray pour voir les acteurs.'
                        : 'L\'hôte n\'a pas encore configuré le X-Ray.')
                  : e.toString().replaceFirst('Exception: ', '');
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Text(text, style: const TextStyle(color: AppColors.textDim)),
                  ),
                ],
              );
            }
            final info = snap.data!;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                header,
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.title ?? widget.media.name ?? widget.media.title,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      DefaultTextStyle.merge(
                        style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                        child: Wrap(
                          spacing: 10,
                          children: [
                            if (info.rating != null && info.rating! > 0)
                              Text(
                                '★ ${info.rating!.toStringAsFixed(1)}',
                                style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w700),
                              ),
                            if (info.directors.isNotEmpty) Text('Réalisé par ${info.directors.take(2).join(', ')}'),
                          ],
                        ),
                      ),
                      if (info.overview != null) ...[
                        const SizedBox(height: 8),
                        GestureDetector(
                          onTap: () => setState(() => _expanded = !_expanded),
                          child: Text(
                            info.overview!,
                            maxLines: _expanded ? null : 4,
                            overflow: _expanded ? null : TextOverflow.ellipsis,
                            style: const TextStyle(height: 1.35, fontSize: 13.5),
                          ),
                        ),
                      ],
                      if (info.cast.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const Text('Avec', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      ],
                    ],
                  ),
                ),
                for (final c in info.cast)
                  InkWell(
                    onTap: () => showActor(context, widget.room, c),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(
                        children: [
                          ClipOval(
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: NetImage(
                                c.photo,
                                width: 44,
                                height: 44,
                                placeholder: Container(
                                  color: AppColors.surfaceHigh,
                                  alignment: Alignment.center,
                                  child: Text(c.name.isEmpty ? '?' : c.name[0]),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                if (c.character != null)
                                  Text(
                                    c.character!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                                  ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: AppColors.textDim, size: 18),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// X-Ray depuis la fiche : qui joue dans le film (ou dans toute la série).
Future<void> showXRay(BuildContext context, RoomController room, MetaItem meta) => showDialog<void>(
  context: context,
  builder: (dialog) => Dialog(
    backgroundColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(16),
    child: XRayPanel(
      room: room,
      width: 440,
      media: MediaInfo(title: meta.name, url: '', metaType: meta.type, metaId: meta.id, name: meta.name),
      onClose: () => Navigator.pop(dialog),
    ),
  ),
);

/// Fiche d'un acteur : photo, biographie, et ses films / séries connus
/// (un clic les ouvre dans Choupiflix).
Future<void> showActor(BuildContext context, RoomController room, CastMember actor) {
  return showDialog<void>(
    context: context,
    builder: (dialog) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
        child: FutureBuilder<PersonInfo>(
          future: room.tmdb.person(actor.id),
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()));
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(snap.error.toString().replaceFirst('Exception: ', '')),
              );
            }
            final p = snap.data!;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: NetImage(p.photo ?? actor.photo, width: 110, height: 165),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                          if (actor.character != null)
                            Text('Ici : ${actor.character}', style: const TextStyle(color: AppColors.textDim)),
                          const SizedBox(height: 8),
                          if (p.birthday != null)
                            Text(
                              'Né·e le ${_date(p.birthday!)}${p.place != null ? '\n${p.place}' : ''}',
                              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fermer',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(dialog),
                    ),
                  ],
                ),
                if (p.bio != null) ...[const SizedBox(height: 16), Text(p.bio!, style: const TextStyle(height: 1.4))],
                if (p.knownFor.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  const Text('Connu·e pour', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 190,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: p.knownFor.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, i) {
                        final k = p.knownFor[i];
                        return PosterCard(
                          title: k.title,
                          poster: k.poster,
                          width: 100,
                          subtitle: [k.title, if (k.year != null) k.year!].join(' · '),
                          onTap: () => _openKnownFor(dialog, room, k),
                        );
                      },
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}

Future<void> _openKnownFor(BuildContext dialog, RoomController room, KnownFor k) async {
  final nav = Navigator.of(dialog);
  final messenger = ScaffoldMessenger.maybeOf(dialog);
  try {
    final imdb = await room.tmdb.imdbId(k);
    if (imdb == null) throw Exception();
    nav.pop();
    nav.push(
      MaterialPageRoute(
        builder: (_) => DetailPage(
          room: room,
          item: MetaItem(id: imdb, type: k.mediaType == 'tv' ? 'series' : 'movie', name: k.title, poster: k.poster),
        ),
      ),
    );
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text('« ${k.title} » n\'est pas disponible dans le catalogue.')));
  }
}

String _date(String iso) {
  final p = iso.split('-');
  if (p.length != 3) return iso;
  const months = [
    'janvier',
    'février',
    'mars',
    'avril',
    'mai',
    'juin',
    'juillet',
    'août',
    'septembre',
    'octobre',
    'novembre',
    'décembre',
  ];
  final m = int.tryParse(p[1]) ?? 1;
  return '${int.tryParse(p[2]) ?? p[2]} ${months[(m - 1).clamp(0, 11)]} ${p[0]}';
}
