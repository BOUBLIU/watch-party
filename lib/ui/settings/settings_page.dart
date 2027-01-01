import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../main.dart' show appVersion;
import '../../game/engine.dart' show GameError;
import '../../game/store.dart' show GameBackup;
import '../../room_controller.dart';
import '../../services/addons.dart';
import '../../services/diag.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../services/settings.dart';
import '../../services/source_picker.dart';
import '../common/components.dart';
import '../common/theme.dart';
import '../app/update_ui.dart';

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
    padding: const EdgeInsets.only(top: Space.xxl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title.toUpperCase(),
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: 13,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: Space.sm),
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
                ...[
                  Text(
                    settings.role == DeviceRole.guest
                        ? 'Ici, la clé n\'est utile qu\'en mode test : dans le vrai salon, celle de l\'hôte sert '
                              'pour vous deux. Clé gratuite : themoviedb.org → Paramètres → API.'
                        : 'Clé TMDB (gratuite) : themoviedb.org → Paramètres → API. Colle la « Clé d\'API » ou le '
                              '« Jeton d\'accès en lecture ». Elle reste sur cet appareil ; ton invité·e en profite '
                              'sans rien configurer.',
                    style: const TextStyle(color: AppColors.textDim, fontSize: 13),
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
                            helperText: _tmdbOk == true ? '✓ Clé valide' : null,
                            helperStyle: const TextStyle(color: AppColors.green),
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
                        child: FilledButton(
                          onPressed: _tmdbChecking ? null : _checkTmdb,
                          child: _tmdbChecking
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2.5, semanticsLabel: 'Vérification'),
                                )
                              : const Text('Vérifier'),
                        ),
                      ),
                    ],
                  ),
                ],
              ]),
              if (Platform.isWindows || Platform.isAndroid) _section('YouTube', [YoutubeTabSwitch(settings: settings)]),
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
                          tooltip: 'Supprimer cet addon',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () {
                            final before = settings.addons;
                            setState(() => settings.addons = [...before]..remove(url));
                            notify(
                              'Addon supprimé.',
                              undo: () {
                                settings.addons = before;
                                if (mounted) setState(() {});
                              },
                            );
                          },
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
                      // Désactivé tant que le champ est vide : pas d'erreur possible.
                      child: ListenableBuilder(
                        listenable: _addon,
                        builder: (context, _) => FilledButton(
                          onPressed: _adding || _addon.text.trim().isEmpty ? null : _addAddon,
                          child: _adding
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2.5, semanticsLabel: 'Vérification'),
                                )
                              : const Text('Ajouter'),
                        ),
                      ),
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
              _section('Lancement', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Animation au lancement'),
                  subtitle: const Text('Les deux choupis sous leur plaid, 3 secondes. Un clic la passe.'),
                  value: settings.launchAnimation,
                  onChanged: (v) => setState(() => settings.launchAnimation = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Avec le son'),
                  value: settings.launchSound,
                  onChanged: settings.launchAnimation ? (v) => setState(() => settings.launchSound = v) : null,
                ),
              ]),
              _section('Sauvegardes du jeu', [
                ListenableBuilder(
                  listenable: widget.room,
                  builder: (context, _) => _GameBackups(room: widget.room),
                ),
              ]),
              _section('Mode test', [
                ListenableBuilder(listenable: widget.room, builder: (context, _) => _testSection(context)),
              ]),
              _section('Mise à jour', [UpdateSettings(room: widget.room, version: appVersion)]),
              _section('Diagnostic', [
                const Text(
                  'Si l\'app se ferme ou qu\'une vidéo ne se lance pas, copie le journal et envoie-le : '
                  'il explique ce qui s\'est passé. Quand le salon est ouvert, le journal de l\'autre appareil '
                  'arrive aussi tout seul sur le PC de l\'hôte (ci-dessous).',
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
                        notify('Journal copié : colle-le dans un message.');
                      },
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await confirm(
                          context,
                          title: 'Effacer le journal ?',
                          message: 'Le journal aide à comprendre un plantage. Une fois effacé, il ne peut pas être récupéré.',
                          confirmLabel: 'Effacer',
                          destructive: true,
                        );
                        if (ok) {
                          Diag.clear();
                          notify('Journal effacé.');
                        }
                      },
                      child: const Text('Effacer'),
                    ),
                  ],
                ),
                _ReceivedDiagnostics(room: widget.room),
              ]),
              _section('Avancé', [
                // Vérifié pendant la saisie : un port invalide n'est jamais enregistré.
                ListenableBuilder(
                  listenable: _port,
                  builder: (context, _) {
                    final p = int.tryParse(_port.text);
                    final valid = p != null && p >= 1024 && p < 65536;
                    return TextField(
                      controller: _port,
                      decoration: InputDecoration(
                        labelText: 'Port du salon',
                        helperText:
                            'Par défaut 8642. Prend effet à la prochaine ouverture du salon. '
                            'Si tu le changes, ton invité·e devra recoller l\'invitation.',
                        helperMaxLines: 3,
                        errorText: valid ? null : 'Un nombre entre 1024 et 65535.',
                      ),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (v) {
                        final p = int.tryParse(v);
                        if (p != null && p >= 1024 && p < 65536) settings.port = p;
                      },
                    );
                  },
                ),
                if (settings.role == DeviceRole.host)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Accepter le réseau local'),
                    subtitle: const Text(
                      'Laisse entrer les appareils de la maison (même box) sans Tailscale. Désactivé : seuls les '
                      'appareils passant par Tailscale peuvent rejoindre le salon.',
                    ),
                    value: settings.allowLocalNetwork,
                    onChanged: (v) => setState(() => settings.allowLocalNetwork = v),
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _testSection(BuildContext context) {
    final room = widget.room;
    const dim = TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Activer le mode test'),
          subtitle: const Text(
            'Un salon d\'essai sur cet appareil, avec ses propres points, notes, paris, pactes et « Reprendre ». '
            'Tes vraies données ne sont ni lues ni modifiées.',
          ),
          value: room.testMode,
          onChanged: (on) => _setTestMode(context, on),
        ),
        if (room.testMode) ...[
          const SizedBox(height: 8),
          const Text('Tu joues en tant que'),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Moi'), icon: Icon(Icons.person)),
              ButtonSegment(value: true, label: Text(RoomController.testPartnerName), icon: Icon(Icons.person_outline)),
            ],
            selected: {settings.testAsPartner},
            onSelectionChanged: (s) => room.setTestPartner(s.first),
          ),
          const SizedBox(height: 6),
          const Text(
            'Passe sur le partenaire pour accepter un pacte, noter à sa place ou miser sur ses paris. '
            'Le partenaire est toujours considéré comme présent : tout compte comme « vu ensemble ».',
            style: dim,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: const Text('Effacer les données de test'),
            onPressed: () => _confirmResetTest(context),
          ),
        ],
      ],
    );
  }

  Future<void> _setTestMode(BuildContext context, bool on) async {
    final room = widget.room;
    if (on && room.inRoom && !room.testMode) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Passer en mode test ?'),
          content: Text(
            room.isHost
                ? 'Le vrai salon sera fermé : ${room.otherPlayerName ?? 'ton invité·e'} sera déconnecté·e '
                      'jusqu\'à ce que tu quittes le mode test.'
                : 'Tu quittes le vrai salon le temps des essais. Tu le retrouves en quittant le mode test.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Passer en mode test')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await room.setTestMode(on);
  }

  Future<void> _confirmResetTest(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Effacer les données de test ?',
      message:
          'Points, notes, paris, pactes et souvenirs de test repartent de zéro. Tes vraies données ne bougent pas.',
      confirmLabel: 'Effacer',
      destructive: true,
    );
    if (!ok) return;
    await widget.room.resetTestData();
    notify('Données de test effacées.');
  }

  /// Masque la partie de l'URL qui contient la clé API.
  static String _mask(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final segs = uri.pathSegments.map((s) => s.length > 12 ? '${s.substring(0, 4)}…' : s).join('/');
    return '${uri.host}/$segs';
  }
}

