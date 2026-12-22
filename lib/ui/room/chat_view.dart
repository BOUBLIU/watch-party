import 'package:material_ui/material_ui.dart';

import '../../room_controller.dart';

/// Chat du salon, utilisé dans l'onglet Salon et à côté du lecteur.
class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.room, this.compact = false});

  final RoomController room;
  final bool compact;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  int _lastCount = 0;

  static const emojis = ['❤️', '😂', '😮', '😢', '🔥', '👏'];

  @override
  void initState() {
    super.initState();
    widget.room.chatVisible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.room.markChatRead());
  }

  @override
  void dispose() {
    widget.room.chatVisible = false;
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    widget.room.sendChat(_input.text);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        if (room.chat.length != _lastCount) {
          _lastCount = room.chat.length;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            room.markChatRead();
            if (_scroll.hasClients) {
              _scroll.animateTo(
                _scroll.position.maxScrollExtent,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
              );
            }
          });
        }
        return Column(
          children: [
            if (!widget.compact) const ListTile(leading: Icon(Icons.chat_bubble_outline), title: Text('Discussion')),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                itemCount: room.chat.length,
                itemBuilder: (context, i) {
                  final m = room.chat[i];
                  if (m.system) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        m.text,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    );
                  }
                  final mine = m.from == room.myName;
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      constraints: const BoxConstraints(maxWidth: 320),
                      decoration: BoxDecoration(
                        color: mine ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!mine) Text(m.from, style: theme.textTheme.labelSmall),
                          Text(m.text),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 48,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final e in emojis)
                    IconButton(
                      tooltip: 'Envoyer $e',
                      onPressed: () => room.sendReaction(e),
                      icon: Text(e, style: const TextStyle(fontSize: 20)),
                      padding: EdgeInsets.zero,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      decoration: const InputDecoration(hintText: 'Message…', isDense: true),
                      onSubmitted: (_) => _send(),
                      textInputAction: TextInputAction.send,
                    ),
                  ),
                  // Désactivé tant qu'il n'y a rien à envoyer.
                  ListenableBuilder(
                    listenable: _input,
                    builder: (context, _) => IconButton(
                      tooltip: 'Envoyer',
                      onPressed: _input.text.trim().isEmpty ? null : _send,
                      icon: const Icon(Icons.send),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
