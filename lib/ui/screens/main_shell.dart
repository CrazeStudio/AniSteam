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

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
      BrowseScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
      LibraryScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
      SettingsScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
    ];
    return Scaffold(
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(
          height: 64,
          decoration: BoxDecoration(color: AppTheme.surface.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(22), border: Border.all(color: AppTheme.border, width: 0.9)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navItem(0, Icons.home_rounded, Icons.home_outlined, 'Home'),
              _navItem(1, Icons.explore_rounded, Icons.explore_outlined, 'Browse'),
              _navItem(2, Icons.bookmarks_rounded, Icons.bookmarks_outlined, 'Library'),
              _navItem(3, Icons.settings_rounded, Icons.settings_outlined, 'Settings'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(int i, IconData activeIcon, IconData icon, String label) {
    final active = _index == i;
    return InkWell(
      onTap: () => setState(() => _index = i),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(active ? activeIcon : icon, color: active ? AppTheme.accent : AppTheme.textSecondary, size: 22),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? AppTheme.textPrimary : AppTheme.textSecondary)),
          ],
        ),
      ),
    );
  }
}
