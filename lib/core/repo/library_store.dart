import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../models/anime_models.dart';

/// Persistent local store matching AniSteam-2:
/// - Watchlist with 5 statuses (`Planned`, `Watching`, `Completed`, `On Hold`, `Dropped`)
/// - Continue Watching & Watch History with resume positions
/// - Accumulated local watch time (seconds) & stats
/// - Recent searches, `apiSource`, `preferredLanguage`, `defaultSkipSeconds`
class LibraryStore extends ChangeNotifier {
  static const _kWatchlist = 'anisteam_watchlist_entries_v2';
  static const _kProgress = 'anisteam_progress_v2';
  static const _kRecentSearches = 'anisteam_recent_searches_v2';
  static const _kProvider = 'anisteam_provider_v2';
  static const _kApiBase = 'anisteam_api_base_v2';
  static const _kMovieApiBase = 'anisteam_movie_api_base_v1';
  static const _kPreferredLang = 'anisteam_preferred_lang_v2';
  static const _kSkipSeconds = 'anisteam_skip_seconds_v2';
  static const _kTotalWatchSeconds = 'anisteam_total_watch_seconds_v2';
  static const _kKeepScreenAwake = 'anisteam_keep_awake_v2';
  static const _kAutoplayNext = 'anisteam_autoplay_next_v2';

  SharedPreferences? _prefs;
  List<WatchlistEntry> _watchlistEntries = const [];
  List<WatchProgress> _history = const [];
  List<String> _recentSearches = const [];
  AnimeProvider _provider = AnimeProvider.all;
  String _apiBaseOverride = '';
  String _movieApiBaseOverride = '';
  String _preferredLanguage = 'sub';
  int _defaultSkipSeconds = 10;
  int _totalWatchSeconds = 0;
  bool _keepScreenAwake = true;
  bool _autoplayNext = true;
  bool _initialized = false;

  List<WatchlistEntry> get watchlistEntries => List.unmodifiable(_watchlistEntries);
  List<AnimeItem> get watchlist => _watchlistEntries.map((e) => e.anime).toList(growable: false);
  List<WatchProgress> get history => List.unmodifiable(_history);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);
  AnimeProvider get provider => _provider;
  String get apiBaseOverride => _apiBaseOverride;
  String get movieApiBaseOverride => _movieApiBaseOverride;
  String get preferredLanguage => _preferredLanguage;
  int get defaultSkipSeconds => _defaultSkipSeconds;
  int get totalWatchSeconds => _totalWatchSeconds;
  bool get keepScreenAwake => _keepScreenAwake;
  bool get autoplayNext => _autoplayNext;
  bool get isInitialized => _initialized;

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _provider = AnimeProvider.fromId(_prefs?.getString(_kProvider));
      var savedBase = (_prefs?.getString(_kApiBase) ?? '').trim();
      if (savedBase.toLowerCase().contains('anisteam-api-sooty.vercel.app')) {
        savedBase = '';
        await _prefs?.remove(_kApiBase);
        ApiConfig.setRuntimeBaseUrl(null);
      }
      _apiBaseOverride = savedBase;
      if (_apiBaseOverride.isNotEmpty) {
        ApiConfig.setRuntimeBaseUrl(_apiBaseOverride);
      }
      _movieApiBaseOverride = (_prefs?.getString(_kMovieApiBase) ?? '').trim();
      MovieApiConfig.setRuntimeBaseUrl(
        _movieApiBaseOverride.isEmpty ? null : _movieApiBaseOverride,
      );
      _preferredLanguage = _prefs?.getString(_kPreferredLang) ?? 'sub';
      _defaultSkipSeconds = _prefs?.getInt(_kSkipSeconds) ?? 10;
      _totalWatchSeconds = _prefs?.getInt(_kTotalWatchSeconds) ?? 0;
      _keepScreenAwake = _prefs?.getBool(_kKeepScreenAwake) ?? true;
      _autoplayNext = _prefs?.getBool(_kAutoplayNext) ?? true;
      _watchlistEntries = _decodeList(_prefs?.getString(_kWatchlist), (m) => WatchlistEntry.fromJson(m));
      _history = _decodeList(_prefs?.getString(_kProgress), (m) => WatchProgress.fromJson(m))
        ..sort((a, b) => b.updatedAtMillis.compareTo(a.updatedAtMillis));
      _recentSearches = _prefs?.getStringList(_kRecentSearches) ?? const [];
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  WatchStatus? statusFor(String animeId) {
    for (final e in _watchlistEntries) {
      if (e.anime.id == animeId) return e.status;
    }
    return null;
  }

  bool isSaved(String animeId) => statusFor(animeId) != null;

  List<WatchlistEntry> entriesByStatus(WatchStatus status) =>
      _watchlistEntries.where((e) => e.status == status).toList(growable: false);

  Future<void> setWatchStatus(AnimeItem item, WatchStatus status) async {
    final next = List<WatchlistEntry>.from(_watchlistEntries)
      ..removeWhere((e) => e.anime.id == item.id)
      ..insert(0, WatchlistEntry(anime: item, status: status, updatedAtMillis: DateTime.now().millisecondsSinceEpoch));
    _watchlistEntries = next;
    await _prefs?.setString(_kWatchlist, jsonEncode(next.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> removeFromWatchlist(String animeId) async {
    final next = List<WatchlistEntry>.from(_watchlistEntries)..removeWhere((e) => e.anime.id == animeId);
    _watchlistEntries = next;
    await _prefs?.setString(_kWatchlist, jsonEncode(next.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> toggleWatchlist(AnimeItem item) async {
    if (isSaved(item.id)) {
      await removeFromWatchlist(item.id);
    } else {
      await setWatchStatus(item, WatchStatus.planned);
    }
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

  Future<void> addWatchSeconds(int seconds) async {
    if (seconds <= 0) return;
    _totalWatchSeconds += seconds;
    await _prefs?.setInt(_kTotalWatchSeconds, _totalWatchSeconds);
    notifyListeners();
  }

  Future<void> clearHistory() async {
    _history = const [];
    _totalWatchSeconds = 0;
    await _prefs?.remove(_kProgress);
    await _prefs?.remove(_kTotalWatchSeconds);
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

  Future<void> setPreferredLanguage(String lang) async {
    _preferredLanguage = lang;
    await _prefs?.setString(_kPreferredLang, lang);
    notifyListeners();
  }

  Future<void> setDefaultSkipSeconds(int seconds) async {
    _defaultSkipSeconds = seconds;
    await _prefs?.setInt(_kSkipSeconds, seconds);
    notifyListeners();
  }

  Future<void> setApiBaseOverride(String value) async {
    final clean = value.trim();
    _apiBaseOverride = clean;
    ApiConfig.setRuntimeBaseUrl(clean.isEmpty ? null : clean);
    await _prefs?.setString(_kApiBase, clean);
    notifyListeners();
  }

  Future<void> setMovieApiBaseOverride(String value) async {
    final clean = value.trim();
    _movieApiBaseOverride = clean;
    MovieApiConfig.setRuntimeBaseUrl(clean.isEmpty ? null : clean);
    await _prefs?.setString(_kMovieApiBase, clean);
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
