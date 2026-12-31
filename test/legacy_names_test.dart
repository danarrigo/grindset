import 'dart:convert';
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

  group('the Lockin folder', () {
    late Directory directory;
    setUp(() {
      directory = Directory(p.join(root.path, 'Grindset', 'Grindset'));
      at('app.lockin/lockin').parent.createSync(recursive: true);
      Directory(p.join(root.path, 'app.lockin', 'lockin')).createSync();
      at('app.lockin/lockin/lockin.sqlite').writeAsStringSync('db');
      at('app.lockin/lockin/lockin.sqlite-wal').writeAsStringSync('wal');
      at('app.lockin/lockin/settings.json').writeAsStringSync('{}');
    });

    void expectUntouched() {
      expect(at('app.lockin/lockin/lockin.sqlite').readAsStringSync(), 'db');
      expect(
        at('app.lockin/lockin/lockin.sqlite-wal').readAsStringSync(),
        'wal',
      );
      expect(at('app.lockin/lockin/settings.json').existsSync(), isTrue);
      expect(at('Grindset/Grindset/lockin.sqlite').existsSync(), isFalse);
    }

    void expectMoved({String wal = 'wal'}) {
      expect(at('Grindset/Grindset/lockin.sqlite').readAsStringSync(), 'db');
      expect(
        at('Grindset/Grindset/lockin.sqlite-wal').readAsStringSync(),
        wal,
      );
      expect(Directory(p.join(root.path, 'app.lockin')).existsSync(), isFalse);
    }

    test('stays whole while Lockin has it open, and moves once it is closed',
        () async {
      final release = await _holdLock(
        at('app.lockin/lockin/lockin.sqlite.instance'),
      );
      await expectLater(moveLegacyWindowsData(directory), throwsStateError);
      expectUntouched();
      await release();
      await moveLegacyWindowsData(directory);
      expectMoved();
      expect(
        at('Grindset/Grindset/lockin.sqlite.instance').existsSync(),
        isFalse,
      );
    });

    test('stays whole when a file cannot move, and moves on the next start',
        () async {
      final inTheWay = Directory(
        p.join(directory.path, 'lockin.sqlite-wal', 'x'),
      )..createSync(recursive: true);
      await expectLater(
        moveLegacyWindowsData(directory),
        throwsA(isA<FileSystemException>()),
      );
      expectUntouched();
      inTheWay.parent.deleteSync(recursive: true);
      await moveLegacyWindowsData(directory);
      expectMoved();
    });

    test('goes on after a move that was cut off', () async {
      at('app.lockin/lockin/lockin.sqlite-wal').deleteSync();
      directory.createSync(recursive: true);
      at('Grindset/Grindset/lockin.sqlite-wal').writeAsStringSync('moved');
      await moveLegacyWindowsData(directory);
      expectMoved(wal: 'moved');
    });

    test('keeps the journal next to the database over one left by a move that '
        'was cut off', () async {
      directory.createSync(recursive: true);
      at('Grindset/Grindset/lockin.sqlite-wal').writeAsStringSync('stale');
      await moveLegacyWindowsData(directory);
      expectMoved();
    });
  });
}

/// Locks [file] as a running app does, and returns what lets it go. POSIX
/// locks do not hold within one process, so there another one takes it.
Future<Future<void> Function()> _holdLock(File file) async {
  if (Platform.isWindows) {
    final lock = file.openSync(mode: FileMode.append)
      ..lockSync(FileLock.exclusive);
    return lock.close;
  }
  final holder = await Process.start('python3', [
    '-c',
    'import fcntl, sys\n'
        'f = open(sys.argv[1], "a")\n'
        'fcntl.lockf(f, fcntl.LOCK_EX)\n'
        'print("locked", flush=True)\n'
        'sys.stdin.read()',
    file.path,
  ]);
  await holder.stdout.transform(utf8.decoder).first;
  return () async {
    await holder.stdin.close();
    await holder.exitCode;
  };
}
