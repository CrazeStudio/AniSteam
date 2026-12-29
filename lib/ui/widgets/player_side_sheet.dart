import 'package:flutter/material.dart';
import '../../core/models/anime_models.dart';
import '../theme/app_theme.dart';

class PlayerSideSheet extends StatefulWidget {
  const PlayerSideSheet({
    super.key,
    required this.episodes,
    required this.currentEpisodeIndex,
    required this.servers,
    required this.selectedServer,
    required this.sources,
    required this.selectedSource,
    required this.onEpisodeSelected,
    required this.onServerSelected,
    required this.onSourceSelected,
    required this.onClose,
  });

  final List<EpisodeItem> episodes;
  final int currentEpisodeIndex;
  final List<ServerEntry> servers;
  final ServerEntry? selectedServer;
  final List<PlaybackSource> sources;
  final PlaybackSource? selectedSource;
  final ValueChanged<int> onEpisodeSelected;
  final ValueChanged<ServerEntry> onServerSelected;
  final ValueChanged<PlaybackSource> onSourceSelected;
  final VoidCallback onClose;

  @override
  State<PlayerSideSheet> createState() => _PlayerSideSheetState();
}

class _PlayerSideSheetState extends State<PlayerSideSheet> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 310,
      decoration: BoxDecoration(color: AppTheme.bg.withValues(alpha: 0.94), border: const Border(left: BorderSide(color: AppTheme.border))),
      child: SafeArea(
        left: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
              child: Row(
                children: [
                  _tabChip(0, 'Episodes'),
                  const SizedBox(width: 6),
                  _tabChip(1, 'Servers'),
                  const SizedBox(width: 6),
                  _tabChip(2, 'Quality'),
                  const Spacer(),
                  IconButton(icon: const Icon(Icons.close_rounded, color: AppTheme.textPrimary), onPressed: widget.onClose),
                ],
              ),
            ),
            const Divider(height: 1, color: AppTheme.border),
            Expanded(child: switch (_tab) { 0 => _buildEpisodes(), 1 => _buildServers(), _ => _buildQualities() }),
          ],
        ),
      ),
    );
  }

  Widget _tabChip(int index, String label) {
    final active = _tab == index;
    return InkWell(
      onTap: () => setState(() => _tab = index),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: active ? AppTheme.primary : AppTheme.surfaceHigh, borderRadius: BorderRadius.circular(999)),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: active ? Colors.white : AppTheme.textSecondary)),
      ),
    );
  }

  Widget _buildEpisodes() {
    if (widget.episodes.isEmpty) return const Center(child: Text('No episodes', style: TextStyle(color: AppTheme.textSecondary)));
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: widget.episodes.length,
      itemBuilder: (_, index) {
        final ep = widget.episodes[index];
        final active = index == widget.currentEpisodeIndex;
        return ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          tileColor: active ? AppTheme.primary.withValues(alpha: 0.22) : null,
          leading: Text('${ep.number}', style: TextStyle(fontWeight: FontWeight.w700, color: active ? AppTheme.accent : AppTheme.textSecondary)),
          title: Text(ep.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: AppTheme.textPrimary)),
          onTap: () => widget.onEpisodeSelected(index),
        );
      },
    );
  }

  Widget _buildServers() {
    if (widget.servers.isEmpty) return const Center(child: Text('No servers available', style: TextStyle(color: AppTheme.textSecondary)));
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: widget.servers.length,
      itemBuilder: (_, index) {
        final s = widget.servers[index];
        final active = widget.selectedServer?.id == s.id && widget.selectedServer?.category == s.category;
        return ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          tileColor: active ? AppTheme.primary.withValues(alpha: 0.22) : null,
          title: Text(s.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text(s.category.toUpperCase(), style: const TextStyle(fontSize: 11, color: AppTheme.accent)),
          trailing: active ? const Icon(Icons.check_circle_rounded, color: AppTheme.accent, size: 18) : null,
          onTap: () => widget.onServerSelected(s),
        );
      },
    );
  }

  Widget _buildQualities() {
    if (widget.sources.isEmpty) return const Center(child: Text('Auto quality active', style: TextStyle(color: AppTheme.textSecondary)));
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: widget.sources.length,
      itemBuilder: (_, index) {
        final src = widget.sources[index];
        final active = widget.selectedSource?.url == src.url;
        return ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          tileColor: active ? AppTheme.primary.withValues(alpha: 0.22) : null,
          title: Text(src.quality, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text(src.format.name.toUpperCase(), style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
          trailing: active ? const Icon(Icons.check_circle_rounded, color: AppTheme.accent, size: 18) : null,
          onTap: () => widget.onSourceSelected(src),
        );
      },
    );
  }
}
