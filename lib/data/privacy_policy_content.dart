/// Pure constant strings for the Snapgrove Privacy Policy (`.xmd` format).
///
/// The [lastUpdated] date is rendered in the Privacy Policy view header rather
/// than inside the `.xmd` body.
abstract final class PrivacyPolicyContent {
  static const String title = 'Privacy Policy';
  static const String lastUpdated = 'October 2026';

  static const String document = '''
@title: Your Data Stays On Your Device
@icon: shield
@tags: NO CLOUD · NO TRACKING · NO ACCOUNTS
@info: Snapgrove is engineered with privacy as a foundational principle. We believe photo and screenshot organizers should never require an internet connection or send telemetry home. Everything happens directly on your machine.

## [01] Core Philosophy: Offline-First {#offline-first}

Snapgrove is built from the ground up as a **strictly local-first application**. We believe your screenshots, captures, and personal photos belong exclusively to you. Snapgrove does not collect, transmit, store, or sell any of your media or personal information to external servers.

---

## [02] Device Storage & Scoped Access {#device-storage}

Snapgrove requires permission to read and manage selected folders solely to display, organize, move, and categorize your screenshots.

| Android: Snapgrove uses Google's Storage Access Framework (SAF) to request scoped permission only for the directories you explicitly choose.

| Windows & Desktop: Snapgrove reads and writes only inside the folders you pick, without scanning unrelated system directories.

---

## [03] Zero Analytics & Zero Telemetry {#zero-telemetry}

Snapgrove contains **no analytics SDKs**, no crash-reporting trackers, and no advertising identifiers. Your preferences (such as theme, grid columns, and haptic feedback) are stored locally on your device.

---

## [04] Open Source Transparency {#open-source}

Snapgrove is open-source software. You can inspect the full codebase, verify how files are handled, or review dependencies on [GitHub](https://github.com/SubhamSathua/Snapgrove).
''';
}
