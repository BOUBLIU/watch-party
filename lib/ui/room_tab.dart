import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../room_controller.dart';
import 'chat_view.dart';

class RoomTab extends StatelessWidget {
  const RoomTab({super.key, required this.room});

  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final content = switch (room.status) {
      RoomStatus.connected => _InRoom(room: room),
      RoomStatus.connecting => const Center(child: CircularProgressIndicator()),
      _ => _Lobby(room: room),
    };
    return content;
  }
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

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Watch Party', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          'Regardez vos films Stremio ensemble, à distance, parfaitement synchronisés.',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        if (room.error != null) ...[
          const SizedBox(height: 16),
          Card(
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(room.error!),
              trailing: room.status == RoomStatus.lost
                  ? TextButton(onPressed: room.reconnect, child: const Text('Se reconnecter'))
                  : null,
            ),
          ),
        ],
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cast),
                    const SizedBox(width: 12),
                    Text('Créer un salon', style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Ton appareil devient le serveur : il faut le laisser allumé pendant la séance. '
                  'Idéal sur le PC Windows.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: room.host,
                  icon: const Icon(Icons.add),
                  label: const Text('Créer le salon'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.login),
                    const SizedBox(width: 12),
                    Text('Rejoindre un salon', style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _address,
                  decoration: const InputDecoration(
                    labelText: 'Adresse du PC de l\'hôte',
                    hintText: '100.101.102.103 (Tailscale)',
                  ),
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  decoration: const InputDecoration(labelText: 'Code du salon', hintText: 'ABC123'),
                  textCapitalization: TextCapitalization.characters,
                  onSubmitted: (_) => room.join(_address.text, _code.text),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: () => room.join(_address.text, _code.text),
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('Rejoindre'),
                ),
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
    final theme = Theme.of(context);
    final info = ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(child: Text(room.isHost ? 'Ton salon' : 'Salon rejoint', style: theme.textTheme.headlineSmall)),
            OutlinedButton.icon(
              onPressed: room.leave,
              icon: const Icon(Icons.logout),
              label: Text(room.isHost ? 'Fermer' : 'Quitter'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (room.isHost) _HostInfo(room: room),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(title: Text('Dans le salon (${room.members.length})'), leading: const Icon(Icons.people)),
              for (final m in room.members)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(child: Text(m.name.isEmpty ? '?' : m.name[0].toUpperCase())),
                  title: Text(m.name + (m.host ? ' (hôte)' : '')),
                  subtitle: m.buffering ? const Text('Chargement…') : null,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.movie),
            title: Text(room.remote.media?.title ?? 'Aucun film lancé'),
            subtitle: Text(
              room.remote.media == null
                  ? 'Va dans Catalogue, choisis un film puis une source : il se lancera chez tout le monde.'
                  : 'Lancé par ${room.remote.by ?? '?'}',
            ),
          ),
        ),
      ],
    );
    final chat = Card(
      margin: const EdgeInsets.all(12),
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

class _HostInfo extends StatelessWidget {
  const _HostInfo({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = room.roomCode ?? '';
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Code du salon'),
            Row(
              children: [
                SelectableText(
                  code,
                  style: theme.textTheme.displaySmall?.copyWith(letterSpacing: 6, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  tooltip: 'Copier',
                  icon: const Icon(Icons.copy),
                  onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('Adresse à donner à l\'invité'),
            FutureBuilder(
              future: RoomController.localAddresses(),
              builder: (context, snap) {
                final list = snap.data ?? const [];
                if (list.isEmpty) return const Text('Recherche des adresses…');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (ip, label) in list)
                      Row(
                        children: [
                          SelectableText('$ip:${room.port}', style: theme.textTheme.titleMedium),
                          const SizedBox(width: 8),
                          Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
                          IconButton(
                            icon: const Icon(Icons.copy, size: 18),
                            onPressed: () => Clipboard.setData(ClipboardData(text: '$ip:${room.port}')),
                          ),
                        ],
                      ),
                    if (!list.any((e) => e.$2.startsWith('Tailscale')))
                      Text(
                        'Tailscale n\'est pas détecté : à distance, installe-le (voir le guide) ou '
                        'redirige le port ${room.port} sur ta box.',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
