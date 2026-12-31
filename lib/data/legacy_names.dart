import 'dart:io';

import 'package:path/path.dart' as p;

/// Grindset was called Lockin. These move data saved under the old names so
/// an update keeps it.
const databaseName = 'grindset.sqlite';
const _legacyDatabaseName = 'lockin.sqlite';
const _databaseSuffixes = ['-wal', '-shm', '-journal', ''];

/// Moves a Windows data folder from `%APPDATA%\app.lockin\lockin` next to
/// [directory], unless [directory] already holds a database. Throws, moving
/// nothing, while Lockin still has that folder open.
Future<void> moveLegacyWindowsData(Directory directory) async {
  final appData = p.dirname(p.dirname(directory.path));
  final legacy = Directory(p.join(appData, 'app.lockin', 'lockin'));
  if (!await legacy.exists() || _hasDatabase(directory)) return;
  await directory.create(recursive: true);
  final leaseFile = File(p.join(legacy.path, '$_legacyDatabaseName.instance'));
  final lease = _lock(leaseFile);
  try {
    // Another start may have moved everything while this one got here.
    if (_hasDatabase(directory)) return;
    await _moveEntries(legacy, directory, except: leaseFile);
  } finally {
    lease.closeSync();
  }
  await _deleteLease(leaseFile);
  await _deleteIfEmpty(legacy);
  await _deleteIfEmpty(legacy.parent);
}

/// Moves what is in [from] to [to], or, when a move fails, nothing: the
/// database never stays apart from its journal.
Future<void> _moveEntries(
  Directory from,
  Directory to, {
  required File except,
}) async {
  int rank(FileSystemEntity entry) => switch (p.basename(entry.path)) {
    // The main database file goes last: its presence marks migration done.
    _legacyDatabaseName || databaseName => 1,
    _ => 0,
  };
  final entries = [
    await for (final entry in from.list())
      if (!p.equals(entry.path, except.path)) entry,
  ]..sort((a, b) => rank(a).compareTo(rank(b)));
  final moved = <(FileSystemEntity, String)>[];
  try {
    for (final entry in entries) {
      final target = p.join(to.path, p.basename(entry.path));
      // A journal left at the target by a move that was cut off is older than
      // the one still next to the database, so it is replaced.
      if (!_isJournal(target) &&
          await FileSystemEntity.type(target) !=
              FileSystemEntityType.notFound) {
        continue;
      }
      moved.add((await entry.rename(target), entry.path));
    }
  } on FileSystemException {
    for (final (entry, original) in moved.reversed) {
      try {
        await entry.rename(original);
      } on FileSystemException {
        // The next start moves the rest.
      }
    }
    rethrow;
  }
}

bool _isJournal(String path) => [
  for (final name in [_legacyDatabaseName, databaseName])
    for (final suffix in _databaseSuffixes)
      if (suffix.isNotEmpty) '$name$suffix',
].contains(p.basename(path));

/// Holds the lock a running app has on its database, or throws when one does.
RandomAccessFile _lock(File leaseFile) {
  final lease = leaseFile.openSync(mode: FileMode.append);
  try {
    lease.lockSync(FileLock.exclusive);
  } on FileSystemException {
    lease.closeSync();
    throw StateError(
      'This data folder is already open in Grindset. Open the existing app from its system tray.',
    );
  }
  return lease;
}

Future<void> _deleteLease(File leaseFile) async {
  try {
    if (await leaseFile.exists()) await leaseFile.delete();
  } on FileSystemException {
    // Leave stale lease file if deletion races; database move succeeded.
  }
}

/// The database file in [directory], renamed from its Lockin name if needed.
Future<File> databaseFile(Directory directory) async {
  final file = File(p.join(directory.path, databaseName));
  final legacy = p.join(directory.path, _legacyDatabaseName);
  if (!await file.exists() && await File(legacy).exists()) {
    final leaseFile = File('$legacy.instance');
    final lease = _lock(leaseFile);
    try {
      for (final suffix in _databaseSuffixes) {
        final part = File('$legacy$suffix');
        if (await part.exists()) await part.rename('${file.path}$suffix');
      }
    } finally {
      lease.closeSync();
    }
    await _deleteLease(leaseFile);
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
