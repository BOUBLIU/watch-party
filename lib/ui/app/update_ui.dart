import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../main.dart' show navigatorKey;
import '../../room_controller.dart';
import '../../services/update.dart';
import '../common/components.dart';
import '../common/theme.dart';

/// Propose la mise à jour au bon moment (jamais pendant une vidéo) et affiche
/// un bandeau quand les deux appareils n'ont pas la même version du salon.
class UpdateFrame extends StatefulWidget {
  const UpdateFrame({super.key, required this.room, required this.child});

  final RoomController room;
  final Widget child;

  @override
  State<UpdateFrame> createState() => _UpdateFrameState();
}

class _UpdateFrameState extends State<UpdateFrame> {
  UpdateService get _updates => widget.room.updates;
  int _promptedBuild = 0;

  @override
  void initState() {
    super.initState();
    _updates.addListener(_maybePrompt);
    widget.room.addListener(_maybePrompt);
    _updates.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final outcome = _updates.takeOutcome();
      if (outcome != null) notify(outcome, duration: const Duration(seconds: 8));
    });
  }

  @override
  void dispose() {
    _updates.removeListener(_maybePrompt);
    widget.room.removeListener(_maybePrompt);
    super.dispose();
  }

  void _maybePrompt() {
    if (!_updates.shouldPrompt || _promptedBuild == _updates.latest!.build || widget.room.busyWatching) return;
    final context = navigatorKey.currentContext;
    if (context == null) return;
    _promptedBuild = _updates.latest!.build;
    // Hors de la notification en cours : on ouvre la fenêtre juste après.
    scheduleMicrotask(() {
      if (context.mounted) unawaited(showUpdateDialog(context, widget.room));
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.room, _updates]),
    builder: (context, _) {
      final gap = widget.room.versionGap;
      if (gap == null) return widget.child;
      return Column(
        children: [
          _VersionBanner(room: widget.room, gap: gap),
          Expanded(
            child: MediaQuery.removePadding(context: context, removeTop: true, child: widget.child),
          ),
        ],
      );
    },
  );
}

class _VersionBanner extends StatelessWidget {
  const _VersionBanner({required this.room, required this.gap});
  final RoomController room;
  final VersionGap gap;

