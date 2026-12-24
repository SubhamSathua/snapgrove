import 'package:flutter/services.dart';

import 'log_export_types.dart';

/// Web has no share sheet or save dialog, so the log is copied instead.
Future<LogExportResult> exportLogTextPlatform({
  required String text,
  required String fileName,
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  return const LogExportResult(LogExportStatus.copied);
}
