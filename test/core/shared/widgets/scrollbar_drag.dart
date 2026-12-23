import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/fast_scrollbar.dart';

/// Glisse la poignée toujours visible de la liste jusqu'en bas.
Future<void> dragThumbToBottom(WidgetTester tester) async {
  final RawScrollbar bar = tester.widget(find.byType(RawScrollbar));
  expect((bar.thumbVisibility, bar.interactive), (true, true));
  final Rect list = tester.getRect(find.byType(RawScrollbar));
  await tester.dragFrom(Offset(list.right - 4, list.top + 20), Offset(0, list.height));
  await tester.pumpAndSettle();
}

/// [control] ne passe pas sous la poignée.
void expectClearOfThumb(WidgetTester tester, Finder control) {
  final double right = tester.getRect(find.byType(RawScrollbar)).right;
  expect(right - tester.getRect(control).right, greaterThanOrEqualTo(FastScrollbar.gutter));
}
