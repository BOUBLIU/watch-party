import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import '../../services/settings.dart';
import '../../services/tailscale.dart';
import 'chat_view.dart';
import '../common/theme.dart';

/// « Regarder ensemble » : état du salon, invitation, membres et discussion.
class RoomPage extends StatelessWidget {
  const RoomPage({super.key, required this.room});

  final RoomController room;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Regarder ensemble')),
      body: ListenableBuilder(
        listenable: room,
        builder: (context, _) => switch (room.status) {
          _ when room.testMode => _TestRoom(room: room),
          RoomStatus.connected => _InRoom(room: room),
          RoomStatus.connecting => const Center(child: CircularProgressIndicator()),
          RoomStatus.searching => _Searching(room: room),
          _ => _Lobby(room: room),
        },
      ),
    );
  }
}

/// Mode test : pas de vrai salon, on explique et on propose d'en sortir.
class _TestRoom extends StatelessWidget {
  const _TestRoom({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.science_outlined, size: 48, color: AppColors.amber),
            const SizedBox(height: 16),
            const Text('Mode test actif', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text(
              'Tu es dans un salon d\'essai sur cet appareil, avec ${RoomController.testPartnerName} '
              '(toujours présent). Le vrai salon reprend quand tu quittes le mode test.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textDim, height: 1.5),
            ),
            const SizedBox(height: 24),
            if (room.status == RoomStatus.connecting)
              const CircularProgressIndicator()
            else
              FilledButton.icon(
                icon: const Icon(Icons.logout),
                label: const Text('Quitter le mode test'),
                onPressed: () => room.setTestMode(false),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Ligne d'état de Tailscale, avec une action quand il faut intervenir.
class TailscaleStatus extends StatelessWidget {
  const TailscaleStatus({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return const SizedBox.shrink();
    return ValueListenableBuilder<TailscaleState>(
      valueListenable: Tailscale.state,
      builder: (context, s, _) {
        final (icon, color) = switch (s) {
          TailscaleState.connected => (Icons.check_circle, AppColors.green),
          TailscaleState.starting || TailscaleState.unknown => (Icons.sync, AppColors.textDim),
          _ => (Icons.warning_amber, AppColors.warning),
        };
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Icon(icon, size: 18, color: color),
              Text(s.label, style: TextStyle(color: color)),
              if (s == TailscaleState.notInstalled)
                TextButton(
                  onPressed: () => Process.start('explorer', ['https://tailscale.com/download/windows']),
                  child: const Text('Installer Tailscale'),
                ),
              if (s == TailscaleState.needsLogin || s == TailscaleState.stopped)
                TextButton(onPressed: Tailscale.ensureRunning, child: const Text('Réessayer')),
            ],
          ),
        );
      },
    );
  }
}

class _Searching extends StatelessWidget {
  const _Searching({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 48, height: 48, child: CircularProgressIndicator()),
          const SizedBox(height: 24),
          const Text('En attente du PC de l\'hôte…', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Text(
            'Tu seras connecté·e automatiquement dès que Choupiflix sera ouvert sur son PC.\n'
            'Tu peux utiliser l\'app en attendant.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textDim, height: 1.4),
          ),
          if (room.error != null) ...[
            const SizedBox(height: 12),
            Text(
              room.error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textDim, fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          const TailscaleStatus(),
          const SizedBox(height: 16),
          TextButton(onPressed: room.stopSearching, child: const Text('Arrêter d\'attendre')),
        ],
      ),
    ),
  );
}

class _Lobby extends StatefulWidget {
  const _Lobby({required this.room});
  final RoomController room;

  @override
  State<_Lobby> createState() => _LobbyState();
}

class _LobbyState extends State<_Lobby> {
  late final _address = TextEditingController(text: widget.room.settings.lastHost);
  late final _code = TextEditingController(text: widget.room.settings.lastCode);
  bool _manual = false;

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final parsed = RoomController.parseInvitation(data?.text ?? '');
    if (!mounted) return;
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucune invitation dans le presse-papiers. Copie d\'abord le message reçu.')),
      );
      setState(() => _manual = true);
      return;
    }
    _address.text = parsed.$1;
    _code.text = parsed.$2;
    _join();
  }

  void _join() {
    final settings = widget.room.settings;
    settings.role = DeviceRole.guest;
    widget.room.join(_address.text, _code.text, retry: settings.autoJoin);
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final hasLast = room.settings.lastHost.isNotEmpty;
    final guestFirst = room.settings.role == DeviceRole.guest || room.badCode;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (room.error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFF3A1212), borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: AppColors.danger),
                        const SizedBox(width: 12),
                        Expanded(child: Text(room.error!)),
                      ],
                    ),
                  ),
                // Qui rejoint voit d'abord « Rejoindre » ; l'hôte voit d'abord « Ouvrir ».
                if (guestFirst) ...[
                  const Text('Rejoins un salon', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text(
                    'Copie le message d\'invitation reçu, puis appuie sur le bouton. C\'est à faire une seule fois : '
                    'ensuite l\'app se connecte toute seule.',
                    style: TextStyle(color: AppColors.textDim),
                  ),
                  const SizedBox(height: 14),
                  if (hasLast && !_manual && !room.badCode)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.cream, foregroundColor: AppColors.ink),
                        onPressed: _join,
                        icon: const Icon(Icons.login),
                        label: Text('Rejoindre ${room.settings.lastHost}'),
                      ),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste),
                    label: const Text('Coller l\'invitation'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _manual = !_manual),
                    child: Text(_manual ? 'Masquer' : 'Saisir l\'adresse et le code à la main'),
                  ),
                  if (_manual) ...[
                    TextField(
                      controller: _address,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(labelText: 'Adresse du PC', hintText: '100.101.102.103'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'Code du salon', hintText: 'ABC123'),
                      onSubmitted: (_) => _join(),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _join, child: const Text('Rejoindre')),
                  ],
                  const SizedBox(height: 40),
                  const Text('Ouvre ton salon', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text(
                    'Sur le PC : il fait office de serveur, laisse-le allumé pendant la séance.',
                    style: TextStyle(color: AppColors.textDim),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () {
                      room.settings.role = DeviceRole.host;
                      room.host();
                    },
                    icon: const Icon(Icons.cast),
                    label: const Text('Ouvrir le salon'),
                  ),
                ] else ...[
                  const Text('Ouvre ton salon', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text(
                    'Sur le PC : il fait office de serveur, laisse-le allumé pendant la séance.',
                    style: TextStyle(color: AppColors.textDim),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () {
                      room.settings.role = DeviceRole.host;
                      room.host();
                    },
                    icon: const Icon(Icons.cast),
                    label: const Text('Ouvrir le salon'),
                  ),
                  const SizedBox(height: 40),
                  const Text('Rejoins un salon', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text(
                    'Copie le message d\'invitation reçu, puis appuie sur le bouton. C\'est à faire une seule fois : '
                    'ensuite l\'app se connecte toute seule.',
                    style: TextStyle(color: AppColors.textDim),
                  ),
                  const SizedBox(height: 14),
                  if (hasLast && !_manual && !room.badCode)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.cream, foregroundColor: AppColors.ink),
                        onPressed: _join,
                        icon: const Icon(Icons.login),
                        label: Text('Rejoindre ${room.settings.lastHost}'),
                      ),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste),
                    label: const Text('Coller l\'invitation'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _manual = !_manual),
                    child: Text(_manual ? 'Masquer' : 'Saisir l\'adresse et le code à la main'),
                  ),
                  if (_manual) ...[
                    TextField(
                      controller: _address,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(labelText: 'Adresse du PC', hintText: '100.101.102.103'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(labelText: 'Code du salon', hintText: 'ABC123'),
                      onSubmitted: (_) => _join(),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _join, child: const Text('Rejoindre')),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _InRoom extends StatelessWidget {
  const _InRoom({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final info = ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (room.isHost) _Invite(room: room),
        const SizedBox(height: 16),
        const Text('Dans le salon', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 18,
          runSpacing: 12,
          children: [
            for (final m in room.members)
              Column(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: m.host ? AppColors.accent : const Color(0xFF2B5DD8),
                    child: Text(
                      m.name.isEmpty ? '?' : m.name[0].toUpperCase(),
                      style: const TextStyle(fontSize: 24, color: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(m.name),
                  if (m.buffering) const Text('chargement…', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
                ],
              ),
          ],
        ),
        if (room.members.length < 2) ...[
          const SizedBox(height: 12),
          const Text('Personne d\'autre pour l\'instant.', style: TextStyle(color: AppColors.textDim)),
        ],
        const SizedBox(height: 24),
        if (room.remote.media != null)
          Card(
            child: ListTile(
              leading: Icon(room.remote.media!.youtubeId == null ? Icons.movie : Icons.smart_display),
              title: Text(room.remote.media!.title),
              subtitle: Text('Lancé par ${room.remote.by ?? '?'}'),
            ),
          ),
        const SizedBox(height: 24),
        Center(
          child: TextButton.icon(
            onPressed: () {
              // Quitter volontairement : on ne se reconnecte plus tout seul jusqu'au prochain lancement.
              room.leave();
            },
            icon: const Icon(Icons.logout),
            label: Text(room.isHost ? 'Fermer le salon' : 'Quitter le salon'),
          ),
        ),
      ],
    );
    final chat = Container(
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: ChatView(room: room),
    );
    if (MediaQuery.sizeOf(context).width >= 900) {
      return Row(
        children: [
          Expanded(flex: 3, child: info),
          Expanded(flex: 2, child: chat),
        ],
      );
    }
    return Column(
      children: [
        Expanded(flex: 3, child: info),
        Expanded(flex: 2, child: chat),
      ],
    );
  }
}

/// Code fixe + bouton « Copier l'invitation » (à envoyer une seule fois).
class _Invite extends StatelessWidget {
  const _Invite({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final code = room.roomCode ?? '';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF6E3322), AppColors.surface]),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Ton salon est ouvert', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text(
            'Le code ne change jamais : envoie l\'invitation une seule fois, ensuite la connexion se fait toute seule.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 14),
          SelectableText(code, style: const TextStyle(fontSize: 38, letterSpacing: 8, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.cream, foregroundColor: AppColors.ink),
                onPressed: () async {
                  final text = await room.invitation();
                  await Clipboard.setData(ClipboardData(text: text));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Invitation copiée : colle-la dans votre conversation.')),
                    );
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copier l\'invitation'),
              ),
            ],
          ),
          const SizedBox(height: Space.md),
          const TailscaleStatus(),
          FutureBuilder(
            future: RoomController.localAddresses(),
            builder: (context, snap) {
              final list = snap.data ?? const [];
              if (snap.connectionState != ConnectionState.done) return const SizedBox.shrink();
              final tailscale = list.where((e) => e.$2.startsWith('Tailscale')).toList();
              if (tailscale.isEmpty) {
                return const Text(
                  '⚠ Tailscale n\'est pas détecté sur ce PC : sans lui, personne ne pourra te rejoindre à distance.',
                  style: TextStyle(color: AppColors.warning),
                );
              }
              return Text(
                'Adresse : ${tailscale.first.$1}:${room.port}',
                style: const TextStyle(color: Colors.white70),
              );
            },
          ),
        ],
      ),
    );
  }
}
