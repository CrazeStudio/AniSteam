import 'package:flutter/material.dart';
import '../../core/config/api_config.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _apiController;

  @override
  void initState() {
    super.initState();
    _apiController = TextEditingController(text: widget.library.apiBaseOverride);
  }

  @override
  void dispose() {
    _apiController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.library,
      builder: (_, __) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
          children: [
            _section('API Source'),
            Card(
              child: Column(
                children: AnimeProvider.values
                    .map((p) => RadioListTile<AnimeProvider>(
                          value: p,
                          groupValue: widget.library.provider,
                          activeColor: AppTheme.accent,
                          title: Text(p.label),
                          onChanged: (next) {
                            if (next != null) widget.library.setProvider(next);
                          },
                        ))
                    .toList(),
              ),
            ),
            const SizedBox(height: 18),
            _section('Preferred Language'),
            Card(
              child: Row(
                children: ['sub', 'dub'].map((lang) {
                  final selected = widget.library.preferredLanguage == lang;
                  return Expanded(
                    child: InkWell(
                      onTap: () => widget.library.setPreferredLanguage(lang),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? AppTheme.primary.withValues(alpha: 0.25) : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(lang.toUpperCase(), style: TextStyle(fontWeight: FontWeight.w700, color: selected ? AppTheme.accent : AppTheme.textSecondary)),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 18),
            _section('Default Skip Interval'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  children: [5, 10, 15, 30]
                      .map((sec) => ChoiceChip(
                            label: Text('${sec}s'),
                            selected: widget.library.defaultSkipSeconds == sec,
                            onSelected: (_) => widget.library.setDefaultSkipSeconds(sec),
                          ))
                      .toList(),
                ),
              ),
            ),
            const SizedBox(height: 18),
            _section('API Endpoint'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TextField(controller: _apiController, decoration: InputDecoration(labelText: 'Custom API Base URL (optional)', hintText: ApiConfig.baseUrl)),
                  const SizedBox(height: 10),
                  Row(children: [
                    FilledButton(
                      onPressed: () {
                        widget.library.setApiBaseOverride(_apiController.text);
                        widget.repository.clearCache();
                        widget.serverRepository.clearCache();
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('API endpoint updated and cache cleared.')));
                      },
                      child: const Text('Save'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () {
                        _apiController.clear();
                        widget.library.setApiBaseOverride('');
                        widget.repository.clearCache();
                        widget.serverRepository.clearCache();
                      },
                      child: const Text('Reset Default'),
                    ),
                  ]),
                ]),
              ),
            ),
            const SizedBox(height: 18),
            _section('Playback'),
            Card(
              child: Column(children: [
                SwitchListTile(activeColor: AppTheme.accent, title: const Text('Keep screen awake'), subtitle: const Text('Prevents display sleep during playback'), value: widget.library.keepScreenAwake, onChanged: widget.library.setKeepScreenAwake),
                const Divider(height: 1, color: AppTheme.border),
                SwitchListTile(activeColor: AppTheme.accent, title: const Text('Autoplay next episode'), value: widget.library.autoplayNext, onChanged: widget.library.setAutoplayNext),
              ]),
            ),
            const SizedBox(height: 18),
            _section('Storage'),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.cleaning_services_rounded, color: AppTheme.accent),
                  title: const Text('Clear SWR & server cache'),
                  subtitle: Text('${widget.repository.cacheEntryCount} feed entries cached'),
                  onTap: () async {
                    widget.repository.clearCache();
                    await widget.serverRepository.clearCache();
                    if (!mounted) return;
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('All caches cleared.')));
                  },
                ),
                const Divider(height: 1, color: AppTheme.border),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger),
                  title: const Text('Clear watch history & stats'),
                  onTap: () async {
                    await widget.library.clearHistory();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Watch history cleared.')));
                  },
                ),
              ]),
            ),
            const SizedBox(height: 22),
            const Text(
              'AniSteam 2.0 (Flutter) matches AniSteam-2 API routes and features without hosting or bundling copyrighted media.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 4),
        child: Text(title.toUpperCase(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.0, color: AppTheme.textSecondary)),
      );
}
