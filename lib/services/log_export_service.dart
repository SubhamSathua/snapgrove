import 'log_export/log_export_stub.dart'
    if (dart.library.js_interop) 'log_export/log_export_web.dart'
    if (dart.library.io) 'log_export/log_export_native.dart';
import 'log_export/log_export_types.dart';

export 'log_export/log_export_types.dart';

/// Exports log text as a `.log` file using the platform-appropriate flow
/// (save dialog on desktop, share sheet on mobile, clipboard on web).
class LogExportService {
  static Future<LogExportResult> export({
    required String text,
    required String fileName,
  }) {
    return exportLogTextPlatform(text: text, fileName: fileName);
  }
}
