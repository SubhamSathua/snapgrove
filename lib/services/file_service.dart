import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../core/app_log.dart';
import '../models/file_delete_result.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';
import 'exif_cleaner.dart';
import 'saf_helper_stub.dart'
    if (dart.library.io) 'saf_helper_native.dart';
import 'win32/win32_recycle_stub.dart'
    if (dart.library.io) 'win32/win32_recycle_native.dart';
import 'web_image_utils.dart';

abstract class FileService {
  Future<List<String>> listImages(String path, {bool includeSubfolders = false});
  Future<Uint8List?> readFile(String path);
  Future<List<String>> listSubfolders(String path);
  Future<bool> createSubfolder(String path, String name);
  Future<MoveResult> moveFilesToFolder(String path, String folderName, List<String> files);
  Future<bool> undoMoveFiles(String path, String folderName, List<String> files, {List<MoveRecord>? records});
  Future<bool> deleteFile(String path);
  Future<FileDeleteResult> moveToBin(String path, List<String> files);
  Future<FileDeleteResult> deleteFilesPermanently(List<String> files);
  Future<String?> renameFile(String path, String newName);
  Future<bool> updateModifiedDate(String path, DateTime newDate);
  Future<bool> removeExifData(String path);

  // Hierarchical Folder Tree & Management
  Future<FolderNode?> getFolderTree(String rootPath);
  Future<bool> createNestedFolder(String parentPath, String folderName);
  Future<bool> renameFolderNode(String currentPath, String newName);
  Future<bool> deleteFolderNode(String folderPath);

  /// Returns the total size in bytes of all files inside [folderPath],
  /// computed recursively.  Returns null on unsupported platforms.
  Future<int?> getFolderSizeBytes(String folderPath);

  /// Returns the last-modified DateTime of the directory at [folderPath].
  /// Returns null when unavailable.
  Future<DateTime?> getFolderModifiedDate(String folderPath);

  /// Lists relative paths/names of non-image files recursively inside [folderPath].
  Future<List<String>> listNonImageFiles(String folderPath);

  /// Opens [folderPath] in the OS file manager.
  Future<bool> openInFileManager(String folderPath);

  /// Opens [imagePath] with a system image handler ("Open with" chooser).
  Future<bool> openImageWith(String imagePath);

  /// Returns cached stat metadata (modified date and byte size) for [path]
  /// when available (currently populated by Android SAF directory scans).
  ({DateTime? modified, int? size})? getCachedStat(String path);

  /// Returns created and modified timestamps for the file at [path].
  Future<({DateTime? created, DateTime? modified})> getFileDates(String path);

  /// Returns a live stream of filesystem change events for [path] on desktop.
  /// Returns null on unsupported platforms (Web, Android SAF).
  Stream<FileSystemEvent>? watchDirectory(String path, {bool recursive = false});

