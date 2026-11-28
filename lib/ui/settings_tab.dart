import 'package:material_ui/material_ui.dart';

import '../room_controller.dart';
import '../services/addons.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, required this.room});

  final RoomController room;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  late final _name = TextEditingController(text: widget.room.settings.name);
  late final _port = TextEditingController(text: '${widget.room.settings.port}');
  final _addon = TextEditingController();
  bool _adding = false;
  String? _addonError;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _addon.dispose();
    super.dispose();
  }

  Future<void> _addAddon() async {
    final input = _addon.text.trim();
    if (input.isEmpty) return;
    setState(() {
      _adding = true;
      _addonError = null;
    });
    try {
      final addon = await widget.room.addons.manifest(input);
      final list = [...widget.room.settings.addons];
      if (!list.map(AddonService.normalize).contains(addon.baseUrl)) list.add(addon.baseUrl);
      widget.room.settings.addons = list;
      _addon.clear();
    } catch (e) {
      _addonError = 'Addon introuvable : $e';
    }
    if (mounted) setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = widget.room.settings;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Réglages', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Ton prénom (affiché dans le salon)'),
          onChanged: (v) => settings.name = v,
        ),
        const SizedBox(height: 24),
        Text('Addons Stremio', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Colle l\'URL de ton addon TorBox (ou Torrentio configuré avec TorBox). '
          'Elle contient ta clé : elle reste uniquement sur cet appareil.\n'
          'L\'invité n\'a pas besoin d\'addon : il reçoit le lien de l\'hôte.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        for (final url in settings.addons)
          Card(
            child: ListTile(
              leading: const Icon(Icons.extension),
              title: FutureBuilder(
                future: widget.room.addons.manifest(url),
                builder: (_, snap) => Text(snap.data?.name ?? 'Addon'),
              ),
              subtitle: Text(_mask(url), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() => settings.addons = [...settings.addons]..remove(url)),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addon,
                decoration: InputDecoration(
                  labelText: 'URL du manifeste',
                  hintText: 'https://…/manifest.json',
                  errorText: _addonError,
                  errorMaxLines: 3,
                ),
                onSubmitted: (_) => _addAddon(),
              ),
            ),
            const SizedBox(width: 8),
            _adding
                ? const SizedBox(
                    width: 40,
                    height: 40,
                    child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()),
                  )
                : FilledButton(onPressed: _addAddon, child: const Text('Ajouter')),
          ],
        ),
        const SizedBox(height: 24),
        Text('Réseau', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        TextField(
          controller: _port,
          decoration: const InputDecoration(labelText: 'Port du salon (hôte)', helperText: 'Par défaut 8642'),
          keyboardType: TextInputType.number,
          onChanged: (v) {
            final p = int.tryParse(v);
            if (p != null && p > 0 && p < 65536) settings.port = p;
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Invité : lire via le PC de l\'hôte'),
          subtitle: const Text(
            'À activer si le lien TorBox direct ne se lance pas chez toi. '
            'Utilise la connexion montante de l\'hôte. (Bascule aussi automatiquement en cas d\'erreur.)',
          ),
          value: settings.preferRelay,
          onChanged: (v) => setState(() => widget.room.setRelay(v)),
        ),
      ],
    );
  }

  /// Masque la partie de l'URL qui contient la clé API.
  static String _mask(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final segs = uri.pathSegments.map((s) => s.length > 12 ? '${s.substring(0, 4)}…' : s).join('/');
    return '${uri.host}/$segs';
  }
}