/// Historique du jeu (points, notes, paris, souvenirs) : gardé sur le PC de
/// l'hôte, avec une copie datée par jour. Export et retour en arrière.
class _GameBackups extends StatefulWidget {
  const _GameBackups({required this.room});
  final RoomController room;

  @override
  State<_GameBackups> createState() => _GameBackupsState();
}

class _GameBackupsState extends State<_GameBackups> {
  bool _busy = false;

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final f = await widget.room.exportGame();
      notify('Historique exporté : ${f.path}');
      if (Platform.isWindows) unawaited(Process.run('explorer.exe', ['/select,', f.path]));
    } on GameError catch (e) {
      notify(e.message);
    } catch (e) {
      notify('Export impossible : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final list = await widget.room.gameBackups();
    if (!mounted) return;
    if (list.isEmpty) {
      notify('Aucune sauvegarde pour l\'instant : la première est faite aujourd\'hui.');
      return;
    }
    final pick = await showDialog<GameBackup>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Revenir à une sauvegarde'),
        children: [
          for (final b in list)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, b),
              child: ListTile(
                leading: Icon(b.file.path.contains('export') ? Icons.file_present : Icons.history),
                title: Text(_date(b.date)),
                subtitle: Text(b.file.uri.pathSegments.last, style: const TextStyle(fontSize: 12)),
              ),
            ),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    final ok = await confirm(
      context,
      title: 'Revenir au ${_date(pick.date)} ?',
      message:
          'Les points, notes, paris et souvenirs redeviennent ceux de cette sauvegarde, pour vous deux. '
          'L\'historique actuel est gardé à côté du fichier du jeu (« avant-import »).',
      confirmLabel: 'Revenir à cette sauvegarde',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.room.importGame(pick.file);
      notify('Sauvegarde du ${_date(pick.date)} rechargée.');
    } on GameError catch (e) {
      notify(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const dim = TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4);
    if (!widget.room.isHost || widget.room.testMode) {
      return const Text(
        'Votre historique (points, notes, paris, souvenirs) est gardé sur le PC de l\'hôte, avec une copie par jour '
        '(les 7 derniers jours). Export et retour en arrière se font depuis ses réglages, salon ouvert.',
        style: dim,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Une copie datée est faite chaque jour (les 7 derniers jours sont gardés). Si le fichier du jeu est '
          'abîmé, la dernière copie lisible est rechargée toute seule et un message te prévient.',
          style: dim,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Exporter l\'historique'),
              onPressed: _busy ? null : _export,
            ),
            TextButton.icon(
              icon: const Icon(Icons.restore),
              label: const Text('Revenir à une sauvegarde…'),
              onPressed: _busy ? null : _restore,
            ),
          ],
        ),
      ],
    );
  }
}

