import 'package:flutter/material.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import 'details_screen.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: library,
      builder: (_, __) {
        final saved = library.watchlist;
        final history = library.history;
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Library'),
              bottom: const TabBar(
                indicatorColor: AppTheme.accent,
                labelColor: AppTheme.textPrimary,
                unselectedLabelColor: AppTheme.textSecondary,
                tabs: [Tab(text: 'Saved'), Tab(text: 'History')],
              ),
            ),
            body: TabBarView(
              children: [
                saved.isEmpty
                    ? const Center(child: Text('Your watchlist is empty.', style: TextStyle(color: AppTheme.textSecondary)))
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
                        itemCount: saved.length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: 0.66, crossAxisSpacing: 12, mainAxisSpacing: 14),
                        itemBuilder: (_, i) {
                          final item = saved[i];
                          return AnimeCard(
                            item: item,
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => DetailsScreen(initialItem: item, repository: repository, serverRepository: serverRepository, library: library),
                            )),
                          );
                        },
                      ),
                history.isEmpty
                    ? const Center(child: Text('No watch history yet.', style: TextStyle(color: AppTheme.textSecondary)))
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
                        itemCount: history.length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: 0.66, crossAxisSpacing: 12, mainAxisSpacing: 14),
                        itemBuilder: (_, i) {
                          final p = history[i];
                          return AnimeCard(
                            item: p.anime,
                            episodeBadge: 'EP ${p.episodeNumber}',
                            progressRatio: p.ratio,
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => DetailsScreen(initialItem: p.anime, repository: repository, serverRepository: serverRepository, library: library),
                            )),
                          );
                        },
                      ),
              ],
            ),
          ),
        );
      },
    );
  }
}
