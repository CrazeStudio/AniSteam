import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import 'details_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  int _generation = 0;
  bool _loading = false;
  String? _error;
  List<AnimeItem> _results = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _runSearch(value));
  }

  Future<void> _runSearch(String raw) async {
    final query = raw.trim();
    final gen = ++_generation;
    if (query.isEmpty) {
      setState(() { _results = const []; _loading = false; _error = null; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final res = await widget.repository.search(provider: widget.library.provider, query: query);
      if (!mounted || gen != _generation) return;
      widget.library.addRecentSearch(query);
      setState(() { _results = res.items; _loading = false; });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final recents = widget.library.recentSearches;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onQueryChanged,
          onSubmitted: _runSearch,
          decoration: InputDecoration(
            hintText: 'Search anime on ${widget.library.provider.label}...',
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            suffixIcon: _controller.text.isNotEmpty
                ? IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: () { _controller.clear(); _runSearch(''); })
                : null,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: AppTheme.danger)))
              : _controller.text.trim().isEmpty
                  ? _buildRecents(recents)
                  : _results.isEmpty
                      ? const Center(child: Text('No matching titles found.', style: TextStyle(color: AppTheme.textSecondary)))
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          itemCount: _results.length,
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: 0.66, crossAxisSpacing: 12, mainAxisSpacing: 14),
                          itemBuilder: (_, i) {
                            final item = _results[i];
                            return AnimeCard(
                              item: item,
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => DetailsScreen(initialItem: item, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
                              )),
                            );
                          },
                        ),
    );
  }

  Widget _buildRecents(List<String> recents) {
    if (recents.isEmpty) return const Center(child: Text('Type a title to search.', style: TextStyle(color: AppTheme.textSecondary)));
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Text('Recent Searches', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const Spacer(),
            TextButton(onPressed: widget.library.clearRecentSearches, child: const Text('Clear')),
          ]),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: recents.map((q) => ActionChip(label: Text(q), onPressed: () { _controller.text = q; _runSearch(q); })).toList(),
          ),
        ],
      ),
    );
  }
}
