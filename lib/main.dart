import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'core/repo/anisteam_repository.dart';
import 'core/repo/library_store.dart';
import 'core/repo/server_repository.dart';
import 'ui/screens/main_shell.dart';
import 'ui/theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    return true;
  };

  final library = LibraryStore();
  runApp(AniSteamApp(library: library));

  // Hydrate persisted state asynchronously so startup never hangs on the splash screen.
  unawaited(library.init().catchError((_) {}));
}

class AniSteamApp extends StatefulWidget {
  const AniSteamApp({super.key, required this.library});
  final LibraryStore library;

  @override
  State<AniSteamApp> createState() => _AniSteamAppState();
}

class _AniSteamAppState extends State<AniSteamApp> {
  late final AniSteamRepository _repository;
  late final ServerRepository _serverRepository;

  @override
  void initState() {
    super.initState();
    _repository = AniSteamRepository();
    _serverRepository = ServerRepository();
  }

  @override
  void dispose() {
    _repository.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Anisteam',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: MainShell(
        repository: _repository,
        serverRepository: _serverRepository,
        library: widget.library,
      ),
    );
  }
}
