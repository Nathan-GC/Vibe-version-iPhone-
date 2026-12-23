import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:playlist_app/features/discovery/presentation/artist_profile_screen.dart';

void main() {
  testWidgets('an artist name reaches the artist page intact, whatever its characters', (tester) async {
    String? received;
    // Même forme de route que `appRouter` (la vraie fiche irait sur le réseau).
    final GoRouter router = GoRouter(routes: [
      GoRoute(path: '/', builder: (context, state) => const SizedBox()),
      GoRoute(
        path: '/discovery/artist/:artistName',
        builder: (context, state) {
          received = state.pathParameters['artistName'];
          return const SizedBox();
        },
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    for (final String name in ['AC/DC', '100%', '?', '#1', 'Beyoncé', 'Simon & Garfunkel', '50% %41']) {
      received = null;
      router.push(ArtistProfileScreen.locationFor(name));
      await tester.pumpAndSettle();

      expect(received, name);
      router.pop();
      await tester.pumpAndSettle();
    }
  });
}
