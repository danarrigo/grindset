import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Whether the startup entry [name] was turned off in Task Manager or Windows
/// Settings. Windows then keeps the entry and marks it with an odd first byte.
bool startupTurnedOff(String name) => using((arena) {
  const length = 64;
  final data = arena<Uint8>(length);
  final size = arena<Uint32>()..value = length;
  final found = RegGetValue(
    HKEY_CURRENT_USER,
    r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
        .toNativeUtf16(allocator: arena),
    name.toNativeUtf16(allocator: arena),
    RRF_RT_REG_BINARY,
    nullptr,
    data,
    size,
  );
  return found == ERROR_SUCCESS && size.value > 0 && data.value.isOdd;
});
