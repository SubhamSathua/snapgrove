import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart' as win32;
import '../file_service.dart';
import '../../core/app_log.dart';
import '../../core/locator.dart';
import 'clipboard_image_service.dart';

class NativeClipboardImageService implements ClipboardImageService {
  static const _androidChannel = MethodChannel('com.snapgrove.organizer/saf_utils');

  @override
  Future<bool> copyImageToClipboard({
    required String filePath,
    List<int>? bytes,
  }) async {
    try {
      if (Platform.isAndroid) {
        final ok = await _androidChannel.invokeMethod<bool>('copyImageToClipboard', {
          'path': filePath,
        });
        return ok ?? false;
      }

      if (Platform.isWindows) {
        Uint8List? rawBytes = bytes != null ? Uint8List.fromList(bytes) : null;
        if (rawBytes == null || rawBytes.isEmpty) {
          rawBytes = await locator<FileService>().readFile(filePath);
        }
        if (rawBytes == null || rawBytes.isEmpty) return false;
        return await _copyImageBytesWindows(rawBytes);
      }

      return false;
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

  Future<bool> _copyImageBytesWindows(Uint8List encodedBytes) async {
    final codec = await ui.instantiateImageCodec(encodedBytes);
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final width = image.width;
        final height = image.height;
        final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (byteData == null) return false;

        final rgba = byteData.buffer.asUint8List();
        const int headerSize = 40; // BITMAPINFOHEADER
        final int pixelBytes = width * height * 4;
        final int totalSize = headerSize + pixelBytes;

        final hMem = win32.GlobalAlloc(win32.GMEM_MOVEABLE, totalSize);
        if (hMem == ffi.nullptr) return false;

        final ptr = win32.GlobalLock(hMem);
        if (ptr == ffi.nullptr) {
          win32.GlobalFree(hMem);
          return false;
        }

        try {
          final out = ptr.cast<ffi.Uint8>().asTypedList(totalSize);
          final headerData = ByteData.sublistView(out, 0, headerSize);
          headerData.setUint32(0, headerSize, Endian.little); // biSize
          headerData.setInt32(4, width, Endian.little); // biWidth
          headerData.setInt32(8, height, Endian.little); // biHeight (positive = bottom-up DIB)
          headerData.setUint16(12, 1, Endian.little); // biPlanes
          headerData.setUint16(14, 32, Endian.little); // biBitCount
          headerData.setUint32(16, 0, Endian.little); // biCompression = BI_RGB
          headerData.setUint32(20, pixelBytes, Endian.little); // biSizeImage

          // Convert top-down RGBA to bottom-up BGRA
          for (int y = 0; y < height; y++) {
            final srcRow = (height - 1 - y) * width * 4;
            final dstRow = headerSize + y * width * 4;
            for (int x = 0; x < width; x++) {
              final s = srcRow + x * 4;
              final d = dstRow + x * 4;
              out[d] = rgba[s + 2]; // B
              out[d + 1] = rgba[s + 1]; // G
              out[d + 2] = rgba[s]; // R
              out[d + 3] = rgba[s + 3]; // A
            }
          }
        } finally {
          win32.GlobalUnlock(hMem);
        }

        if (win32.OpenClipboard(0) == 0) {
          win32.GlobalFree(hMem);
          return false;
        }

        try {
          win32.EmptyClipboard();
          final setRes = win32.SetClipboardData(win32.CF_DIB, hMem.address);
          if (setRes == 0) {
            win32.GlobalFree(hMem);
            return false;
          }
          return true;
        } finally {
          win32.CloseClipboard();
        }
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}

ClipboardImageService createClipboardImageService() => NativeClipboardImageService();
