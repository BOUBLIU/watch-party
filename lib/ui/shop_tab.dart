import 'package:material_ui/material_ui.dart';

import '../game/config.dart';
import '../game/engine.dart';
import '../room_controller.dart';
import 'theme.dart';

Future<bool> _act(BuildContext context, Future<Object?> Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on GameError catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
}

Future<bool> _confirm(BuildContext context, String title, String text, String ok) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ok)),
        ],
      ),
    ) ==
    true;

/// Boutique : faveurs de l'autre, bons, mes offres, joker solo.
class ShopTab extends StatelessWidget {
  const ShopTab({super.key, required this.room, required this.view});
  final RoomController room;
  final Map<String, dynamic> view;

  @override
  Widget build(BuildContext context) {
    final shop = view['shop'] as Map<String, dynamic>;
    final forSale = (shop['forSale'] as List).cast<Map>();
    final bought = (shop['bought'] as List).cast<Map>().where((v) => v['status'] != 'confirmed').toList();
    final toHonor = (shop['toHonor'] as List).cast<Map>().where((v) => v['status'] != 'confirmed').toList();
    final mine = (shop['mine'] as List).cast<Map>();
    final balance = (view['balance'] as num).toInt();
    Widget title(String t, [Widget? trailing]) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(t, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          ),
          ?trailing,
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // Joker solo (article de l'app).
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF2E1A47), Color(0xFF1C1C1C)]),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Text('🃏', style: TextStyle(fontSize: 34)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Joker solo · tu en as ${shop['jokers']}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    const Text(
                      'Regarder seul un épisode d\'une série sous pacte, sans trahison. Un joker = un épisode, il n\'expire pas.',
                      style: TextStyle(color: AppColors.textDim, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: balance < GameConfig.jokerPrice
                    ? null
                    : () async {
                        if (await _confirm(
                              context,
                              'Acheter un joker ?',
                              '${GameConfig.jokerPrice} points.',
                              'Acheter',
                            ) &&
                            context.mounted) {
                          await _act(context, () => room.game('buyJoker'), done: 'Joker ajouté 🃏');
                        }
                      },
                child: Text('${GameConfig.jokerPrice} pts'),
              ),
            ],
          ),
        ),
        title('À acheter chez ${room.otherPlayerName ?? 'l\'autre'}'),
        if (forSale.isEmpty) const Text('Pas encore d\'offre.', style: TextStyle(color: AppColors.textDim)),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final o in forSale)
              SizedBox(
                width: 260,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o['title'] as String, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      if ((o['description'] as String).isNotEmpty)
                        Text(
                          o['description'] as String,
                          style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        o['stock'] == null ? 'Stock illimité' : 'Plus que ${o['stock']}',
                        style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: o['stock'] == 0 || balance < (o['price'] as num)
                            ? null
                            : () async {
                                if (await _confirm(
                                      context,
                                      'Acheter « ${o['title']} » ?',
                                      '${o['price']} points. ${o['sellerName']} recevra un bon à honorer.',
                                      'Acheter',
                                    ) &&
                                    context.mounted) {
                                  await _act(
                                    context,
                                    () => room.game('buy', {'offerId': o['id']}),
                                    done: 'Bon ajouté à tes bons 🎟️',
                                  );
                                }
                              },
                        child: Text('🪙 ${o['price']}'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        title('Mes bons'),
        if (bought.isEmpty) const Text('Aucun bon en cours.', style: TextStyle(color: AppColors.textDim)),
        for (final v in bought) _VoucherTile(room: room, voucher: v, asBuyer: true),
        title('À honorer'),
        if (toHonor.isEmpty) const Text('Rien à honorer pour l\'instant.', style: TextStyle(color: AppColors.textDim)),
        for (final v in toHonor) _VoucherTile(room: room, voucher: v, asBuyer: false),
        title(
          'Mes offres',
          TextButton.icon(
            onPressed: () => _editOffer(context, room, null),
            icon: const Icon(Icons.add),
            label: const Text('Nouvelle offre'),
          ),
        ),
        for (final o in mine)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(o['title'] as String, style: TextStyle(color: o['active'] == true ? null : AppColors.textDim)),
            subtitle: Text(
              '🪙 ${o['price']} · ${o['stock'] == null ? 'illimité' : 'stock ${o['stock']}'}${o['active'] == true ? '' : ' · inactive'}',
            ),
            trailing: IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _editOffer(context, room, o)),
          ),
      ],
    );
  }
}

