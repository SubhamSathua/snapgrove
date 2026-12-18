import '../core/app_constants.dart';

/// Pure constant strings for the Snapgrove Source Code page (`.xmd` format).
abstract final class SourceCodeContent {
  static const String title = 'Source Code';

  static const String document = '''
@title: Snapgrove Source Code
@icon: code
@tags: OPEN SOURCE · MIT LICENSE · FLUTTER
@info: Snapgrove is a cross-platform organizer for Windows, Android, and Web. It files screenshots and images straight into your device's actual subfolders. Browse the full source code, issue tracker, and releases on GitHub.

| App: ${AppConstants.appName}
| Repository: [SubhamSathua/snapgrove](${AppConstants.repoUrl})
| Version: ${AppConstants.appVersionName} (build ${AppConstants.appBuildNumber})
| License: ${AppConstants.licenseType}

## [01] Organize screenshots instantly {#organize}

**Organize screenshots and images into subfolders instantly.** Open an image, select a target folder tag (a real subfolder), and Snapgrove moves the file immediately without complicated menus.

- Cross-platform organizer for **Windows, Android, and Web**
- Files images straight into your device's actual folders
- Reflects changes in your **system gallery** without proprietary locks

---

## [02] Clone & Build {#clone-build}

```bash
git clone ${AppConstants.repoCloneUrl}
cd snapgrove
flutter pub get
flutter run
```
''';
}
