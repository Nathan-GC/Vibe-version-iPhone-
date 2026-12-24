import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/stored_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final secondsProvider = NotifierProvider<StoredSetting<int>, int>(() => StoredSetting('seconds', 3));
  final enabledProvider = NotifierProvider<StoredSetting<bool>, bool>(() => StoredSetting('enabled', true));

  ProviderContainer open() {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('nothing stored: the default value', () async {
    final ProviderContainer container = open();
    container.read(secondsProvider);
    await Future<void>.delayed(Duration.zero);
    expect((container.read(secondsProvider), container.read(enabledProvider)), (3, true));
  });

  test('a choice applies at once and comes back in the next session', () async {
    final ProviderContainer first = open();
    final Future<void> saved = first.read(secondsProvider.notifier).set(0);
    expect(first.read(secondsProvider), 0);
    await saved;
    await first.read(enabledProvider.notifier).set(false);

    final ProviderContainer next = open();
    next
      ..read(secondsProvider)
      ..read(enabledProvider);
    await Future<void>.delayed(Duration.zero);
    expect((next.read(secondsProvider), next.read(enabledProvider)), (0, false));
  });

  test('a choice made before the stored value arrives is not undone by it', () async {
    SharedPreferences.setMockInitialValues({'seconds': 30});
    final ProviderContainer container = open();
    await container.read(secondsProvider.notifier).set(5);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(secondsProvider), 5);
  });

  test('a stored value of another type is ignored, and closing right away is harmless', () async {
    SharedPreferences.setMockInitialValues({'seconds': 'trois', 'enabled': false});
    final ProviderContainer container = open();
    container.read(secondsProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(secondsProvider), 3);

    container
      ..read(enabledProvider)
      ..dispose();
    await Future<void>.delayed(Duration.zero);
  });
}