class _VoucherTile extends StatelessWidget {
  const _VoucherTile({required this.room, required this.voucher, required this.asBuyer});
  final RoomController room;
  final Map voucher;
  final bool asBuyer;

  @override
  Widget build(BuildContext context) {
    final v = voucher;
    final pending = v['status'] == 'pending';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Text('🎟️', style: TextStyle(fontSize: 26)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(v['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    if (v['late'] == true)
                      Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade900,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text('En retard', style: TextStyle(fontSize: 11)),
                      ),
                  ],
                ),
                Text(
                  pending
                      ? (asBuyer ? 'À honorer par ${v['sellerName']}' : 'Acheté par ${v['buyerName']} · à honorer')
                      : (asBuyer
                            ? 'Honoré ! Confirme pour le ranger dans vos souvenirs'
                            : 'Honoré · en attente de confirmation'),
                  style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
              ],
            ),
          ),
          if (asBuyer && pending)
            TextButton(
              onPressed: v['canRemind'] == true
                  ? () => _act(context, () => room.game('remind', {'voucherId': v['id']}), done: 'Relance envoyée')
                  : null,
              child: const Text('Je réclame mon bon'),
            ),
          if (asBuyer && v['status'] == 'honored')
            FilledButton(
              onPressed: () => _act(
                context,
                () => room.game('confirm', {'voucherId': v['id']}),
                done: 'Rangé dans vos souvenirs 💝',
              ),
              child: const Text('Confirmer'),
            ),
          if (!asBuyer && pending)
            FilledButton(
              onPressed: () => _act(context, () => room.game('honor', {'voucherId': v['id']})),
              child: const Text('Honoré'),
            ),
        ],
      ),
    );
  }
}

Future<void> _editOffer(BuildContext context, RoomController room, Map? offer) async {
  final title = TextEditingController(text: offer?['title'] as String? ?? '');
  final desc = TextEditingController(text: offer?['description'] as String? ?? '');
  final price = TextEditingController(text: '${offer?['price'] ?? 50}');
  final stock = TextEditingController(text: offer?['stock'] == null ? '' : '${offer!['stock']}');
  var active = offer?['active'] != false;
  await showDialog<void>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, setState) => AlertDialog(
        title: Text(offer == null ? 'Nouvelle offre' : 'Modifier l\'offre'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                decoration: const InputDecoration(labelText: 'Titre', hintText: 'Un massage'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: desc,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Description courte'),
              ),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Prix en points',
                  helperText: 'Entre ${GameConfig.minOfferPrice} et ${GameConfig.maxOfferPrice}',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: stock,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Stock', helperText: 'Vide = illimité'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('En vente'),
                value: active,
                onChanged: (v) => setState(() => active = v),
              ),
            ],
          ),
        ),
        actions: [
          if (offer != null)
            TextButton(
              onPressed: () async {
                if (await _act(d, () => room.game('offerDelete', {'offerId': offer['id']})) && d.mounted) {
                  Navigator.pop(d);
                }
              },
              child: const Text('Supprimer'),
            ),
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              final data = {
                if (offer != null) 'offerId': offer['id'],
                'title': title.text.trim(),
                'description': desc.text.trim(),
                'price': int.tryParse(price.text.trim()) ?? 0,
                'stock': int.tryParse(stock.text.trim()),
                'active': active,
              };
              if (await _act(d, () => room.game(offer == null ? 'offerCreate' : 'offerUpdate', data)) && d.mounted) {
                Navigator.pop(d);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    ),
  );
}
