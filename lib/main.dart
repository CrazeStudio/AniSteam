import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/api.dart';
import 'screens/details_screen.dart';
import 'screens/tabs.dart';
import 'ui/motion.dart';
import 'ui/tokens.dart';
import 'ui/widgets.dart';

void main() => runApp(const AniSteamApp());

class AniSteamApp extends StatelessWidget {
  const AniSteamApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'AniSteam',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: bg,
          colorScheme: ColorScheme.fromSeed(
            seedColor: lime,
            brightness: Brightness.dark,
            surface: surface,
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            centerTitle: false,
          ),
          cardTheme: CardThemeData(
            color: surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(cardRadius),
              side: const BorderSide(color: hairline),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: surfaceHigh,
            hintStyle: const TextStyle(color: muted, fontSize: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: const BorderSide(color: hairline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide(color: lime.withValues(alpha: 0.7), width: 1.5),
            ),
          ),
        ),
        home: const AppShell(),
      );
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _historyKey = 'anisteam_watch_history_v1';
  int _tab = 0;
  String _sourceMode = 'COMBINED';
  List<Anime> _history = const [];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _restoreState();
  }

  Future<void> _restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawHistory = prefs.getString(_historyKey);
      final rawMode = prefs.getString('anisteam_source_mode');
      final decoded = rawHistory == null
          ? <Anime>[]
          : (jsonDecode(rawHistory) as List)
              .whereType<Map>()
              .map((item) => Anime.fromJson(Map<String, dynamic>.from(item)))
              .where((item) => item.url.startsWith('http'))
              .toList();
      if (!mounted) return;
      setState(() {
        _history = decoded;
        if (rawMode == 'COMBINED' || rawMode == 'ANIMESALT' || rawMode == 'HIANIME') {
          _sourceMode = rawMode!;
        }
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => _ready = true);
    }
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_historyKey, jsonEncode(_history.map((item) => item.toJson()).toList()));
    } catch (_) {}
  }

  void _recordWatch(Anime anime) {
    setState(() {
      _history = [anime, ..._history.where((item) => item.url != anime.url)].take(100).toList();
    });
    _saveHistory();
  }

  void _removeHistory(Anime anime) {
    setState(() => _history = _history.where((item) => item.url != anime.url).toList());
    _saveHistory();
  }

  void _clearHistory() {
    setState(() => _history = const []);
    _saveHistory();
  }

  Future<void> _setSourceMode(String mode) async {
    setState(() => _sourceMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('anisteam_source_mode', mode);
    } catch (_) {}
  }

  void _openAnime(Anime anime, String heroTag) {
    Navigator.of(context).push(
      smoothRoute(DetailsScreen(
        anime: anime,
        heroTag: heroTag,
        onWatch: _recordWatch,
      )),
    );
  }

  void _openHistoryAnime(Anime anime) {
    _openAnime(anime, 'history:${anime.url}');
  }

  void _recordWatchAndOpen(Anime anime) {
    _recordWatch(anime);
    _openAnime(anime, 'continue:${anime.url}');
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        body: Center(child: LogoLoader(size: 46)),
      );
    }

    final pages = <Widget>[
      HomeTab(
        sourceMode: _sourceMode,
        history: _history,
        onOpen: _openAnime,
        onContinue: _recordWatchAndOpen,
      ),
      SearchTab(sourceMode: _sourceMode, onOpen: _openAnime),
      HistoryTab(
        items: _history,
        onClear: _clearHistory,
        onOpen: _openHistoryAnime,
        onRemove: _removeHistory,
        onRestore: (item, index) => _recordWatch(item),
        onExplore: () => setState(() => _tab = 0),
      ),
      SettingsTab(sourceMode: _sourceMode, onMode: _setSourceMode),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 800;
        return Scaffold(
          extendBody: !desktop,
          body: Row(
            children: [
              if (desktop) ...[
                NavigationRail(
                  backgroundColor: bg,
                  selectedIndex: _tab,
                  onDestinationSelected: (index) => setState(() => _tab = index),
                  labelType: NavigationRailLabelType.all,
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: Text('Home'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.search_rounded),
                      selectedIcon: Icon(Icons.search_rounded),
                      label: Text('Search'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.history_rounded),
                      selectedIcon: Icon(Icons.history_rounded),
                      label: Text('History'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.tune_rounded),
                      selectedIcon: Icon(Icons.tune_rounded),
                      label: Text('Settings'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1, color: hairline),
              ],
              Expanded(child: IndexedStack(index: _tab, children: pages)),
            ],
          ),
          bottomNavigationBar: desktop
              ? null
              : FloatingNavBar(
                  index: _tab,
                  onChanged: (index) => setState(() => _tab = index),
                  items: const [
                    NavItem(
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home_rounded,
                      label: 'Home',
                    ),
                    NavItem(
                      icon: Icons.search_rounded,
                      selectedIcon: Icons.search_rounded,
                      label: 'Search',
                    ),
                    NavItem(
                      icon: Icons.history_rounded,
                      selectedIcon: Icons.history_rounded,
                      label: 'History',
                    ),
                    NavItem(
                      icon: Icons.tune_rounded,
                      selectedIcon: Icons.tune_rounded,
                      label: 'Settings',
                    ),
                  ],
                ),
        );
      },
    );
  }
}
