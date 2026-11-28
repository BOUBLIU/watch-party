import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../room_controller.dart';
import 'catalog_tab.dart';
import 'player_page.dart';
import 'room_tab.dart';
import 'settings_tab.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.room});

  final RoomController room;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    if (widget.room.settings.addons.isEmpty) _tab = 2;
    // Quand quelqu'un lance un film dans le salon, on ouvre le lecteur.
    _sub = widget.room.mediaLoaded.listen((_) => openPlayer(widget.room));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 800;
        final pages = [RoomTab(room: room), CatalogTab(room: room), SettingsTab(room: room)];
        const destinations = [
          (Icons.groups_outlined, Icons.groups, 'Salon'),
          (Icons.movie_outlined, Icons.movie, 'Catalogue'),
          (Icons.settings_outlined, Icons.settings, 'Réglages'),
        ];
        final body = IndexedStack(index: _tab, children: pages);
        final banner = room.current != null
            ? MaterialBanner(
                leading: const Icon(Icons.play_circle),
                content: Text(room.current!.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                actions: [TextButton(onPressed: () => openPlayer(room), child: const Text('Ouvrir le lecteur'))],
              )
            : null;
        final content = Column(
          children: [
            ?banner,
            Expanded(child: body),
          ],
        );
        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  labelType: NavigationRailLabelType.all,
                  leading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Icon(Icons.local_movies, size: 36),
                  ),
                  destinations: [
                    for (final d in destinations)
                      NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            ),
          );
        }
        return Scaffold(
          body: SafeArea(child: content),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              for (final d in destinations)
                NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
            ],
          ),
        );
      },
    );
  }
}

bool _playerOpen = false;

/// Ouvre l'écran du lecteur (une seule fois à la fois).
void openPlayer(RoomController room) {
  if (_playerOpen) return;
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  _playerOpen = true;
  nav.push(MaterialPageRoute(builder: (_) => PlayerPage(room: room))).whenComplete(() => _playerOpen = false);
}