  @override
  Widget build(BuildContext context) {
    final updates = room.updates;
    final peer = room.versionPeer ?? 'L\'autre appareil';
    final text = switch (gap) {
      VersionGap.updateMine when room.isHost => '$peer a une version plus récente : mets Choupiflix à jour sur ce PC.',
      VersionGap.updateMine => 'Mets Choupiflix à jour pour rejoindre le salon.',
      VersionGap.updateOther when room.isHost =>
        '$peer a une version plus ancienne : il faut mettre à jour Choupiflix sur cet appareil.',
      VersionGap.updateOther => 'Le PC de l\'hôte doit mettre Choupiflix à jour pour que tu puisses le rejoindre.',
    };
    const ink = Color(0xFF1A1400);
    return Material(
      color: AppColors.warning,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
          child: Row(
            children: [
              const Icon(Icons.system_update_outlined, size: 18, color: ink),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              if (gap == VersionGap.updateMine && updates.available)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: ink,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  onPressed: () => showUpdateDialog(context, room),
                  child: const Text('Mettre à jour'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fenêtre « Quoi de neuf » : nouveautés, puis téléchargement et installation.
Future<void> showUpdateDialog(BuildContext context, RoomController room) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _UpdateDialog(room: room),
);

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final u = room.updates;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final info = u.latest;
        if (info == null) return const SizedBox.shrink();
        final busy = u.phase == UpdatePhase.downloading || u.phase == UpdatePhase.installing;
        final changes = u.changes;
        final guestOnline = room.isHost && room.members.length > 1;
        return AlertDialog(
          title: Text('Nouvelle version de Choupiflix (${info.build})'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Quoi de neuf', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: Space.sm),
                  if (changes.isEmpty) const Text('Corrections et petites améliorations.'),
                  for (final c in changes.take(15))
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('•  ', style: TextStyle(color: AppColors.textDim)),
                          Expanded(child: Text(c)),
                        ],
                      ),
                    ),
                  if (changes.length > 15)
                    Text(
                      '… et ${changes.length - 15} autres changements.',
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                  const SizedBox(height: Space.lg),
                  if (u.needsReinstall)
                    const _Note(
                      icon: Icons.info_outline,
                      text:
                          'Une dernière fois, il faut désinstaller Choupiflix puis installer la nouvelle version '
                          'depuis la page de téléchargement (changement de signature). Ensuite, les mises à jour '
                          'se feront d\'un appui, ici. Ton invitation sera à recoller.',
                    )
                  else if (guestOnline)
                    _Note(
                      icon: Icons.wifi_off_outlined,
                      text:
                          '${room.otherPlayerName ?? 'Ton invité·e'} sera déconnecté·e le temps du redémarrage '
                          '(moins d\'une minute), puis se reconnectera tout·e seul·e.',
                    )
                  else if (!u.needsReinstall && u.phase == UpdatePhase.idle)
                    Text(
                      Platform.isAndroid
                          ? 'Android va te demander de confirmer l\'installation.'
                          : 'Choupiflix va se fermer et redémarrer tout seul.',
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                  if (u.phase == UpdatePhase.downloading) ...[
                    LinearProgressIndicator(value: u.progress),
                    const SizedBox(height: Space.xs),
                    Text('Téléchargement… ${(u.progress * 100).round()} %'),
                  ],
                  if (u.phase == UpdatePhase.installing) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: Space.xs),
                    const Text('Installation… Choupiflix va redémarrer.'),
                  ],
                  if (u.phase == UpdatePhase.failed && u.error != null)
                    _Note(icon: Icons.error_outline, text: u.error!, color: AppColors.danger),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      u.skip();
                      Navigator.of(context).pop();
                    },
              child: const Text('Plus tard'),
            ),
            if (u.needsReinstall)
              FilledButton.icon(
                icon: const Icon(Icons.link),
                label: const Text('Copier le lien'),
                onPressed: () async {
                  await Clipboard.setData(const ClipboardData(text: releasePage));
                  notify('Lien copié : ouvre-le dans ton navigateur.');
                },
              )
            else
              FilledButton.icon(
                icon: busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.system_update_alt),
                label: Text(u.phase == UpdatePhase.failed ? 'Réessayer' : 'Mettre à jour'),
                onPressed: busy ? null : u.install,
              ),
          ],
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.color = AppColors.textDim});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: Space.sm),
      Expanded(
        child: Text(text, style: TextStyle(color: color)),
      ),
    ],
  );
}

/// Section « Mise à jour » des réglages.
class UpdateSettings extends StatefulWidget {
  const UpdateSettings({super.key, required this.room, required this.version});
  final RoomController room;
  final String version;

  @override
  State<UpdateSettings> createState() => _UpdateSettingsState();
}

class _UpdateSettingsState extends State<UpdateSettings> {
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    await widget.room.updates.check();
    if (!mounted) return;
    setState(() => _checking = false);
    final u = widget.room.updates;
    if (u.available) {
      unawaited(showUpdateDialog(context, widget.room));
    } else if (u.latest == null) {
      notify('Impossible de vérifier pour l\'instant. Vérifie ta connexion.');
    } else {
      notify('Choupiflix est à jour.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.room.updates;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final installed = u.installedBuild > 0 ? 'Version ${u.installedBuild}' : 'Version de développement';
        final status = !u.enabled
            ? 'Les mises à jour automatiques ne concernent que les versions Windows et Android publiées.'
            : u.available
            ? 'La version ${u.latest!.build} est disponible.'
            : 'Choupiflix vérifie toutes les 3 heures et te propose les nouvelles versions, jamais pendant une vidéo.';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$installed · ${widget.version.length > 7 ? widget.version.substring(0, 7) : widget.version}'),
            const SizedBox(height: Space.xs),
            Text(status, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
            if (u.enabled) ...[
              const SizedBox(height: Space.md),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  if (u.available)
                    FilledButton.icon(
                      icon: const Icon(Icons.system_update_alt),
                      label: const Text('Voir la mise à jour'),
                      onPressed: () => showUpdateDialog(context, widget.room),
                    ),
                  OutlinedButton.icon(
                    icon: _checking
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh),
                    label: const Text('Rechercher une mise à jour'),
                    onPressed: _checking ? null : _check,
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}
