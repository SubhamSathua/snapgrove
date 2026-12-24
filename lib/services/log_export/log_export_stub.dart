import 'dart:async';

import 'log_export_types.dart';

Future<LogExportResult> exportLogTextPlatform({
  required String text,
  required String fileName,
}) {
  throw UnsupportedError('Log export is not supported on this platform');
}
