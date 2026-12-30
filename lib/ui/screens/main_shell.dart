import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import 'browse_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'settings_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  final Set<int> _visitedTabs = {0};

  void _selectTab(int index) {
    if (index < 0 || index > 3) return;
    setState(() {
      _index = index;
      _visitedTabs.add(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        repository: widget.repository,
        serverRepository: widget.serverRepository,
        library: widget.library,
        onSeeAll: () => _selectTab(1),
      ),
      BrowseScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
      LibraryScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
      SettingsScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
    ];
    // IndexedStack preserves visited tab state without eagerly starting every
    // screen's network requests at application startup.
    final visiblePages = List<Widget>.generate(
      pages.length,
      (index) => _visitedTabs.contains(index) ? pages[index] : const SizedBox.shrink(),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 600) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  backgroundColor: AppTheme.surface,
                  selectedIndex: _index,
                  onDestinationSelected: _selectTab,
                  labelType: NavigationRailLabelType.all,
                  indicatorColor: AppTheme.primary.withValues(alpha: 0.22),
                  destinations: const [
                    NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded, color: AppTheme.primary), label: Text('Home')),
                    NavigationRailDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore_rounded, color: AppTheme.primary), label: Text('Browse')),
                    NavigationRailDestination(icon: Icon(Icons.bookmarks_outlined), selectedIcon: Icon(Icons.bookmarks_rounded, color: AppTheme.primary), label: Text('My List')),
                    NavigationRailDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune_rounded, color: AppTheme.primary), label: Text('Settings')),
                  ],
                ),
                const VerticalDivider(width: 1, color: AppTheme.border),
                Expanded(child: IndexedStack(index: _index, children: visiblePages)),
              ],
            ),
          );
        }

        return Scaffold(
          extendBody: true,
          body: IndexedStack(index: _index, children: visiblePages),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  height: 66,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceGlass,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _dockItem(0, Icons.home_rounded, Icons.home_outlined, 'Home'),
                      _dockItem(1, Icons.explore_rounded, Icons.explore_outlined, 'Browse'),
                      _dockItem(2, Icons.bookmarks_rounded, Icons.bookmarks_outlined, 'My List'),
                      _dockItem(3, Icons.tune_rounded, Icons.tune_outlined, 'Settings'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _dockItem(int i, IconData activeIcon, IconData icon, String label) {
    final active = _index == i;
    return InkWell(
      onTap: () => _selectTab(i),
      borderRadius: BorderRadius.circular(18),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.symmetric(horizontal: active ? 16 : 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? AppTheme.primary.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              active ? activeIcon : icon,
              color: active ? AppTheme.primary : AppTheme.textSecondary,
              size: 22,
            ),
            if (active) ...[
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
