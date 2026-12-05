import 'clipboard_image_service_stub.dart'
    if (dart.library.io) 'clipboard_image_service_native.dart'
    if (dart.library.js_interop) 'clipboard_image_service_web.dart';

abstract class ClipboardImageService {
  Future<bool> copyImageToClipboard({
    required String filePath,
    List<int>? bytes,
  });

  factory ClipboardImageService() => createClipboardImageService();
}
