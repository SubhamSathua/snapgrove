import 'dart:js_interop';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import '../../core/app_log.dart';
import '../../core/locator.dart';
import '../file_service.dart';
import 'clipboard_image_service.dart';

class WebClipboardImageService implements ClipboardImageService {
  @override
  Future<bool> copyImageToClipboard({
    required String filePath,
    List<int>? bytes,
  }) async {
    try {
      Uint8List? rawBytes = bytes != null ? Uint8List.fromList(bytes) : null;
      if (rawBytes == null || rawBytes.isEmpty) {
        rawBytes = await locator<FileService>().readFile(filePath);
      }
      if (rawBytes == null || rawBytes.isEmpty) return false;

      // Re-encode to PNG so ClipboardItem('image/png') always succeeds
      final codec = await ui.instantiateImageCodec(rawBytes);
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          final pngData =
              await image.toByteData(format: ui.ImageByteFormat.png);
          if (pngData == null) return false;

          final pngBytes = pngData.buffer.asUint8List();
          final blob = web.Blob(
            [pngBytes.toJS].toJS,
            web.BlobPropertyBag(type: 'image/png'),
          );
          final item = web.ClipboardItem({'image/png': blob}.jsify() as JSObject);
          await web.window.navigator.clipboard.write([item].toJS).toDart;
          return true;
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.ui,
        'Failed to copy image to clipboard',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }
}

ClipboardImageService createClipboardImageService() => WebClipboardImageService();
