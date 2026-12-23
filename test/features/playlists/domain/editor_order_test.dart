import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/features/playlists/domain/block_reorder.dart';
import 'package:playlist_app/features/playlists/domain/editor_order.dart';

void main() {
  // Un élément qui commence par « h » est masqué.
  bool isHidden(String item) => item.startsWith('h');

  List<String> move(List<String> items, int from, int to) => reorderVisible(items, isHidden, (visible) {
        final List<String> moved = [...visible];
        final String item = moved.removeAt(from);
        return moved..insert(to, item);
      });

  group('reorderVisible', () {
    test('moves a visible item while each hidden one stays behind the same neighbour', () {
      // « c » passe en tête ; h1 reste derrière « a », h2 derrière « b ».
      expect(move(['a', 'h1', 'b', 'h2', 'c'], 2, 0), ['c', 'a', 'h1', 'b', 'h2']);
    });

    test('keeps hidden items that had no visible neighbour at the head', () {
      expect(move(['h0', 'a', 'b'], 1, 0), ['h0', 'b', 'a']);
    });

    test('keeps consecutive hidden items together, in their order', () {
      expect(move(['a', 'h1', 'h2', 'b'], 0, 1), ['b', 'a', 'h1', 'h2']);
    });

    test('moves a block by visible positions', () {
      final List<String> result = reorderVisible(
        ['a', 'h1', 'b', 'c', 'h2', 'd'],
        isHidden,
        (visible) => moveAsBlock(visible, {0, 2}, 2),
      );
      // Visibles : a b c d ; a et c regroupés en 3e position.
      expect(result, ['b', 'd', 'a', 'h1', 'c', 'h2']);
    });
  });

  group('mergeKeepingOrder', () {
    // Clé = première lettre ; le reste est le contenu, qui peut changer.
    List<String> merge(List<String> local, List<String> fresh) =>
        mergeKeepingOrder(local, fresh, (item) => item.substring(0, 1));

    test('keeps the local order, takes the fresh content and drops removed items', () {
      expect(merge(['c', 'a', 'b'], ['a2', 'c2']), ['c2', 'a2']);
    });

    test('appends what was added at the end', () {
      expect(merge(['b', 'a'], ['a', 'b', 'c', 'd']), ['b', 'a', 'c', 'd']);
    });

    test('puts a new item inserted in the middle right after its predecessor', () {
      expect(merge(['c', 'a'], ['a', 'n', 'c']), ['c', 'a', 'n']);
      expect(merge(['b', 'a'], ['n', 'a', 'b']), ['n', 'b', 'a']);
      expect(merge(['c', 'b', 'a'], ['a', 'b', 'n', 'c']), ['c', 'b', 'n', 'a']);
    });
  });
}
