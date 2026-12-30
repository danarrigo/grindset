import 'dart:async';

import 'package:flutter/services.dart';

/// What went wrong, in the words it was thrown with: without the "Bad state: "
/// or "Invalid argument(s): " that Dart puts before them.
String errorText(Object error) => switch (error) {
  StateError(:final message) => message,
  ArgumentError(:final Object message) => '$message',
  PlatformException(:final String message) => message,
  TimeoutException() => 'That took too long. Try again.',
  _ => '$error',
};
