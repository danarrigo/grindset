import 'dart:io';

import 'package:path/path.dart' as p;

/// Grindset was called Lockin. These move data saved under the old names so
/// an update keeps it.
const databaseName = 'grindset.sqlite';
const _legacyDatabaseName = 'lockin.sqlite';
const _databaseSuffixes = ['-wal', '-shm', '-journal', ''];

/// Moves a Windows data folder from `%APPDATA%\app.lockin\lockin` next to
/// [directory], unless [directory] already holds a database.
Future<void> moveLegacyWindowsData(Directory directory) async {
  final appData = p.dirname(p.dirname(directory.path));
  final legacy = Directory(p.join(appData, 'app.lockin', 'lockin'));
  if (!await legacy.exists() || _hasDatabase(directory)) return;
  await directory.create(recursive: true);
  final entries = await legacy.list().toList();
  // Move the main database file last: its presence marks migration done.
  entries.sort((a, b) {
    int rank(FileSystemEntity e) {
      final name = p.basename(e.path);
      return name == _legacyDatabaseName || name == databaseName ? 1 : 0;
    }

    return rank(a).compareTo(rank(b));
  });
  for (final entry in entries) {
    final target = p.join(directory.path, p.basename(entry.path));
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      continue;
    }
    await entry.rename(target);
  }
  await _deleteIfEmpty(legacy);
  await _deleteIfEmpty(legacy.parent);
}

/// The database file in [directory], renamed from its Lockin name if needed.
Future<File> databaseFile(Directory directory) async {
  final file = File(p.join(directory.path, databaseName));
  final legacy = p.join(directory.path, _legacyDatabaseName);
  if (!await file.exists() && await File(legacy).exists()) {
    final leaseFile = File('$legacy.instance');
    final lease = leaseFile.openSync(mode: FileMode.append);
    try {
      try {
        lease.lockSync(FileLock.exclusive);
      } on FileSystemException {
        throw StateError(
          'This data folder is already open in Grindset. Open the existing app from its system tray.',
        );
      }
      for (final suffix in _databaseSuffixes) {
        final part = File('$legacy$suffix');
        if (await part.exists()) await part.rename('${file.path}$suffix');
      }
    } finally {
      lease.closeSync();
    }
    if (await leaseFile.exists()) {
      try {
        await leaseFile.delete();
      } on FileSystemException {
        // Leave stale lease file if deletion races; database move succeeded.
      }
    }
  }
  return file;
}

bool _hasDatabase(Directory directory) => [
  databaseName,
  _legacyDatabaseName,
].any((name) => File(p.join(directory.path, name)).existsSync());

Future<void> _deleteIfEmpty(Directory directory) async {
  try {
    if (await directory.list().isEmpty) await directory.delete();
  } on FileSystemException {
    // Another process holding a file is fine; the folder just stays.
  }
}
