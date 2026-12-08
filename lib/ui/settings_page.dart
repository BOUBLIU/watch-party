import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../main.dart' show appVersion;
import '../room_controller.dart';
import '../services/addons.dart';
import '../services/diag.dart';

import 'package:flutter/services.dart';

import '../services/settings.dart';
import '../services/source_picker.dart';
import 'theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.room});

  final RoomController room;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Settings get settings => widget.room.settings;
  late final _name = TextEditingController(text: settings.name);
  late final _port = TextEditingController(text: '${settings.port}');
  late final _tmdb = TextEditingController(text: settings.tmdbKey);
  late final _claude = TextEditingController(text: settings.claudeKey);
  bool? _tmdbOk;
  bool _tmdbChecking = false;

  Future<void> _checkTmdb() async {
    settings.tmdbKey = _tmdb.text;
    setState(() => _tmdbChecking = true);
    final ok = await widget.room.tmdb.check(_tmdb.text);
    if (mounted) {
      setState(() {
        _tmdbChecking = false;
        _tmdbOk = ok;
      });
    }
  }

  final _addon = TextEditingController();
  bool _adding = false;
  String? _addonError;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _tmdb.dispose();
    _claude.dispose();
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
      final list = [...settings.addons];
      if (!list.map(AddonService.normalize).contains(addon.baseUrl)) list.add(addon.baseUrl);
      settings.addons = list;
      _addon.clear();
    } catch (e) {
      _addonError = 'Addon introuvable : $e';
    }
    if (mounted) setState(() => _adding = false);
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 28),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: 13,
            letterSpacing: 1.2,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final role = settings.role;
    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
            children: [
              _section('Profil', [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Ton prénom'),
                  onChanged: (v) => settings.name = v,
                ),
              ]),
              _section('Regarder ensemble', [
                SegmentedButton<DeviceRole?>(
                  segments: const [
                    ButtonSegment(value: DeviceRole.host, label: Text('J\'accueille'), icon: Icon(Icons.computer)),
                    ButtonSegment(value: DeviceRole.guest, label: Text('Je rejoins'), icon: Icon(Icons.phone_android)),
                    ButtonSegment(value: null, label: Text('Seul·e')),
                  ],
                  selected: {role},
                  onSelectionChanged: (s) => setState(() => settings.role = s.first),
                ),
                if (role == DeviceRole.host) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ouvrir le salon au lancement'),
                    subtitle: const Text('Plus besoin d\'appuyer sur « Ouvrir le salon ».'),
                    value: settings.autoHost,
                    onChanged: (v) => setState(() => settings.autoHost = v),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Code du salon'),
                    subtitle: Text('${settings.roomCode} — toujours le même'),
                    trailing: TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (dialog) => AlertDialog(
                          title: const Text('Changer le code ?'),
                          content: const Text('Ton invité·e devra recoller une nouvelle invitation.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Annuler')),
                            FilledButton(
                              onPressed: () {
                                settings.regenerateRoomCode();
                                Navigator.pop(dialog);
                                setState(() {});
                                if (widget.room.isHost) widget.room.host();
                              },
                              child: const Text('Changer'),
                            ),
                          ],
                        ),
                      ),
                      child: const Text('Changer'),
                    ),
                  ),
                ],
                if (role == DeviceRole.guest) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Rejoindre automatiquement'),
                    subtitle: Text(
                      settings.lastHost.isEmpty
                          ? 'Rejoins une première fois un salon pour l\'activer.'
                          : 'Se connecte à ${settings.lastHost} dès qu\'il est en ligne, et se reconnecte en cas de coupure.',
                    ),
                    value: settings.autoJoin,
                    onChanged: (v) => setState(() => settings.autoJoin = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lire via le PC de l\'hôte'),
                    subtitle: const Text(
                      'Si les vidéos ne se lancent pas chez toi. Utilise la connexion de l\'hôte '
                      '(bascule aussi automatiquement en cas d\'erreur).',
                    ),
                    value: settings.preferRelay,
                    onChanged: (v) => setState(() => widget.room.setRelay(v)),
                  ),
                ],
              ]),
              if (Platform.isWindows)
                _section('Tailscale', [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lancer Tailscale automatiquement'),
                    subtitle: const Text('À l\'ouverture de Choupiflix, Tailscale est démarré et connecté tout seul.'),
                    value: settings.autoTailscale,
                    onChanged: (v) => setState(() => settings.autoTailscale = v),
                  ),
                ]),
              _section('X-Ray', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Afficher le X-Ray à la pause'),
                  subtitle: const Text('Les acteurs et les infos de l\'épisode apparaissent en haut à gauche.'),
                  value: settings.xrayOnPause,
                  onChanged: (v) => setState(() => settings.xrayOnPause = v),
                ),
                if (settings.role != DeviceRole.guest) ...[
                  const Text(
                    'Clé TMDB (gratuite) : themoviedb.org → Paramètres → API. Colle la « Clé d\'API » ou le '
                    '« Jeton d\'accès en lecture ». Elle reste sur ce PC ; ton invité·e en profite sans rien configurer.',
                    style: TextStyle(color: AppColors.textDim, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _tmdb,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: 'Clé TMDB',
                            helperText: switch (_tmdbOk) {
                              true => '✓ Clé valide',
                              false => null,
                              null => null,
                            },
                            errorText: _tmdbOk == false ? 'Clé refusée par TMDB (ou pas de connexion)' : null,
                          ),
                          onChanged: (v) {
                            settings.tmdbKey = v;
                            setState(() => _tmdbOk = null);
                          },
                          onSubmitted: (_) => _checkTmdb(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 56,
                        child: _tmdbChecking
                            ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator())
                            : FilledButton(onPressed: _checkTmdb, child: const Text('Vérifier')),
                      ),
                    ],
                  ),
                ],
              ]),
              if (settings.role != DeviceRole.guest)
                _section('Paris (Claude)', [
                  const Text(
                    'Après chaque épisode noté, Claude propose des paris sur le suivant et arbitre les désaccords. '
                    'Les appels sont faits par ce PC (le serveur du salon) : la clé reste ici, ton invité·e n\'en a pas besoin.\n'
                    'Clé API : console.anthropic.com → API Keys.',
                    style: TextStyle(color: AppColors.textDim, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _claude,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Clé API Claude', hintText: 'sk-ant-…'),
                    onChanged: (v) => settings.claudeKey = v,
                  ),
                  const SizedBox(height: 12),
                  const Text('Modèle'),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'claude-haiku-5-5', label: Text('Haiku (économique)')),
                      ButtonSegment(value: 'claude-sonnet-5-5', label: Text('Sonnet')),
                      ButtonSegment(value: 'claude-opus-5-5', label: Text('Opus')),
                    ],
                    selected: {settings.claudeModel},
                    onSelectionChanged: (s) => setState(() => settings.claudeModel = s.first),
                  ),
                ]),
              _section('Lecture', [
                const Text('Qualité choisie automatiquement'),
                const SizedBox(height: 8),
                SegmentedButton<QualityPref>(
                  segments: [
                    for (final q in QualityPref.values) ButtonSegment(value: q, label: Text(q.label.split(' ').first)),
                  ],
                  selected: {settings.quality},
                  onSelectionChanged: (s) => setState(() => settings.quality = s.first),
                ),
                const SizedBox(height: 4),
                Text(settings.quality.label, style: const TextStyle(color: AppColors.textDim, fontSize: 12)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Privilégier le français'),
                  subtitle: const Text('VF / TRUEFRENCH / MULTI en priorité.'),
                  value: settings.frenchFirst,
                  onChanged: (v) => setState(() => settings.frenchFirst = v),
                ),
              ]),
              _section('Addons Stremio', [
                const Text(
                  'L\'URL de ton addon (Torrentio + TorBox). Elle contient ta clé : elle reste sur cet appareil. '
                  'Ton invité·e n\'en a pas besoin.',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
                const SizedBox(height: 10),
                for (final url in settings.addons)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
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
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _addon,
                        decoration: InputDecoration(
                          labelText: 'URL du manifeste',
                          hintText: 'stremio://… ou https://…/manifest.json',
                          errorText: _addonError,
                          errorMaxLines: 3,
                        ),
                        onSubmitted: (_) => _addAddon(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 56,
                      child: _adding
                          ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator())
                          : FilledButton(onPressed: _addAddon, child: const Text('Ajouter')),
                    ),
                  ],
                ),
              ]),
              _section('Vidéo', [
                const Text('Décodage vidéo'),
                const SizedBox(height: 8),
                SegmentedButton<HwDecode>(
                  segments: [
                    for (final h in HwDecode.values) ButtonSegment(value: h, label: Text(h.label.split(' ').first)),
                  ],
                  selected: {settings.hwdec},
                  onSelectionChanged: (s) => setState(() => settings.hwdec = s.first),
                ),
                const SizedBox(height: 4),
                Text(
                  '${settings.hwdec.label}. Si l\'app se ferme à l\'ouverture d\'un film, garde « Compatible » '
                  'ou essaie « Logiciel ». Prend effet au prochain lancement.',
                  style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                ),
              ]),
              _section('Diagnostic', [
                const Text(
                  'Si l\'app se ferme ou qu\'une vidéo ne se lance pas, copie le journal et envoie-le : '
                  'il explique ce qui s\'est passé. Il reste sur l\'appareil.',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('Copier le journal'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: Diag.read()));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Journal copié.')));
                        }
                      },
                    ),
                    TextButton(onPressed: Diag.clear, child: const Text('Effacer')),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('Version $appVersion', style: TextStyle(color: AppColors.textDim, fontSize: 12)),
              ]),
              _section('Avancé', [
                TextField(
                  controller: _port,
                  decoration: const InputDecoration(labelText: 'Port du salon', helperText: 'Par défaut 8642'),
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    final p = int.tryParse(v);
                    if (p != null && p > 0 && p < 65536) settings.port = p;
                  },
                ),
              ]),
            ],
          ),
        ),
      ),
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
