/// Pure constant strings for the Snapgrove Privacy Policy (`.xmd` format).
///
/// The [lastUpdated] date is rendered in the Privacy Policy view header rather
/// than inside the `.xmd` body.
abstract final class PrivacyPolicyContent {
  static const String title = 'Privacy Policy';
  static const String lastUpdated = 'December 2026';

  static const String document = '''
@title: Your Data Stays On Your Device
@icon: shield
@tags: NO CLOUD · NO TRACKING · NO ACCOUNTS
@info: Snapgrove organizes your screenshots and images directly on your device. It does not require an account, does not upload your files, and does not include ads or analytics.

## [01] Local-First Operation {#local-first}

All image browsing, thumbnail generation, folder sorting, and file moves happen locally on your device. Snapgrove does not collect, transmit, store, or sell your media or personal information to any external server.

---

## [02] Folder Access & Permissions {#folder-access}

Snapgrove only accesses the directories you explicitly select so it can display, move, rename, or delete images inside them.

| Android: Uses Android's Storage Access Framework (SAF) to access only the folders you pick through the system folder picker.

| Windows: Reads and writes only within the folders you choose, and moves deleted items to the Recycle Bin or the app's bin folder.

| Web: Uses the browser File System Access API for the directory handle you grant during your session.

---

## [03] Preferences, Bin Lock & EXIF Cleaning {#preferences-exif}

App settings (such as theme, grid columns, sort order, sound, and haptic preferences) are saved locally on your device.

If you enable Bin Protection, Android uses your device's system biometrics/PIN prompt, and desktop stores a locally hashed password on your device. When you clean EXIF metadata on an image, the metadata is stripped locally in memory before saving or sharing.

---

## [04] No Telemetry & External Links {#telemetry-links}

Snapgrove includes **no analytics SDKs**, no crash-reporting trackers, and no advertising identifiers. Tapping external links (such as the GitHub repository or license pages) opens your default browser; Snapgrove does not make background network requests.

---

## [05] Open Source {#open-source}

Snapgrove is open-source software under the Apache License 2.0. You can inspect the source code and dependencies on [GitHub](https://github.com/SubhamSathua/snapgrove).
''';
}
