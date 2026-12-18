import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] in the system default browser (or platform default handler).
///
/// Avoids gating on `canLaunchUrl`, which can report false on Android when
/// package visibility queries are restricted.
Future<bool> openExternalUrl(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final mode = kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication;
  try {
    if (await launchUrl(uri, mode: mode)) return true;
  } catch (_) {}
  try {
    return await launchUrl(uri, mode: LaunchMode.platformDefault);
  } catch (_) {
    return false;
  }
}
