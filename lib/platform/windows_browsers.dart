import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

const _key = r'SOFTWARE\Clients\StartMenuInternet';

/// The browsers Windows lists as installed, as rule sources. A browser needs
/// this entry to be offered as the default browser.
Set<String> windowsBrowsers() => {
  for (final hive in const [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER])
    for (final command in _commands(hive)) ?browserSource(command),
};

/// The source of the program that [command], such as `"C:\Vivaldi.exe" --x`,
/// starts.
String? browserSource(String command) {
  final program = RegExp(
    r'^\s*"?([^"]*?\.exe)(?="|\s|$)',
    caseSensitive: false,
  ).firstMatch(command)?[1];
  return program == null
      ? null
      : 'windows:${p.windows.basename(program).toLowerCase()}';
}

/// Takes commands stored with variables such as %LOCALAPPDATA% too, as they are:
/// only the program's name is used. Windows refuses REG_EXPAND_SZ here without
/// RRF_NOEXPAND.
@visibleForTesting
const browserCommandFlags =
    RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND;

List<String> _commands(int hive) => using((arena) {
  const length = 1024;
  final handle = arena<IntPtr>();
  final name = arena<Uint16>(length).cast<Utf16>();
  final value = arena<Uint16>(length).cast<Utf16>();
  final size = arena<Uint32>();
  final commands = <String>[];
  if (RegOpenKeyEx(
        hive,
        _key.toNativeUtf16(allocator: arena),
        0,
        KEY_READ,
        handle,
      ) !=
      ERROR_SUCCESS) {
    return commands;
  }
  try {
    for (var i = 0; ; i++) {
      size.value = length;
      if (RegEnumKeyEx(
            handle.value,
            i,
            name,
            size,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
          ) !=
          ERROR_SUCCESS) {
        return commands;
      }
      size.value = length * sizeOf<Uint16>();
      if (RegGetValue(
            handle.value,
            '${name.toDartString()}\\shell\\open\\command'.toNativeUtf16(
              allocator: arena,
            ),
            nullptr,
            browserCommandFlags,
            nullptr,
            value,
            size,
          ) ==
          ERROR_SUCCESS) {
        commands.add(value.toDartString());
      }
    }
  } finally {
    RegCloseKey(handle.value);
  }
});
