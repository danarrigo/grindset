import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/data/legacy_names.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('grindset-legacy-'));
  tearDown(() => root.deleteSync(recursive: true));

  File at(String path) => File(p.join(root.path, path));

  test(
    'the Lockin database and its journal files move to the new name',
    () async {
      at('lockin.sqlite').writeAsStringSync('db');
      at('lockin.sqlite-wal').writeAsStringSync('wal');
      at('lockin.sqlite.instance').writeAsStringSync('');

      final file = await databaseFile(root);

      expect(p.basename(file.path), 'grindset.sqlite');
      expect(file.readAsStringSync(), 'db');
      expect(at('grindset.sqlite-wal').readAsStringSync(), 'wal');
      expect(at('lockin.sqlite').existsSync(), isFalse);
      expect(at('lockin.sqlite-wal').existsSync(), isFalse);
      expect(at('lockin.sqlite.instance').existsSync(), isFalse);
    },
  );

  test('an existing Grindset database is never replaced', () async {
    at('grindset.sqlite').writeAsStringSync('new');
    at('lockin.sqlite').writeAsStringSync('old');

    final file = await databaseFile(root);

    expect(file.readAsStringSync(), 'new');
    expect(at('lockin.sqlite').readAsStringSync(), 'old');
  });

  test('the Windows data folder moves from its Lockin location', () async {
    at('app.lockin/lockin/logos').createSync(recursive: true);
    at('app.lockin/lockin/lockin.sqlite').writeAsStringSync('db');
    at('app.lockin/lockin/shared_preferences.json').writeAsStringSync('{}');
    final directory = Directory(p.join(root.path, 'Grindset', 'Grindset'));

    await moveLegacyWindowsData(directory);

    expect(at('Grindset/Grindset/lockin.sqlite').readAsStringSync(), 'db');
    expect(
      at('Grindset/Grindset/shared_preferences.json').existsSync(),
      isTrue,
    );
    expect(at('Grindset/Grindset/logos').existsSync(), isTrue);
    expect(Directory(p.join(root.path, 'app.lockin')).existsSync(), isFalse);
  });

  test('a Windows folder that already has a database is left alone', () async {
    at('app.lockin/lockin/lockin.sqlite')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    at('Grindset/Grindset/grindset.sqlite')
      ..createSync(recursive: true)
      ..writeAsStringSync('new');

    await moveLegacyWindowsData(
      Directory(p.join(root.path, 'Grindset', 'Grindset')),
    );

    expect(at('Grindset/Grindset/grindset.sqlite').readAsStringSync(), 'new');
    expect(at('app.lockin/lockin/lockin.sqlite').readAsStringSync(), 'old');
  });

  test('nothing happens without a Lockin folder', () async {
    final directory = Directory(p.join(root.path, 'Grindset', 'Grindset'));

    await moveLegacyWindowsData(directory);

    expect(directory.existsSync(), isFalse);
  });
}
