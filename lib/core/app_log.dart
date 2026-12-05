import 'package:flutter/foundation.dart';

/// Diagnostic logging that is compiled out of release builds.
///
/// Never pass session content, device names, ratings, notes or timestamps:
/// only operation names and error types. Release builds log nothing.
void logDiagnostic(String operation, [Object? error]) {
  if (!kDebugMode) return;
  final String suffix = error == null ? '' : ' (${error.runtimeType})';
  debugPrint('[velvet] $operation$suffix');
}
