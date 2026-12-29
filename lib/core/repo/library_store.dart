import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../models/anime_models.dart';

class LibraryStore extends ChangeNotifier {
  static const _kWatchlist = 'anisteam_watchlist_v2';
  static const _kProgress = 'anisteam_progress_v2';
  static const _kRecentSearches = 'anisteam_recent_searches_v2';
  static const _kProvider = 'anisteam_provider_v2';
  static const _kApiBase = 'anisteam_api_base_v2';
  static const _kKeepScreenAwake = 'anisteam_keep_awake_v2';
  static const _kAutoplayNext = 'anisteam_autoplay_next_v2';

  SharedPreferences? _prefs;
  List<AnimeItem> _watchlist = const [];
  List<WatchProgress> _history = const [];
  List<String> _recentSearches = const [];
  AnimeProvider _provider = AnimeProvider.hianime;
  String _apiBaseOverride = '';
  bool _keepScreenAwake = true;
  bool _autoplayNext = true;

  List<AnimeItem> get watchlist => List.unmodifiable(_watchlist);
  List<WatchProgress> get history => List.unmodifiable(_history);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);
  AnimeProvider get provider => _provider;
  String get apiBaseOverride => _apiBaseOverride;
  bool get keepScreenAwake => _keepScreenAwake;
  bool get autoplayNext => _autoplayNext;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _provider = AnimeProvider.fromId(_prefs?.getString(_kProvider));
    _apiBaseOverride = _prefs?.getString(_kApiBase) ?? '';
    if (_apiBaseOverride.isNotEmpty) ApiConfig.setRuntimeBaseUrl(_apiBaseOverride);
    _keepScreenAwake = _prefs?.getBool(_kKeepScreenAwake) ?? true;
    _autoplayNext = _prefs?.getBool(_kAutoplayNext) ?? true;
    _watchlist = _decodeList(_prefs?.getString(_kWatchlist), (m) => AnimeItem.fromJson(m));
    _history = _decodeList(_prefs?.getString(_kProgress), (m) => WatchProgress.fromJson(m))
      ..sort((a, b) => b.updatedAtMillis.compareTo(a.updatedAtMillis));
    _recentSearches = _prefs?.getStringList(_kRecentSearches) ?? const [];
    notifyListeners();
  }

  bool isSaved(String animeId) => _watchlist.any((item) => item.id == animeId);

  Future<void> toggleWatchlist(AnimeItem item) async {
    final next = List<AnimeItem>.from(_watchlist);
    final idx = next.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      next.removeAt(idx);
    } else {
      next.insert(0, item);
    }
    _watchlist = next;
    await _prefs?.setString(_kWatchlist, jsonEncode(next.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  WatchProgress? progressFor(String animeId) {
    for (final p in _history) {
      if (p.anime.id == animeId) return p;
    }
    return null;
  }

  Future<void> saveProgress(WatchProgress entry) async {
    final next = List<WatchProgress>.from(_history)
      ..removeWhere((p) => p.anime.id == entry.anime.id)
      ..insert(0, entry);
    if (next.length > 60) next.removeRange(60, next.length);
    _history = next;
    await _prefs?.setString(_kProgress, jsonEncode(next.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> removeHistory(String animeId) async {
    final next = List<WatchProgress>.from(_history)..removeWhere((p) => p.anime.id == animeId);
    _history = next;
    await _prefs?.setString(_kProgress, jsonEncode(next.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> clearHistory() async {
    _history = const [];
    await _prefs?.remove(_kProgress);
    notifyListeners();
  }

  Future<void> addRecentSearch(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    final next = List<String>.from(_recentSearches)
      ..removeWhere((e) => e.toLowerCase() == clean.toLowerCase())
      ..insert(0, clean);
    if (next.length > 10) next.removeRange(10, next.length);
    _recentSearches = next;
    await _prefs?.setStringList(_kRecentSearches, next);
    notifyListeners();
  }

  Future<void> clearRecentSearches() async {
    _recentSearches = const [];
    await _prefs?.remove(_kRecentSearches);
    notifyListeners();
  }

  Future<void> setProvider(AnimeProvider next) async {
    if (_provider == next) return;
    _provider = next;
    await _prefs?.setString(_kProvider, next.id);
    notifyListeners();
  }

  Future<void> setApiBaseOverride(String value) async {
    final clean = value.trim();
    _apiBaseOverride = clean;
    ApiConfig.setRuntimeBaseUrl(clean.isEmpty ? null : clean);
    await _prefs?.setString(_kApiBase, clean);
    notifyListeners();
  }

  Future<void> setKeepScreenAwake(bool value) async {
    _keepScreenAwake = value;
    await _prefs?.setBool(_kKeepScreenAwake, value);
    notifyListeners();
  }

  Future<void> setAutoplayNext(bool value) async {
    _autoplayNext = value;
    await _prefs?.setBool(_kAutoplayNext, value);
    notifyListeners();
  }

  List<T> _decodeList<T>(String? raw, T Function(Map<String, dynamic>) builder) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.whereType<Map>().map((m) => builder(Map<String, dynamic>.from(m))).toList();
    } catch (_) {
      return const [];
    }
  }
}
