import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';
import '../../services/settings.dart';
import '../common/theme.dart';

/// Premier lancement : prénom + « c'est mon PC (j'accueille) » ou « je rejoins ».
/// Ensuite, plus rien à faire : l'app ouvre / rejoint le salon toute seule.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.room, required this.onDone});

  final RoomController room;
  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late final _name = TextEditingController(text: widget.room.settings.name);
  late DeviceRole? _role = widget.room.settings.role;

  /// Toujours recoller l'invitation : le code du salon a changé avec la mise à jour.
  String? _invite;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Settings get settings => widget.room.settings;

  Future<void> _pasteInvite() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final parsed = RoomController.parseInvitation(data?.text ?? '');
    if (!mounted) return;
    if (parsed == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Copie d\'abord le message d\'invitation reçu, puis réessaie.')));
      return;
    }
    settings.lastHost = parsed.$1;
    settings.lastCode = parsed.$2;
    setState(() => _invite = '${parsed.$1} · ${parsed.$2}');
  }

  void _finish() {
    settings.name = _name.text;
    settings.role = _role;
    settings.onboarded = true;
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final canFinish = _name.text.trim().isNotEmpty && _role != null && (_role != DeviceRole.guest || _invite != null);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  label: 'Choupiflix',
                  child: ExcludeSemantics(
                    child: Image.asset('assets/logo/logo.png', height: 200, filterQuality: FilterQuality.medium),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Regardez vos films ensemble, même à distance.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textDim, fontSize: 16),
                ),
                const SizedBox(height: 36),
                const Text('Comment tu t\'appelles ?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Ton prénom'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 28),
                const Text('Sur cet appareil…', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                _RoleCard(
                  icon: Icons.computer,
                  title: 'J\'accueille la séance',
                  subtitle: 'C\'est le PC qui a l\'addon TorBox. Le salon s\'ouvrira tout seul à chaque lancement.',
                  selected: _role == DeviceRole.host,
                  onTap: () => setState(() => _role = DeviceRole.host),
                ),
                const SizedBox(height: 10),
                _RoleCard(
                  icon: Icons.phone_android,
                  title: 'Je rejoins quelqu\'un',
                  subtitle: 'L\'app se connectera toute seule à son salon dès qu\'il sera ouvert.',
                  selected: _role == DeviceRole.guest,
                  onTap: () => setState(() => _role = DeviceRole.guest),
                ),
                if (_role == DeviceRole.guest) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: _pasteInvite,
                    icon: Icon(
                      _invite == null ? Icons.content_paste : Icons.check_circle,
                      color: _invite == null ? null : AppColors.green,
                    ),
                    label: Text(_invite == null ? 'Coller l\'invitation reçue' : 'Invitation : $_invite'),
                  ),
                ],
                const SizedBox(height: 32),
                // Ce qui manque est dit, plutôt qu'un bouton grisé sans explication.
                if (!canFinish)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _name.text.trim().isEmpty
                          ? 'Écris ton prénom pour continuer.'
                          : _role == null
                          ? 'Choisis ce que fait cet appareil.'
                          : 'Colle l\'invitation reçue pour continuer.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                    ),
                  ),
                FilledButton(onPressed: canFinish ? _finish : null, child: const Text('C\'est parti')),
                TextButton(
                  onPressed: () {
                    settings.name = _name.text;
                    settings.onboarded = true;
                    widget.onDone();
                  },
                  child: const Text('Passer (je regarde seul·e)'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 2),
        ),
        child: Row(
          children: [
            Icon(icon, size: 34),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
                ],
              ),
            ),
            if (selected)
              const Icon(Icons.check_circle)
            else
              const Icon(Icons.radio_button_unchecked, color: AppColors.textDim),
          ],
        ),
      ),
    ),
  );
}
