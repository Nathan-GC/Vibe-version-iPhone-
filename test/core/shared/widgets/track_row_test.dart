import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

import 'track_fixture.dart';

const String _long = 'Un titre interminable qui ne tient sur aucun téléphone, même couché, version remasterisée';

void main() {
  Future<void> pump(WidgetTester tester, Widget row, {double scale = 1, double width = 360}) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: row))),
        ),
      ),
    ));
  }

  TextStyle styleOf(WidgetTester tester, String text) => tester.widget<Text>(find.text(text)).style!;

  test('subtitle joins artists with commas and omits an empty album', () {
    expect(trackSubtitle(['Daft Punk', 'Pharrell'], 'RAM'), 'Daft Punk, Pharrell · RAM');
    expect(trackSubtitle(['Daft Punk'], ''), 'Daft Punk');
    expect(trackSubtitle(const [], 'RAM'), 'RAM');
  });

  testWidgets('TrackRow.track shows title, artists, album and the album cover', (tester) async {
    final Track track = fakeTrack(title: 'Halo', artists: ['Beyoncé'], album: 'Sasha', cover: '/x.jpg');
    await pump(tester, TrackRow.track(track));
    expect(find.text('Halo'), findsOneWidget);
    expect(find.text('Beyoncé · Sasha'), findsOneWidget);
    final TrackCover cover = tester.widget<TrackCover>(find.byType(TrackCover));
    expect(cover.path, '/x.jpg');
    expect(cover.size, 48);
  });

  testWidgets('is exactly 64 dp high at 100 % text scale', (tester) async {
    late double extent;
    await pump(tester, Builder(builder: (context) {
      extent = TrackRow.extentOf(context);
      return const TrackRow(title: 'a', subtitle: 'b', cover: TrackCover(path: ''));
    }));
    expect(extent, 64);
    expect(tester.getSize(find.byType(TrackRow)).height, 64);
  });

  for (final double scale in [1, 1.3, 2, 3]) {
    testWidgets('keeps exactly extentOf without overflow at ${scale}x with long texts and controls', (tester) async {
      late double extent;
      await pump(
        tester,
        Builder(builder: (context) {
          extent = TrackRow.extentOf(context);
          return TrackRow(
            title: _long,
            subtitle: _long,
            note: 'Déjà associé à un autre titre',
            cover: const TrackCover(path: ''),
            leading: Checkbox(value: false, onChanged: (_) {}),
            trailing: const Text('12:34'),
            onTap: () {},
          );
        }),
        scale: scale,
        width: 320,
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(TrackRow)).height, extent);
      expect(extent, greaterThanOrEqualTo(64));
      // Les deux lignes tiennent dans la ligne, sans être rognées.
      final Rect row = tester.getRect(find.byType(TrackRow));
      expect(tester.getRect(find.text(_long).first).top, greaterThanOrEqualTo(row.top));
      expect(tester.getRect(find.textContaining('Déjà associé')).bottom, lessThanOrEqualTo(row.bottom));
    });
  }

  testWidgets('reads as one node, controls stay separate and reachable', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    int rowTaps = 0;
    int buttonTaps = 0;
    bool checked = false;
    await pump(
      tester,
      TrackRow(
        title: 'Halo',
        subtitle: 'Beyoncé · Sasha',
        note: 'masqué',
        isCurrent: true,
        cover: const TrackCover(path: ''),
        leading: Checkbox(value: false, semanticLabel: 'Sélectionner', onChanged: (_) => checked = true),
        trailing: IconButton(icon: const Icon(Icons.more_vert), tooltip: 'Options', onPressed: () => buttonTaps++),
        onTap: () => rowTaps++,
      ),
    );
    final Finder row = find.bySemanticsLabel('Halo, Beyoncé · Sasha · masqué, en cours de lecture');
    expect(row, findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Halo')), findsOneWidget);
    final SemanticsData data = tester.getSemantics(row).getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(tester.getSemantics(row).rect.height, greaterThanOrEqualTo(48));
    expect(find.bySemanticsLabel('Sélectionner'), findsOneWidget);
    expect(find.byTooltip('Options'), findsOneWidget);
    expect(tester.getSemantics(find.byType(IconButton)).id, isNot(tester.getSemantics(row).id));

    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.byType(IconButton));
    expect((checked, buttonTaps, rowTaps), (true, 1, 0));
    await tester.tap(find.text('Halo'));
    expect(rowTaps, 1);
    handle.dispose();
  });

  testWidgets('a trailing text is not merged into the row label', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pump(
      tester,
      TrackRow(
          title: 'Halo', subtitle: 'B', cover: const TrackCover(path: ''), trailing: const Text('3:45'), onTap: () {}),
    );
    expect(find.bySemanticsLabel('Halo, B'), findsOneWidget);
    expect(find.bySemanticsLabel('3:45'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('tap, long press and ink on a transparent Material', (tester) async {
    int taps = 0;
    int longs = 0;
    await pump(
      tester,
      TrackRow(
        title: 'a',
        subtitle: 'b',
        cover: const TrackCover(path: ''),
        onTap: () => taps++,
        onLongPress: () => longs++,
      ),
    );
    await tester.tap(find.byType(TrackRow));
    await tester.longPress(find.byType(TrackRow));
    expect((taps, longs), (1, 1));
    final Material material =
        tester.widget(find.descendant(of: find.byType(TrackRow), matching: find.byType(Material)).first);
    expect(material.type, MaterialType.transparency);
    expect(find.descendant(of: find.byType(TrackRow), matching: find.byType(InkWell)), findsOneWidget);
  });

  testWidgets('current title is bold and in the primary color, or in color when given', (tester) async {
    await pump(tester, const TrackRow(title: 'a', subtitle: 'b', cover: TrackCover(path: ''), isCurrent: true));
    final ColorScheme scheme = Theme.of(tester.element(find.byType(TrackRow))).colorScheme;
    expect(styleOf(tester, 'a').color, scheme.primary);
    expect(styleOf(tester, 'a').fontWeight, FontWeight.w600);
    expect(styleOf(tester, 'b').color, scheme.onSurfaceVariant);

    const Color tint = Color(0xFFFF8800);
    await pump(
      tester,
      const TrackRow(title: 'a', subtitle: 'b', cover: TrackCover(path: ''), isCurrent: true, color: tint),
    );
    expect(styleOf(tester, 'a').color, tint);
    expect(styleOf(tester, 'b').color, tint.withValues(alpha: 0.75));
  });

  testWidgets('dimmed row is faded, keeps its italic note and stays tappable', (tester) async {
    int taps = 0;
    await pump(
      tester,
      TrackRow(
        title: 'a',
        subtitle: 'b',
        note: 'introuvable',
        dimmed: true,
        cover: const TrackCover(path: ''),
        onTap: () => taps++,
      ),
    );
    final ColorScheme scheme = Theme.of(tester.element(find.byType(TrackRow))).colorScheme;
    expect(styleOf(tester, 'a').color, scheme.onSurface.withValues(alpha: 0.5));
    expect(styleOf(tester, ' · introuvable').fontStyle, FontStyle.italic);
    final Opacity opacity = tester.widget(find.ancestor(of: find.byType(TrackCover), matching: find.byType(Opacity)));
    expect(opacity.opacity, lessThan(1));
    await tester.tap(find.byType(TrackRow));
    expect(taps, 1);
  });

  testWidgets('a long subtitle never pushes the note out', (tester) async {
    await pump(
      tester,
      const TrackRow(title: 'a', subtitle: _long, note: 'introuvable', cover: TrackCover(path: '')),
      width: 320,
    );
    final Rect note = tester.getRect(find.text(' · introuvable'));
    expect(note.right, lessThanOrEqualTo(320));
    expect(note.width, greaterThan(0));
  });

  testWidgets('coverOverlay is drawn over the cover on a dark veil', (tester) async {
    await pump(
      tester,
      const TrackRow(title: 'a', subtitle: 'b', cover: TrackCover(path: ''), coverOverlay: Icon(Icons.equalizer)),
    );
    expect(tester.getCenter(find.byIcon(Icons.equalizer)), tester.getCenter(find.byType(TrackCover)));
    expect(
      find.ancestor(of: find.byIcon(Icons.equalizer), matching: find.byType(ColoredBox)).evaluate().any(
            (e) => (e.widget as ColoredBox).color == Colors.black.withValues(alpha: 0.7),
          ),
      isTrue,
    );
  });

  testWidgets('a number and a checkbox leave the covers aligned', (tester) async {
    await pump(
      tester,
      Column(children: [
        TrackRow(title: 'a', subtitle: 'b', cover: const TrackCover(path: ''), leading: const Text('7')),
        TrackRow(
          title: 'c',
          subtitle: 'd',
          cover: const TrackCover(path: ''),
          leading: Checkbox(value: false, onChanged: (_) {}),
        ),
      ]),
    );
    expect(tester.getTopLeft(find.byType(TrackCover).first).dx, tester.getTopLeft(find.byType(TrackCover).last).dx);
  });
}
