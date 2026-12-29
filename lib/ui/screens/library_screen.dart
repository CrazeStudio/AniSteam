import 'package:flutter/material.dart';
import '../../core/config/api_config.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import 'details_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  WatchStatus? _filterStatus;

  String _formatHours(int seconds) {
    final hours = seconds ~/ 3600;
    final mins = (seconds % 3600) ~/ 60;
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.library,
      builder: (_, __) {
        final entries = _filterStatus == null
            ? widget.library.watchlistEntries
            : widget.library.entriesByStatus(_filterStatus!);
        final history = widget.library.history;

        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('My List'),
              bottom: const TabBar(
                indicatorColor: AppTheme.accent,
                labelColor: AppTheme.textPrimary,
                unselectedLabelColor: AppTheme.textSecondary,
                tabs: [Tab(text: 'Watchlist'), Tab(text: 'History')],
              ),
            ),
            body: TabBarView(
              children: [
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _stat('Saved', '${widget.library.watchlistEntries.length}'),
                              _stat('Watched', '${history.length}'),
                              _stat('Watch time', _formatHours(widget.library.totalWatchSeconds)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 44,
                      child: ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        scrollDirection: Axis.horizontal,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: const Text('All'),
                              selected: _filterStatus == null,
                              onSelected: (_) => setState(() => _filterStatus = null),
                            ),
                          ),
                          for (final st in WatchStatus.values)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(st.label),
                                selected: _filterStatus == st,
                                onSelected: (_) => setState(() => _filterStatus = st),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: entries.isEmpty
                          ? const Center(child: Text('No titles in this list yet.', style: TextStyle(color: AppTheme.textSecondary)))
                          : GridView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 110),
                              itemCount: entries.length,
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: 0.66, crossAxisSpacing: 12, mainAxisSpacing: 14),
                              itemBuilder: (_, i) {
                                final e = entries[i];
                                return AnimeCard(
                                  item: e.anime,
                                  episodeBadge: e.status.label,
                                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                    builder: (_) => DetailsScreen(initialItem: e.anime, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
                                  )),
                                );
                              },
                            ),
                    ),
                  ],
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
                              builder: (_) => DetailsScreen(initialItem: p.anime, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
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

  Widget _stat(String label, String value) => Column(children: [
        Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.accent)),
        Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
      ]);
}
