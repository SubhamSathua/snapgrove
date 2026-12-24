import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';

import 'log_export_types.dart';

/// Native export:
/// - Desktop: native "Save as" dialog writing a real `.log` file.
/// - Android/iOS: system share sheet carrying the file with its real name.
///
/// If the desktop dialog is unavailable, falls back to the share sheet.
Future<LogExportResult> exportLogTextPlatform({
  required String text,
  required String fileName,
}) async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    final saved = await _saveWithDialog(text: text, fileName: fileName);
    if (saved != null) return saved;
  }

  try {
    final result = await Share.shareXFiles(
      [
        XFile.fromData(
          Uint8List.fromList(utf8.encode(text)),
          name: fileName,
          mimeType: 'text/plain',
        ),
      ],
      subject: 'Snapgrove App Logs',
      // XFile.fromData loses its name on IO platforms; overrides keep it.
      fileNameOverrides: [fileName],
    );
    return switch (result.status) {
      ShareResultStatus.success => const LogExportResult(LogExportStatus.shared),
      ShareResultStatus.dismissed =>
        const LogExportResult(LogExportStatus.cancelled),
      ShareResultStatus.unavailable =>
        const LogExportResult(LogExportStatus.failed),
    };
  } catch (e) {
    return LogExportResult(LogExportStatus.failed, message: '$e');
  }
}

/// Returns `null` when the dialog is unavailable so the caller can fall back.
Future<LogExportResult?> _saveWithDialog({
  required String text,
  required String fileName,
}) async {
  try {
    const group = XTypeGroup(label: 'Log file', extensions: ['log']);
    final location = await getSaveLocation(
      acceptedTypeGroups: [group],
      suggestedName: fileName,
    );
    if (location == null) {
      return const LogExportResult(LogExportStatus.cancelled);
    }
    await File(location.path).writeAsString(text, flush: true);
    return LogExportResult(LogExportStatus.saved, location: location.path);
  } catch (_) {
    return null;
  }
}
