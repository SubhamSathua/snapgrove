import 'dart:async';
import '../core/app_log.dart';
import 'picker/picker_stub.dart'
    if (dart.library.js_interop) 'picker/picker_web.dart'
    if (dart.library.io) 'picker/picker_native.dart';

class PickerService {
  static Future<String?> pickDirectory() async {
    try {
      // Calling the platform-specific implementation.
      // This is now clean and type-safe.
      return await pickDirectoryPlatform();
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Directory picking failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }
}
