import '../core/app_constants.dart';

/// Pure constant strings for the Snapgrove Source Code page (`.xmd` format).
abstract final class SourceCodeContent {
  static const String title = 'Source Code';

  static const String document = '''
@title: Snapgrove Source Code
@icon: code
@tags: OPEN SOURCE · APACHE 2.0 · FLUTTER
@info: Snapgrove is a cross-platform organizer for Windows, Android, and Web. It files screenshots and images straight into your device's actual subfolders. Browse the full source code, issue tracker, and releases on GitHub.

| App: ${AppConstants.appName}
| Repository: [SubhamSathua/snapgrove](${AppConstants.repoUrl})
| Version: ${AppConstants.appVersionName} (build ${AppConstants.appBuildNumber})
| License: ${AppConstants.licenseType}

---

## [01] Use Cases {#use-cases}

Keep thousands of screenshots tidy without digging through cluttered file managers.

- **Sort screenshots in seconds** by previewing, batch-selecting, and filing them into real subfolders
- **Stay in sync everywhere** with changes reflected directly in your device's system gallery
- **Clean up safely** with a protected Recycle Bin, instant undo, and optional metadata stripping
- **Work across devices** seamlessly on Windows, Android, and modern Web browsers
''';
}
