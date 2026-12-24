import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/bootstrap.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  late Directory data;

  setUp(() async {
    data = await Directory.systemTemp.createTemp('vibe_data');
    await Directory('${data.path}/files').create();
    await Directory('${data.path}/shared_prefs').create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => '${data.path}/files');
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null);
    await data.delete(recursive: true);
  });

  File prefsFile(String name) => File('${data.path}/shared_prefs/$name.xml');

  test('credentials left by an older version are erased, the settings stay', () async {
    SharedPreferences.setMockInitialValues({
      'spotify.client_id': 'id',
      'spotify.client_secret': 'secret',
      'player.mini_player': false,
    });
    for (final String name in ['FlutterSecureStorage', 'FlutterSecureKeyStorage', 'FlutterSharedPreferences']) {
      prefsFile(name).writeAsStringSync('<map/>');
    }

    await forgetSpotifyCredentials();

    expect((await SharedPreferences.getInstance()).getKeys(), {'player.mini_player'});
    expect(prefsFile('FlutterSecureStorage').existsSync(), isFalse);
    expect(prefsFile('FlutterSecureKeyStorage').existsSync(), isFalse);
    expect(prefsFile('FlutterSharedPreferences').existsSync(), isTrue);
  });

  test('nothing to erase: nothing happens', () async {
    SharedPreferences.setMockInitialValues({'player.mini_player': false});

    await forgetSpotifyCredentials();

    expect((await SharedPreferences.getInstance()).getKeys(), {'player.mini_player'});
  });
}
