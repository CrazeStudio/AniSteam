import 'package:anisteam/core/repo/library_store.dart';
import 'package:anisteam/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('AniSteamApp renders navigation shell', (tester) async {
    final library = LibraryStore();
    await tester.pumpWidget(AniSteamApp(library: library));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Browse'), findsOneWidget);
    expect(find.text('My List'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });
}