/// Hôte : journaux envoyés par l'autre appareil (ex. le téléphone ou le PC
/// de l'invitée), à copier sans rien lui demander.
class _ReceivedDiagnostics extends StatelessWidget {
  const _ReceivedDiagnostics({required this.room});
  final RoomController room;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<({String name, File file})>>(
    future: room.receivedDiagnostics(),
    builder: (context, snap) {
      final list = snap.data ?? const [];
      if (list.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: Space.md),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final d in list)
              OutlinedButton.icon(
                icon: const Icon(Icons.phone_android),
                label: Text('Copier le journal de ${d.name}'),
                onPressed: () async {
                  final text = await d.file.readAsString();
                  await Clipboard.setData(ClipboardData(text: text));
                  notify('Journal de ${d.name} copié.');
                },
              ),
          ],
        ),
      );
    },
  );
}

/// Interrupteur de l'onglet YouTube. L'écran principal le suit en direct.
class YoutubeTabSwitch extends StatelessWidget {
  const YoutubeTabSwitch({super.key, required this.settings});
  final Settings settings;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: settings.youtubeTab,
    builder: (context, on, _) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Onglet YouTube'),
      subtitle: Text(
        settings.testMode && defaultTargetPlatform == TargetPlatform.android
            ? 'Pas disponible en mode test sur cet appareil.'
            : 'Pour regarder YouTube seul·e ou avec le salon, avec les filtres d\'uBlock. '
                  'Éteint, rien de YouTube ne démarre.',
      ),
      value: on,
      onChanged: (v) => settings.youtubeTab.value = v,
    ),
  );
}
