import 'clipboard_image_service.dart';

class StubClipboardImageService implements ClipboardImageService {
  @override
  Future<bool> copyImageToClipboard({
    required String filePath,
    List<int>? bytes,
  }) async =>
      false;
}

ClipboardImageService createClipboardImageService() => StubClipboardImageService();