  /// Human-readable string for a byte count, e.g. "3.4 MB", "120 KB".
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class FileServiceImpl implements FileService {
  @override
  Future<List<String>> listImages(String path, {bool includeSubfolders = false}) async {
    if (path.isEmpty) return [];

    final sw = kDebugMode ? (Stopwatch()..start()) : null;
    try {
      List<String> result = const [];
      if (kIsWeb) {
        final handle = WebImageUtils.getLastPickerHandle();
        if (handle != null) {
          result = await WebImageUtils.listImages(handle, includeSubfolders: includeSubfolders);
        }
      } else if (Platform.isAndroid) {
        result = await SafHelper.listImages(path, includeSubfolders: includeSubfolders);
      } else {
        final dir = Directory(path);
        if (await dir.exists()) {
          final List<String> files = [];
          await for (final f in dir.list(recursive: includeSubfolders)) {
            if (f is File) {
              final pStr = f.path.toLowerCase();
              if (pStr.endsWith('.png') || pStr.endsWith('.jpg') || pStr.endsWith('.jpeg') || pStr.endsWith('.webp')) {
                files.add(f.path);
              }
            }
          }
          result = files;
        }
      }
      if (kDebugMode) {
        AppLog.io(
          'listImages: ${result.length} files (includeSubfolders=$includeSubfolders, ${sw!.elapsedMilliseconds}ms)',
          level: LogLevel.info,
        );
      }
      return result;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading images failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return [];
  }

  @override
  Future<Uint8List?> readFile(String path) async {
    if (kIsWeb) {
      return await WebImageUtils.readFile(path);
    }
    if (path.startsWith('content://')) {
      return await SafHelper.readFile(path);
    }
    return await File(path).readAsBytes();
  }

  @override
  Future<List<String>> listSubfolders(String path) async {
    try {
      if (kIsWeb) {
        final handle = WebImageUtils.getLastPickerHandle();
        if (handle != null) {
          return await WebImageUtils.listSubfolders();
        }
        return [];
      } else if (Platform.isAndroid) {
        return await SafHelper.listSubfolders(path);
      } else {
        final dir = Directory(path);
        if (await dir.exists()) {
          final entities = await dir.list().toList();
          return entities
              .whereType<Directory>()
              .map((d) => p.basename(d.path))
              .toList()
            ..sort();
        }
        return [];
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading folders failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return [];
    }
  }

  @override
  Future<bool> createSubfolder(String path, String name) async {
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = await WebImageUtils.createSubfolder(name);
      } else if (Platform.isAndroid) {
        ok = await SafHelper.createSubfolder(path, name);
      } else {
        final dir = Directory(p.join(path, name));
        if (!await dir.exists()) {
          await dir.create(recursive: true);
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Created folder "$name"');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not create folder "$name"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Create folder "$name" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  static int _countFolderNodes(FolderNode node) {
    int count = 1;
    for (final child in node.children) {
      count += _countFolderNodes(child);
    }
    return count;
  }

  @override
  Future<FolderNode?> getFolderTree(String rootPath) async {
    if (rootPath.isEmpty) return null;
    final sw = kDebugMode ? (Stopwatch()..start()) : null;
    try {
      FolderNode? tree;
      if (kIsWeb) {
        // Flat fallback for web
        final subnames = await listSubfolders(rootPath);
        final children = subnames.map((name) => FolderNode(
          name: name,
          path: name,
          relPath: name,
        )).toList();
        tree = FolderNode(
          name: 'ROOT',
          path: rootPath,
          relPath: '',
          children: children,
        );
      } else if (Platform.isAndroid) {
        tree = await SafHelper.getFolderTree(rootPath);
      } else {
        final rootDir = Directory(rootPath);
        if (!await rootDir.exists()) return null;

        Future<FolderNode> scanNode(Directory dir, String relPath) async {
          final dirName = relPath.isEmpty ? 'ROOT' : p.basename(dir.path);
          int directCount = 0;
          final List<FolderNode> subChildren = [];

          try {
            await for (final entity in dir.list()) {
              if (entity is Directory) {
                final childRel = relPath.isEmpty ? p.basename(entity.path) : '$relPath/${p.basename(entity.path)}';
                final childNode = await scanNode(entity, childRel);
                subChildren.add(childNode);
              } else if (entity is File) {
                final lower = entity.path.toLowerCase();
                if (lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.webp')) {
                  directCount++;
                }
              }
            }
          } catch (_) {}

          subChildren.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          int total = directCount;
          for (final c in subChildren) {
            total += c.totalImageCount;
          }

          DateTime? mdate;
          try {
            mdate = (await dir.stat()).modified;
          } catch (_) {}

          return FolderNode(
            name: dirName,
            path: dir.path,
            relPath: relPath,
            children: subChildren,
            directImageCount: directCount,
            totalImageCount: total,
            modifiedDate: mdate,
          );
        }

        tree = await scanNode(rootDir, '');
      }
      if (kDebugMode) {
        final totalFolders = tree != null ? _countFolderNodes(tree) : 0;
        AppLog.io(
          'getFolderTree: $totalFolders folders (${sw!.elapsedMilliseconds}ms)',
          level: LogLevel.info,
        );
      }
      return tree;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading folder tree failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }

  @override
  Future<bool> createNestedFolder(String parentPath, String folderName) async {
    final trimmed = folderName.trim();
    if (trimmed.isEmpty) return false;
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = await createSubfolder(parentPath, trimmed);
      } else if (Platform.isAndroid) {
        ok = await SafHelper.createNestedFolder(parentPath, trimmed);
      } else {
        final dir = Directory(p.join(parentPath, trimmed));
        if (!await dir.exists()) {
          await dir.create(recursive: true);
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Created folder "$trimmed"');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not create folder "$trimmed"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Create folder "$trimmed" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  @override
  Future<bool> renameFolderNode(String currentPath, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = false;
      } else if (Platform.isAndroid) {
        ok = await SafHelper.renameFolderNode(currentPath, trimmed);
      } else {
        final dir = Directory(currentPath);
        if (await dir.exists()) {
          final parent = dir.parent.path;
          final targetPath = p.join(parent, trimmed);
          if (!await Directory(targetPath).exists()) {
            await dir.rename(targetPath);
            ok = true;
          }
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Renamed folder to "$trimmed"');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not rename folder to "$trimmed"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Rename folder to "$trimmed" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  @override
  Future<bool> deleteFolderNode(String folderPath) async {
    final folderName = p.basename(folderPath);
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = false;
      } else if (Platform.isAndroid) {
        ok = await SafHelper.deleteFolderNode(folderPath);
      } else {
        final dir = Directory(folderPath);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Deleted folder "$folderName"');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not delete folder "$folderName"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Delete folder "$folderName" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  @override
  Future<int?> getFolderSizeBytes(String folderPath) async {
    try {
      if (kIsWeb) return null;
      if (Platform.isAndroid) {
        // SAF doesn't expose recursive folder sizes cheaply; return null and
        // let the UI show a "not available" placeholder.
        return null;
      } else {
        final dir = Directory(folderPath);
        if (!await dir.exists()) return null;
        int total = 0;
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            try {
              total += await entity.length();
            } catch (_) {}
          }
        }
        return total;
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading folder size failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }

  @override
  ({DateTime? modified, int? size})? getCachedStat(String path) {
    if (!kIsWeb && Platform.isAndroid && path.startsWith('content://')) {
      return SafHelper.getCachedStat(path);
    }
    return null;
  }

  @override
  Future<({DateTime? created, DateTime? modified})> getFileDates(String path) async {
    if (kIsWeb || path.isEmpty) {
      return (created: null, modified: null);
    }
    if (path.startsWith('content://')) {
      final cachedMod = SafHelper.getCachedStat(path)?.modified;
      if (cachedMod != null) {
        return (created: null, modified: cachedMod);
      }
      final mod = await SafHelper.getFileModifiedDate(path);
      return (created: null, modified: mod);
    }
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.notFound) {
        return (created: stat.changed, modified: stat.modified);
      }
    } catch (_) {}
    return (created: null, modified: null);
  }

  @override
  Future<DateTime?> getFolderModifiedDate(String folderPath) async {
    try {
      if (kIsWeb) return null;
      if (Platform.isAndroid) {
        return SafHelper.getCachedStat(folderPath)?.modified;
      }
      final dir = Directory(folderPath);
      if (await dir.exists()) {
        return (await dir.stat()).modified;
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading folder modified date failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return null;
  }

  String _generateUniqueFileName(String targetDirPath, String fileName) {
    final ext = p.extension(fileName);
    final baseName = p.basenameWithoutExtension(fileName);
    String candidateName = fileName;
    int counter = 1;
    while (File(p.join(targetDirPath, candidateName)).existsSync()) {
      candidateName = '$baseName ($counter)$ext';
      counter++;
    }
    return candidateName;
  }

  @override
  Future<MoveResult> moveFilesToFolder(String path, String folderName, List<String> files) async {
    try {
      final MoveResult result;
      if (kIsWeb) {
        result = await WebImageUtils.moveFilesToFolder(folderName, files);
      } else if (Platform.isAndroid) {
        result = await SafHelper.moveFilesToFolder(path, folderName, files);
      } else {
        final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
        final targetDirPath = isMovingToRoot ? path : (p.isAbsolute(folderName) ? folderName : p.join(path, folderName));
        final targetDir = Directory(targetDirPath);
        if (!await targetDir.exists()) {
          await targetDir.create(recursive: true);
        }

        final targetDirNorm = p.normalize(targetDirPath).toLowerCase();
        final List<MoveRecord> succeeded = [];
        final List<String> failed = [];

        for (final filePath in files) {
          final file = File(filePath);
          if (!await file.exists()) {
            failed.add(filePath);
            continue;
          }

          // Canonical path check (Pillar 4): If source directory is already the target directory, it's a no-op!
          final sourceDirNorm = p.normalize(file.parent.path).toLowerCase();
          if (sourceDirNorm == targetDirNorm) {
            succeeded.add(MoveRecord(
              originalSource: filePath,
              exactDestination: filePath,
              targetFolder: folderName,
              timestamp: DateTime.now(),
            ));
            continue;
          }

          final fileName = p.basename(filePath);
          final uniqueFileName = _generateUniqueFileName(targetDirPath, fileName);
          final destPath = p.join(targetDirPath, uniqueFileName);

          bool moved = false;
          try {
            await file.rename(destPath);
            moved = true;
          } catch (e) {
            try {
              await file.copy(destPath);
              await file.delete();
              moved = true;
            } catch (err, st) {
              AppLog.user(
                LogTag.io,
                'Could not move "$fileName" to "$folderName"',
                level: LogLevel.error,
                error: err,
                stackTrace: st,
              );
              moved = false;
            }
          }

          if (moved) {
            succeeded.add(MoveRecord(
              originalSource: filePath,
              exactDestination: destPath,
              targetFolder: folderName,
              timestamp: DateTime.now(),
            ));
          } else {
            failed.add(filePath);
          }
        }

        result = MoveResult(succeededRecords: succeeded, failedSources: failed);
      }
      if (result.failedSources.isNotEmpty) {
        AppLog.user(
          LogTag.io,
          'Moved ${result.succeededRecords.length} of ${files.length} file(s) to "$folderName"',
          level: LogLevel.warn,
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Moved ${result.succeededRecords.length} file(s) to "$folderName"',
        );
      }
      return result;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Moving files to "$folderName" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return MoveResult(succeededRecords: [], failedSources: files);
    }
  }

  @override
  Future<bool> undoMoveFiles(String path, String folderName, List<String> files, {List<MoveRecord>? records}) async {
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = await WebImageUtils.undoMoveFiles(folderName, files, records: records);
      } else if (Platform.isAndroid) {
        ok = await SafHelper.undoMoveFiles(path, folderName, files, records: records);
      } else {
        int restoredCount = 0;

        if (records != null && records.isNotEmpty) {
          // Exact Journal Undo (Pillar 5): Invert exactDestination -> originalSource directly!
          for (final record in records) {
            final destFile = File(record.exactDestination);
            if (!await destFile.exists()) continue;

            final originalParent = p.dirname(record.originalSource);
            final targetDir = Directory(originalParent);
            if (!await targetDir.exists()) {
              await targetDir.create(recursive: true);
            }

            final fileName = p.basename(record.originalSource);
            final uniqueFileName = _generateUniqueFileName(originalParent, fileName);
            final restorePath = p.join(originalParent, uniqueFileName);

            bool restored = false;
            try {
              await destFile.rename(restorePath);
              restored = true;
            } catch (_) {
              try {
                await destFile.copy(restorePath);
                await destFile.delete();
                restored = true;
              } catch (e, st) {
                AppLog.user(
                  LogTag.io,
                  'Could not restore "${p.basename(record.exactDestination)}"',
                  level: LogLevel.error,
                  error: e,
                  stackTrace: st,
                );
              }
            }

            if (restored) restoredCount++;
          }
          ok = restoredCount > 0 || records.isEmpty;
        } else {
          // Fallback for legacy calls without records
          final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
          final targetDirPath = isMovingToRoot ? path : (p.isAbsolute(folderName) ? folderName : p.join(path, folderName));
          final targetDir = Directory(targetDirPath);
          for (final filePath in files) {
            final fileName = p.basename(filePath);
            final currentPath = p.join(targetDir.path, fileName);
            final file = File(currentPath);
            if (await file.exists()) {
              final destDir = p.dirname(filePath);
              final uniqueFileName = _generateUniqueFileName(destDir, fileName);
              final destPath = p.join(destDir, uniqueFileName);
              if (p.normalize(file.path).toLowerCase() != p.normalize(destPath).toLowerCase()) {
                try {
                  await file.rename(destPath);
                  restoredCount++;
                } catch (e) {
                  try {
                    await file.copy(destPath);
                    await file.delete();
                    restoredCount++;
                  } catch (err, st) {
                    AppLog.user(
                      LogTag.io,
                      'Could not undo "$fileName"',
                      level: LogLevel.error,
                      error: err,
                      stackTrace: st,
                    );
                  }
                }
              }
            }
          }
          ok = restoredCount > 0 || files.isEmpty;
        }
      }
      final count = records?.length ?? files.length;
      if (ok) {
        AppLog.user(
          LogTag.io,
          'Restored $count file(s) from "$folderName"',
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Could not restore $count file(s) from "$folderName"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Restoring files from "$folderName" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  @override
  Future<bool> deleteFile(String path) async {
    final fileName = p.basename(path);
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = await WebImageUtils.deleteFile(path);
      } else if (Platform.isAndroid) {
        ok = await SafHelper.deleteFile(path);
      } else {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Deleted "$fileName"');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not delete "$fileName"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Delete "$fileName" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return false;
    }
  }

  Future<FileDeleteResult> _moveToWindowsRecycleBin(List<String> files) async {
    if (files.isEmpty) return const FileDeleteResult();

    final succeeded = <String>[];
    final failed = <String>[];

    // Record which files actually existed before we start; missing files are failures.
    final existing = <String>[];
    for (final file in files) {
      if (await File(file).exists()) {
        existing.add(file);
      } else {
        failed.add(file);
      }
    }
    if (existing.isEmpty) return FileDeleteResult(failed: failed);

    try {
      // 1. Primary path: Native Win32 SHFileOperationW (< 2ms, zero subprocess overhead)
      await win32MoveToRecycleBin(existing);

      // Some files may still exist (locked, access denied, UNC share, etc.).
      final remaining = <String>[];
      for (final file in existing) {
        if (await File(file).exists()) {
          remaining.add(file);
        } else {
          succeeded.add(file);
        }
      }

      // 2. Fallback path: PowerShell script for anything that wasn't recycled.
      if (remaining.isNotEmpty) {
        final joinedPaths = remaining.map((f) => "'${f.replaceAll("'", "''")}'").join(', ');
        final psScript = '''
Add-Type -AssemblyName Microsoft.VisualBasic
\$paths = @($joinedPaths)
foreach (\$p in \$paths) {
  if (Test-Path -LiteralPath \$p) {
    try {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
        \$p,
        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
      )
    } catch {
      Write-Error \$_.Exception.Message
    }
  }
}
''';
        await Process.run('powershell', ['-NoProfile', '-Command', psScript]);

        // Verify per-file outcome instead of trusting process exit code.
        for (final file in remaining) {
          if (await File(file).exists()) {
            failed.add(file);
          } else {
            succeeded.add(file);
          }
        }
      }
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Moving files to Recycle Bin failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      for (final file in existing) {
        if (!succeeded.contains(file) && !failed.contains(file)) {
          if (await File(file).exists()) {
            failed.add(file);
          } else {
            succeeded.add(file);
          }
        }
      }
    }
    return FileDeleteResult(succeeded: succeeded, failed: failed);
  }

  @override
  Future<FileDeleteResult> moveToBin(String path, List<String> files) async {
    try {
      final FileDeleteResult result;
      if (kIsWeb) {
        result = await deleteFilesPermanently(files);
      } else if (Platform.isAndroid) {
        result = await SafHelper.moveToBin(path, files);
      } else if (Platform.isWindows) {
        result = await _moveToWindowsRecycleBin(files);
      } else {
        result = await deleteFilesPermanently(files);
      }
      if (result.failed.isNotEmpty) {
        AppLog.user(
          LogTag.io,
          'Moved ${result.succeeded.length} of ${files.length} file(s) to Bin',
          level: LogLevel.warn,
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Moved ${result.succeeded.length} file(s) to Bin',
        );
      }
      return result;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Move to Bin failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return FileDeleteResult.allFailed(files);
    }
  }

  @override
  Future<FileDeleteResult> deleteFilesPermanently(List<String> files) async {
    final succeeded = <String>[];
    final failed = <String>[];
    for (final file in files) {
      try {
        bool ok;
        if (kIsWeb) {
          ok = await WebImageUtils.deleteFile(file);
        } else if (Platform.isAndroid) {
          ok = await SafHelper.deleteFile(file);
        } else {
          final f = File(file);
          if (await f.exists()) {
            await f.delete();
            ok = true;
          } else {
            ok = false;
          }
        }
        if (ok) {
          succeeded.add(file);
        } else {
          failed.add(file);
        }
      } catch (e, st) {
        AppLog.user(
          LogTag.io,
          'Could not permanently delete "${p.basename(file)}"',
          level: LogLevel.error,
          error: e,
          stackTrace: st,
        );
        failed.add(file);
      }
    }
    if (failed.isNotEmpty) {
      AppLog.user(
        LogTag.io,
        'Permanently deleted ${succeeded.length} of ${files.length} file(s)',
        level: LogLevel.warn,
      );
    } else {
      AppLog.user(
        LogTag.io,
        'Permanently deleted ${succeeded.length} file(s)',
      );
    }
    return FileDeleteResult(succeeded: succeeded, failed: failed);
  }

  @override
  Future<String?> renameFile(String path, String newName) async {
    try {
      String? renamedPath;
      if (kIsWeb) {
        renamedPath = null;
      } else if (Platform.isAndroid) {
        renamedPath = await SafHelper.renameFile(path, newName);
      } else {
        final file = File(path);
        if (await file.exists()) {
          final dir = file.parent.path;
          final target = p.join(dir, newName);
          // Never overwrite an existing file with the same name (case-insensitive on Windows/macOS).
          final isSameFile = p.normalize(target).toLowerCase() == p.normalize(file.path).toLowerCase();
          if (!isSameFile && await File(target).exists()) {
            AppLog.user(
              LogTag.io,
              'Rename blocked: "$newName" already exists',
              level: LogLevel.warn,
            );
            return null;
          }
          final renamed = await file.rename(target);
          renamedPath = renamed.path;
        }
      }
      if (renamedPath != null) {
        AppLog.user(
          LogTag.io,
          'Renamed "${p.basename(path)}" to "$newName"',
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Could not rename "${p.basename(path)}" to "$newName"',
          level: LogLevel.warn,
        );
      }
      return renamedPath;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Rename to "$newName" failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return null;
  }

  @override
  Future<bool> updateModifiedDate(String path, DateTime newDate) async {
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = false;
      } else if (Platform.isAndroid) {
        ok = await SafHelper.updateModifiedDate(path, newDate);
      } else {
        final file = File(path);
        if (await file.exists()) {
          await file.setLastModified(newDate);
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(
          LogTag.io,
          'Updated modified date for "${p.basename(path)}"',
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Could not update modified date for "${p.basename(path)}"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Updating modified date failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return false;
  }

  @override
  Future<bool> removeExifData(String path) async {
    try {
      bool ok = false;
      if (kIsWeb) {
        ok = false;
      } else if (path.startsWith('content://')) {
        // SAF URIs must be cleaned through SafHelper (parent folder tree URI needed for writing).
        ok = await SafHelper.removeExifData(path);
      } else {
        final rawBytes = await readFile(path);
        if (rawBytes != null) {
          final ext = p.extension(path).replaceFirst('.', '');
          final cleanedBytes = ExifCleaner.stripMetadata(rawBytes, ext);

          final file = File(path);
          if (await file.exists()) {
            await file.writeAsBytes(cleanedBytes, flush: true);
            ok = true;
          }
        }
      }
      if (ok) {
        AppLog.user(
          LogTag.io,
          'Removed metadata from "${p.basename(path)}"',
        );
      } else {
        AppLog.user(
          LogTag.io,
          'Could not remove metadata from "${p.basename(path)}"',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Removing metadata failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return false;
  }

  @override
  Future<List<String>> listNonImageFiles(String folderPath) async {
    if (folderPath.isEmpty || kIsWeb) return [];
    try {
      if (Platform.isAndroid && folderPath.startsWith('content://')) {
        return await SafHelper.listNonImageFiles(folderPath);
      }
      final dir = Directory(folderPath);
      if (!await dir.exists()) return [];
      final List<String> nonImages = [];
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          final lower = entity.path.toLowerCase();
          final isImage = lower.endsWith('.png') ||
              lower.endsWith('.jpg') ||
              lower.endsWith('.jpeg') ||
              lower.endsWith('.webp');
          if (!isImage) {
            nonImages.add(p.relative(entity.path, from: folderPath));
          }
        }
      }
      return nonImages;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Loading non-image files failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
      return [];
    }
  }

  @override
  Future<bool> openInFileManager(String folderPath) async {
    if (folderPath.isEmpty || kIsWeb) return false;
    try {
      bool ok = false;
      if (Platform.isAndroid) {
        ok = await SafHelper.openInFileManager(folderPath);
      } else if (Platform.isWindows) {
        final normalized = folderPath.replaceAll('/', '\\');
        if (await Directory(normalized).exists()) {
          await Process.run('explorer.exe', [normalized]);
          ok = true;
        }
      } else if (Platform.isMacOS) {
        if (await Directory(folderPath).exists()) {
          await Process.run('open', [folderPath]);
          ok = true;
        }
      } else if (Platform.isLinux) {
        if (await Directory(folderPath).exists()) {
          await Process.run('xdg-open', [folderPath]);
          ok = true;
        }
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Opened folder in file manager');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not open folder in file manager',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Opening folder in file manager failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return false;
  }

  @override
  Future<bool> openImageWith(String imagePath) async {
    if (imagePath.isEmpty || kIsWeb) return false;
    try {
      bool ok = false;
      if (Platform.isAndroid) {
        ok = await SafHelper.openImageWith(imagePath);
      } else if (Platform.isWindows) {
        const winChannel = MethodChannel('com.snapgrove.organizer/windows_utils');
        final res = await winChannel.invokeMethod<bool>('openWith', {
          'path': imagePath,
        });
        ok = res ?? false;
      } else if (Platform.isMacOS) {
        await Process.run('open', [imagePath]);
        ok = true;
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [imagePath]);
        ok = true;
      }
      if (ok) {
        AppLog.user(LogTag.io, 'Opened image with system handler');
      } else {
        AppLog.user(
          LogTag.io,
          'Could not open image with system handler',
          level: LogLevel.warn,
        );
      }
      return ok;
    } catch (e, st) {
      AppLog.user(
        LogTag.io,
        'Opening image with system handler failed',
        level: LogLevel.error,
        error: e,
        stackTrace: st,
      );
    }
    return false;
  }

  @override
  Stream<FileSystemEvent>? watchDirectory(String path, {bool recursive = false}) {
    if (kIsWeb || Platform.isAndroid || path.isEmpty) return null;
    try {
      final dir = Directory(path);
      if (dir.existsSync()) {
        return dir.watch(recursive: recursive);
      }
    } catch (e, st) {
      if (kDebugMode) {
        AppLog.io('watchDirectory failed', level: LogLevel.error, error: e, stackTrace: st);
      }
    }
    return null;
  }
}
