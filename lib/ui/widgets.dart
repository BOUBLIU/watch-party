import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'theme.dart';

/// Image réseau décodée à la taille affichée (et pas en pleine résolution) :
/// beaucoup moins de mémoire et un défilement plus fluide.
class NetImage extends StatelessWidget {
  const NetImage(this.url, {super.key, this.width, this.height, this.fit = BoxFit.cover, this.placeholder});

  final String? url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final fallback = placeholder ?? const ColoredBox(color: AppColors.surfaceHigh);
    if (url == null || url!.isEmpty) return SizedBox(width: width, height: height, child: fallback);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.network(
      url!,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: width != null && width!.isFinite ? (width! * dpr).round() : null,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 250), child: child),
      errorBuilder: (_, _, _) => SizedBox(width: width, height: height, child: fallback),
    );
  }
}

/// Affiche d'un film, avec en option une barre de progression rouge.
class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.poster,
    required this.onTap,
    this.width = 140,
    this.progress,
    this.subtitle,
  });

  final String title;
  final String? poster;
  final VoidCallback onTap;
  final double width;
  final double? progress;
  final String? subtitle;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget.width;
    final h = w * 1.5;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hover ? 1.06 : 1,
          duration: const Duration(milliseconds: 160),
          child: SizedBox(
            width: w,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Stack(
                    children: [
                      NetImage(
                        widget.poster,
                        width: w,
                        height: h,
                        placeholder: Container(
                          color: AppColors.surfaceHigh,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            widget.title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      if (widget.progress != null)
                        Positioned(left: 0, right: 0, bottom: 0, child: ProgressStrip(widget.progress!)),
                    ],
                  ),
                ),
                if (widget.subtitle != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    widget.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fine barre rouge de progression (« déjà vu à 40 % »).
class ProgressStrip extends StatelessWidget {
  const ProgressStrip(this.value, {super.key, this.height = 4});
  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Stack(
      children: [
        Container(color: Colors.white24),
        FractionallySizedBox(
          widthFactor: value.clamp(0.0, 1.0),
          child: Container(color: AppColors.red),
        ),
      ],
    ),
  );
}

/// Rangée horizontale avec un titre (« Tendances », « Reprendre »…).
/// Sur PC, des flèches apparaissent au survol pour faire défiler.
class MediaRow extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.height = 230,
  });

  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double height;

  @override
  State<MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends State<MediaRow> {
  final _scroll = ScrollController();
  bool _hover = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _page(int dir) {
    final w = context.size?.width ?? 600;
    _scroll.animateTo(
      (_scroll.offset + dir * w * 0.8).clamp(0, _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = edgePadding(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 18, pad, 8),
            child: Text(widget.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          ),
          SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: const _DragScrollBehavior(),
                  child: ListView.separated(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: pad, vertical: 8),
                    itemCount: widget.itemCount,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: widget.itemBuilder,
                  ),
                ),
                if (_hover) ...[_Arrow(left: true, onTap: () => _page(-1)), _Arrow(left: false, onTap: () => _page(1))],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.left, required this.onTap});
  final bool left;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: 0,
    bottom: 0,
    width: 44,
    child: Material(
      color: Colors.black54,
      child: InkWell(onTap: onTap, child: Icon(left ? Icons.chevron_left : Icons.chevron_right, size: 36)),
    ),
  );
}

/// Permet de faire défiler les rangées à la souris (glisser), comme au doigt.
class _DragScrollBehavior extends MaterialScrollBehavior {
  const _DragScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// Marge latérale : plus large sur grand écran.
double edgePadding(BuildContext context) => MediaQuery.sizeOf(context).width >= 900 ? 48 : 16;

/// Rangée d'affiches chargée depuis un catalogue.
class CatalogRow extends StatelessWidget {
  const CatalogRow({super.key, required this.title, required this.future, required this.onOpen});

  final String title;
  final Future<List<MetaItem>> future;
  final ValueChanged<MetaItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final w = posterWidth(context);
    return FutureBuilder<List<MetaItem>>(
      future: future,
      builder: (context, snap) {
        final items = snap.data;
        if (snap.hasError) return const SizedBox.shrink();
        if (items == null) {
          return MediaRow(
            title: title,
            height: w * 1.5 + 16,
            itemCount: 8,
            itemBuilder: (_, _) => Container(
              width: w,
              decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6)),
            ),
          );
        }
        if (items.isEmpty) return const SizedBox.shrink();
        return MediaRow(
          title: title,
          height: w * 1.5 + 16,
          itemCount: items.length,
          itemBuilder: (_, i) =>
              PosterCard(title: items[i].name, poster: items[i].poster, width: w, onTap: () => onOpen(items[i])),
        );
      },
    );
  }
}

double posterWidth(BuildContext context) => MediaQuery.sizeOf(context).width >= 900 ? 160 : 112;
