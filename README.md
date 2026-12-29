# AniSteam (Flutter Rebuild of AniSteam-2)

A complete Flutter rebuild of **AniSteam-2** focused on smooth 60/120fps performance, clean architecture, and a modern dark cinema UI.

## Features

- **Provider-Backed Discovery (`HiAnime` & `AnimeSalt`)** — Hero featured carousel, Continue Watching shelf, Latest Episodes, Top Anime, and paginated Catalogue feeds.
- **SWR Caching & Request Coalescing** — In-memory Stale-While-Revalidate cache with in-flight request deduplication and generation-token stale-response guards when switching providers or searching.
- **Immersive Details & Episodes** — Collapsing hero `SliverAppBar`, metadata badges, expandable synopsis, searchable episode picker, and watchlist toggle.
- **High-Performance Native Player** — `video_player` HLS/DASH/MP4 playback with protected header validation (CRLF rejection), fullscreen landscape toggle, `wakelock_plus` screen-awake lifecycle management, double-tap seek, and a scrollable side sheet for Episodes, Servers, Quality, and Audio/Sub tracks.
- **Local Library & History** — Persistent Watchlist, Continue Watching progress, and Watch History via `shared_preferences`.
- **Settings** — Default provider selection, runtime API base URL override, cache/history clearing, and playback defaults.

## Configuration

Override the API base URL at build time if needed:

```bash
flutter build apk --release --dart-define=ANISTEAM_API_BASE=https://your-api-instance.example
```

## Running Tests & CI

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Every push and pull request to `main` runs `.github/workflows/flutter-apk.yml` to analyze, test, and build the Android APK artifact.

## Legal & Copyright Notice

AniSteam does not host, store, or bundle any copyrighted media files or streams. It is strictly a client interface for user-configured API endpoints. Users are responsible for complying with applicable copyright laws and terms of service.
