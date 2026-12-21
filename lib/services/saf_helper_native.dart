import '../models/file_delete_result.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';
import 'bin_service.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:saf_util/saf_util.dart';
import 'package:saf_stream/saf_stream.dart';
import 'exif_cleaner.dart';

class SafHelper {
  static final _safStream = SafStream();
  static final _binService = BinService();
  static const _channel = MethodChannel('com.snapgrove.organizer/saf_utils');
  
  // Simple in-memory cache for thumbnails to avoid redundant bridge calls
  static final Map<String, Uint8List> _thumbnailCache = {};
  static final List<String> _cacheOrder = [];
  static const int _maxCacheSize = 500;

  // In-memory SAF stat and parent URI caches populated during directory listings
  static final Map<String, ({DateTime? modified, int? size})> _statCache = {};
  static final Map<String, String> _parentUriCache = {};

  /// Returns the cached modified date and byte size for a SAF URI, if known.
  static ({DateTime? modified, int? size})? getCachedStat(String uri) => _statCache[uri];

  /// Clears the in-memory SAF stat cache.
  static void clearStatCache() => _statCache.clear();

  /// Returns the modified date for a SAF file URI, checking [_statCache] first
  /// and falling back to [SafUtil.stat].
  static Future<DateTime?> getFileModifiedDate(String uri) async {
    final cached = _statCache[uri];
    if (cached?.modified != null) return cached!.modified;
    try {
      final doc = await SafUtil().stat(uri, false);
      if (doc != null) {
        final mod = doc.lastModified > 0
            ? DateTime.fromMillisecondsSinceEpoch(doc.lastModified)
            : null;
        final size = doc.length >= 0 ? doc.length : null;
        _statCache[uri] = (modified: mod, size: size);
        return mod;
      }
    } catch (_) {}
    return null;
  }

  static Future<List<String>> listImages(
    String uri, {
    bool includeSubfolders = false,
    int maxDepth = 10,
  }) async {
    try {
      final List<String> result = [];
      final Set<String> visitedDirs = {};

      Future<void> scanDir(String dirUri, int depth) async {
        if (!visitedDirs.add(dirUri)) return;
        final contents = await SafUtil().list(dirUri);
        final subdirs = <dynamic>[];
        for (final f in contents) {
          if (!f.isDir) {
            final name = f.name.toLowerCase();
            if (name.endsWith('.png') ||
                name.endsWith('.jpg') ||
                name.endsWith('.jpeg') ||
                name.endsWith('.webp')) {
              _statCache[f.uri] = (
                modified: f.lastModified > 0
                    ? DateTime.fromMillisecondsSinceEpoch(f.lastModified)
                    : null,
                size: f.length >= 0 ? f.length : null,
              );
              _parentUriCache[f.uri] = dirUri;
              result.add(f.uri);
            }
          } else if (includeSubfolders && depth < maxDepth) {
            subdirs.add(f);
          }
        }
        if (includeSubfolders && depth < maxDepth) {
          for (final sub in subdirs) {
            try {
              await scanDir(sub.uri, depth + 1);
            } catch (_) {}
          }
        }
      }

      await scanDir(uri, 0);
      return result;
    } catch (e) {
      debugPrint('SAF Error: listImages failed: $e');
      return [];
    }
  }

  /// Calls native Android to get a high-performance thumbnail
  static Future<Uint8List?> getThumbnail(String uri, {int width = 300, int height = 400}) async {
    // Check memory cache first
    if (_thumbnailCache.containsKey(uri)) {
      _touchCache(uri);
      return _thumbnailCache[uri];
    }

    try {
      final Uint8List? bytes = await _channel.invokeMethod('getThumbnail', {
        'uri': uri,
        'width': width,
        'height': height,
      });
      
      if (bytes != null) {
        _addToCache(uri, bytes);
      }
      return bytes;
    } catch (e) {
      debugPrint('SAF Error: Native thumbnail failed for $uri: $e');
      return null;
    }
  }

  static void _touchCache(String uri) {
    _cacheOrder.remove(uri);
    _cacheOrder.add(uri);
  }

  static void _addToCache(String uri, Uint8List bytes) {
    if (_cacheOrder.length >= _maxCacheSize) {
      final oldest = _cacheOrder.removeAt(0);
      _thumbnailCache.remove(oldest);
    }
    _thumbnailCache[uri] = bytes;
    _cacheOrder.add(uri);
  }

  static Future<Uint8List?> readFile(String uri) async {
    try {
      return await _safStream.readFileBytes(uri);
    } catch (e) {
      debugPrint('SAF Error: readFile failed: $e');
      return null;
    }
  }

  static Future<List<String>> listSubfolders(String uri) async {
    try {
      final contents = await SafUtil().list(uri);
      return contents
          .where((f) => f.isDir)
          .map((f) => f.name)
          .toList()
        ..sort();
    } catch (e) {
      debugPrint('SAF Error: listSubfolders failed: $e');
      return [];
    }
  }

  static Future<bool> createSubfolder(String parentUri, String name) async {
    try {
      await SafUtil().mkdirp(parentUri, [name]);
      return true;
    } catch (e) {
      debugPrint('SAF Error: createSubfolder failed: $e');
      return false;
    }
  }

  static String _generateUniqueName(Set<String> existingNames, String originalName) {
    final lastDot = originalName.lastIndexOf('.');
    final baseName = lastDot != -1 ? originalName.substring(0, lastDot) : originalName;
    final ext = lastDot != -1 ? originalName.substring(lastDot) : '';

    String candidate = originalName;
    int counter = 1;
    while (existingNames.contains(candidate.toLowerCase())) {
      candidate = '$baseName ($counter)$ext';
      counter++;
    }
    return candidate;
  }

  static Future<MoveResult> moveFilesToFolder(String parentUri, String folderName, List<String> files) async {
    try {
      final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
      final destUri = isMovingToRoot ? parentUri : (await SafUtil().mkdirp(parentUri, folderName.split('/'))).uri;
      
      // Query destination folder once for batch collision checking
      Set<String> existingNames = {};
      try {
        final contents = await SafUtil().list(destUri);
        existingNames = contents.map((f) => f.name.toLowerCase()).toSet();
      } catch (_) {}

      final List<MoveRecord> succeeded = [];
      final List<String> failed = [];

      for (final fileUri in files) {
        try {
          final originalName = Uri.decodeFull(fileUri).split('/').last.split('%2F').last;

          // Check if file is already in destination folder (Pillar 4)
          final currentFolder = _extractSubfolderFromUri(parentUri, fileUri);
          final isAlreadyInDest = isMovingToRoot
              ? (currentFolder == null || currentFolder.isEmpty)
              : (currentFolder != null && currentFolder.toLowerCase() == folderName.toLowerCase());

          if (isAlreadyInDest) {
            succeeded.add(MoveRecord(
              originalSource: fileUri,
              exactDestination: fileUri,
              targetFolder: folderName,
              timestamp: DateTime.now(),
            ));
            continue;
          }

          final uniqueName = _generateUniqueName(existingNames, originalName);
          existingNames.add(uniqueName.toLowerCase());

          // Determine the source parent URI (prefer cached parentUri before mkdirp fallback)
          String sourceParentUri = _parentUriCache[fileUri] ?? parentUri;
          if (!_parentUriCache.containsKey(fileUri) &&
              currentFolder != null &&
              currentFolder.isNotEmpty) {
            try {
              sourceParentUri = (await SafUtil().mkdirp(parentUri, currentFolder.split('/'))).uri;
            } catch (_) {}
          }

          bool moved = false;
          dynamic movedDoc;
          try {
            movedDoc = await SafUtil().moveTo(fileUri, false, sourceParentUri, destUri);
            moved = true;
          } catch (_) {
            moved = false;
          }

          if (moved && movedDoc != null) {
            String finalDocUri = movedDoc.uri;
            if (uniqueName != originalName) {
              try {
                final renamed = await SafUtil().rename(movedDoc.uri, false, uniqueName);
                finalDocUri = renamed.uri;
              } catch (e) {
                debugPrint('SAF Warning: rename at destination failed for ${movedDoc.uri}: $e');
              }
            }
            _parentUriCache[finalDocUri] = destUri;
            succeeded.add(MoveRecord(
              originalSource: fileUri,
              exactDestination: finalDocUri,
              targetFolder: folderName,
              timestamp: DateTime.now(),
            ));
          } else {
            try {
              final copiedDoc = await SafUtil().copyTo(fileUri, false, destUri);
              String targetDocUri = copiedDoc.uri;
              if (uniqueName != originalName) {
                try {
                  final renamedDoc = await SafUtil().rename(copiedDoc.uri, false, uniqueName);
                  targetDocUri = renamedDoc.uri;
                } catch (_) {}
              }

              final destExists = await SafUtil().exists(targetDocUri, false);
              if (destExists) {
                await SafUtil().delete(fileUri, false);
                _parentUriCache[targetDocUri] = destUri;
                succeeded.add(MoveRecord(
                  originalSource: fileUri,
                  exactDestination: targetDocUri,
                  targetFolder: folderName,
                  timestamp: DateTime.now(),
                ));
              } else {
                debugPrint('SAF Error: fallback copyTo verification failed for $fileUri');
                failed.add(fileUri);
              }
            } catch (e) {
              debugPrint('SAF Error: copy+delete fallback failed for $fileUri: $e');
              failed.add(fileUri);
            }
          }
        } catch (e) {
          debugPrint('SAF Error: moveFilesToFolder single file failed for $fileUri: $e');
          failed.add(fileUri);
        }
      }
      return MoveResult(succeededRecords: succeeded, failedSources: failed);
    } catch (e) {
      debugPrint('SAF Error: moveFilesToFolder failed: $e');
      return MoveResult(succeededRecords: [], failedSources: files);
    }
  }

  static Future<bool> undoMoveFiles(String parentUri, String folderName, List<String> files, {List<MoveRecord>? records}) async {
    try {
      final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
      int restoredCount = 0;

      if (records != null && records.isNotEmpty) {
        // Exact Transaction Journal Undo (Pillar 5): Invert exactDestination -> originalSource directly!
        final Map<String, Set<String>> destNamesCache = {};
        final Map<String, String> folderUriCache = {};

        Future<String> resolveFolderUri(String relPath) async {
          if (relPath.isEmpty || relPath == 'ROOT') return parentUri;
          if (folderUriCache.containsKey(relPath)) return folderUriCache[relPath]!;
          final segs = relPath.split('/').where((s) => s.isNotEmpty).toList();
          if (segs.isEmpty) return parentUri;
          final resolved = (await SafUtil().mkdirp(parentUri, segs)).uri;
          folderUriCache[relPath] = resolved;
          return resolved;
        }

        for (final record in records) {
          try {
            final currentDocUri = record.exactDestination;
            final originalFileUri = record.originalSource;
            if (currentDocUri == originalFileUri) {
              restoredCount++;
              continue;
            }

            final String currentFolderUri = _parentUriCache[currentDocUri] ??
                (isMovingToRoot
                    ? parentUri
                    : await resolveFolderUri(folderName));
            final originalSubfolder = _extractSubfolderFromUri(parentUri, originalFileUri);
            if (isMovingToRoot && (originalSubfolder == null || originalSubfolder.isEmpty)) {
              continue;
            }
            final String originalFolderUri = _parentUriCache[originalFileUri] ??
                ((originalSubfolder != null && originalSubfolder.isNotEmpty)
                    ? await resolveFolderUri(originalSubfolder)
                    : parentUri);

            if (currentFolderUri == originalFolderUri) {
              restoredCount++;
              continue;
            }

            // Collision & original-name check at originalFolderUri
            final destNames = destNamesCache.putIfAbsent(originalFolderUri, () => <String>{});
            if (destNames.isEmpty) {
              try {
                final destContents = await SafUtil().list(originalFolderUri);
                destNames.addAll(destContents.map((f) => f.name.toLowerCase()));
              } catch (_) {}
            }

            final desiredOriginalName = _extractFileNameFromUri(originalFileUri);
            final currentName = _extractFileNameFromUri(currentDocUri);
            String targetName = currentName.isNotEmpty ? currentName : desiredOriginalName;
            if (desiredOriginalName.isNotEmpty) {
              targetName = _generateUniqueName(destNames, desiredOriginalName);
              destNames.add(targetName.toLowerCase());
            }

            // Move back to the original folder FIRST, then restore the original name there.
            // Renaming before moving can collide with a same-named file still in the moved-to folder.
            bool restored = false;
            String movedDocUri = currentDocUri;
            try {
              final movedDoc = await SafUtil().moveTo(currentDocUri, false, currentFolderUri, originalFolderUri);
              movedDocUri = movedDoc.uri;
              restored = true;
            } catch (_) {
              try {
                final copied = await SafUtil().copyTo(currentDocUri, false, originalFolderUri);
                final existsAtDest = await SafUtil().exists(copied.uri, false);
                if (existsAtDest) {
                  await SafUtil().delete(currentDocUri, false);
                  movedDocUri = copied.uri;
                  restored = true;
                }
              } catch (e) {
                debugPrint('SAF Error: exact undo move copy+delete failed for $currentDocUri: $e');
              }
            }

            String finalRestoredUri = movedDocUri;
            if (restored && targetName.isNotEmpty && targetName != _extractFileNameFromUri(movedDocUri)) {
              try {
                final renamed = await SafUtil().rename(movedDocUri, false, targetName);
                finalRestoredUri = renamed.uri;
              } catch (e) {
                debugPrint('SAF Warning: undo rename at original folder failed for $movedDocUri: $e');
              }
            }

            if (restored) {
              _parentUriCache[finalRestoredUri] = originalFolderUri;
              restoredCount++;
            }
          } catch (e) {
            debugPrint('SAF Error: undo single record failed: $e');
          }
        }
        return restoredCount > 0 || records.isEmpty;
      }

      for (final fileUri in files) {
        final originalName = _extractFileNameFromUri(fileUri);

        // If the file was moved to ROOT, it now resides in parentUri and needs to be moved back to its original subfolder.
        // If the file was moved to a folder, it now resides in that folder and needs to be moved back to its original subfolder or parentUri.
        String sourceFolderUri;
        String destFolderUri;

        if (isMovingToRoot) {
          sourceFolderUri = parentUri;
          final cachedOrigParent = _parentUriCache[fileUri];
          if (cachedOrigParent != null) {
            destFolderUri = cachedOrigParent;
          } else {
            final originalFolder = _extractSubfolderFromUri(parentUri, fileUri);
            if (originalFolder == null || originalFolder.isEmpty) continue;
            final segs = originalFolder.split('/').where((s) => s.isNotEmpty).toList();
            destFolderUri = segs.isEmpty ? parentUri : (await SafUtil().mkdirp(parentUri, segs)).uri;
          }
        } else {
          final srcSegs = folderName.split('/').where((s) => s.isNotEmpty).toList();
          sourceFolderUri = srcSegs.isEmpty ? parentUri : (await SafUtil().mkdirp(parentUri, srcSegs)).uri;
          final cachedOrigParent = _parentUriCache[fileUri];
          if (cachedOrigParent != null) {
            destFolderUri = cachedOrigParent;
          } else {
            final originalFolder = _extractSubfolderFromUri(parentUri, fileUri);
            if (originalFolder != null && originalFolder.isNotEmpty) {
              final dstSegs = originalFolder.split('/').where((s) => s.isNotEmpty).toList();
              destFolderUri = dstSegs.isEmpty ? parentUri : (await SafUtil().mkdirp(parentUri, dstSegs)).uri;
            } else {
              destFolderUri = parentUri;
            }
          }
        }

        // Query source folder for the file
        List<dynamic> sourceContents = [];
        try {
          sourceContents = await SafUtil().list(sourceFolderUri);
        } catch (e) {
          debugPrint('SAF Error: list sourceFolderUri failed during undo: $e');
        }

        // Query destination folder for collision checking
        Set<String> destExistingNames = {};
        try {
          final destContents = await SafUtil().list(destFolderUri);
          destExistingNames = destContents.map((f) => f.name.toLowerCase()).toSet();
        } catch (_) {}

        // Find the actual existing file in source folder
        dynamic matchingDoc;
        for (final doc in sourceContents) {
          if (!doc.isDir && doc.name.toLowerCase() == originalName.toLowerCase()) {
            matchingDoc = doc;
            break;
          }
        }
        if (matchingDoc == null) {
          final dotIdx = originalName.lastIndexOf('.');
          final baseName = dotIdx != -1 ? originalName.substring(0, dotIdx) : originalName;
          final ext = dotIdx != -1 ? originalName.substring(dotIdx) : '';
          for (final doc in sourceContents) {
            if (!doc.isDir &&
                doc.name.toLowerCase().startsWith(baseName.toLowerCase()) &&
                doc.name.toLowerCase().endsWith(ext.toLowerCase())) {
              matchingDoc = doc;
              break;
            }
          }
        }

        final docUri = matchingDoc?.uri ?? fileUri;
        final currentName = matchingDoc?.name ?? originalName;
        final uniqueName = _generateUniqueName(destExistingNames, originalName);
        destExistingNames.add(uniqueName.toLowerCase());

        // Move the file out of the moved-to folder FIRST, then rename it in its original folder.
        bool restored = false;
        String movedFileUri = docUri;
        try {
          final movedDoc = await SafUtil().moveTo(docUri, false, sourceFolderUri, destFolderUri);
          movedFileUri = movedDoc.uri;
          restored = true;
        } catch (_) {
          restored = false;
        }

        if (!restored) {
          try {
            final copiedDoc = await SafUtil().copyTo(docUri, false, destFolderUri);
            await SafUtil().delete(docUri, false);
            movedFileUri = copiedDoc.uri;
            restored = true;
          } catch (e) {
            debugPrint('SAF Error: undo move copy+delete failed for $docUri: $e');
          }
        }

        String finalRestoredUri = movedFileUri;
        if (restored && uniqueName != currentName) {
          try {
            final renamed = await SafUtil().rename(movedFileUri, false, uniqueName);
            finalRestoredUri = renamed.uri;
          } catch (e) {
            debugPrint('SAF Warning: legacy undo rename failed for $movedFileUri: $e');
          }
        }

        if (restored) {
          _parentUriCache[finalRestoredUri] = destFolderUri;
          restoredCount++;
        }
      }
      return restoredCount > 0 || files.isEmpty;
    } catch (e) {
      debugPrint('SAF Error: undoMoveFiles failed: $e');
      return false;
    }
  }

  static String _safeDecodeUri(String uri) {
    try {
      return Uri.decodeFull(uri);
    } catch (_) {
      return uri
          .replaceAll('%2F', '/')
          .replaceAll('%2f', '/')
          .replaceAll('%3A', ':')
          .replaceAll('%3a', ':')
          .replaceAll('%20', ' ');
    }
  }

  static String _extractFileNameFromUri(String uri) {
    final clean = _safeDecodeUri(uri).split('?').first;
    final slashIdx = clean.lastIndexOf('/');
    final colonIdx = clean.lastIndexOf(':');
    final idx = slashIdx > colonIdx ? slashIdx : colonIdx;
    return idx != -1 ? clean.substring(idx + 1) : clean;
  }

  static String? _extractSubfolderFromUri(String rootPath, String filePath) {
    if (filePath.isEmpty) return null;
    try {
      final decodedFile = _safeDecodeUri(filePath).split('?').first;
      final docMarkerIdx = decodedFile.lastIndexOf('/document/');
      if (docMarkerIdx != -1) {
        final docId = decodedFile.substring(docMarkerIdx + '/document/'.length);
        final lastSlash = docId.lastIndexOf('/');
        if (lastSlash != -1) {
          final docParentId = docId.substring(0, lastSlash);
          if (rootPath.isNotEmpty) {
            final decodedRoot = _safeDecodeUri(rootPath).split('?').first;
            final treeMarkerIdx = decodedRoot.lastIndexOf('/tree/');
            final rootIdRaw = treeMarkerIdx != -1
                ? decodedRoot.substring(treeMarkerIdx + '/tree/'.length).split('/document/').first
                : decodedRoot;
            final rootId = rootIdRaw.replaceAll(RegExp(r'/+$'), '');
            final lowerDoc = docParentId.toLowerCase();
            final lowerRoot = rootId.toLowerCase();
            // Require a path boundary so "Art2" is never treated as a subfolder of "Art".
            if (lowerDoc == lowerRoot || lowerDoc.startsWith('$lowerRoot/')) {
              final rel = docParentId.substring(rootId.length).replaceAll(RegExp(r'^/+|/+$'), '');
              return rel.isEmpty ? null : rel;
            }
            // Document belongs to a sibling tree (e.g. "Art2" while root is "Art").
            return null;
          }
        }
      }

      // Fallback for non-standard provider URIs
      final parts = decodedFile.split('/');
      if (parts.length >= 2) {
        final parentPart = parts[parts.length - 2].split(':').last.trim();
        String rootName = '';
        if (rootPath.isNotEmpty) {
          final decodedRoot = _safeDecodeUri(rootPath).split('?').first;
          final lastSlash = decodedRoot.lastIndexOf('/');
          final lastColon = decodedRoot.lastIndexOf(':');
          if (lastSlash != -1 || lastColon != -1) {
            final splitPoint = lastColon > lastSlash ? lastColon : lastSlash;
            rootName = decodedRoot.substring(splitPoint + 1).trim();
          }
        }
        if (parentPart.isNotEmpty &&
            parentPart != 'document' &&
            parentPart != 'tree' &&
            parentPart.toLowerCase() != rootName.toLowerCase()) {
          return parentPart;
        }
      }
    } catch (_) {}
    return null;
  }

  static String _extractCleanFolderName(String uri) {
    if (uri.isEmpty) return 'Screenshots';
    try {
      final decoded = Uri.decodeFull(uri).split('?').first;
      final lastSlash = decoded.lastIndexOf('/');
      final lastColon = decoded.lastIndexOf(':');
      String name = decoded;
      if (lastSlash != -1 || lastColon != -1) {
        final splitPoint = lastColon > lastSlash ? lastColon : lastSlash;
        name = decoded.substring(splitPoint + 1);
      }
      name = name.replaceAll(RegExp(r'[\/:*?"<>|]'), '_').trim();
      if (name.isNotEmpty && name != 'tree' && name != 'document') {
        return name;
      }
    } catch (_) {}
    return 'Screenshots';
  }

  static String _extractFileFolder(String fileUri, String defaultParentUri) {
    try {
      final decoded = Uri.decodeFull(fileUri).split('?').first;
      final parts = decoded.split('/');
      if (parts.length >= 2) {
        String parentPart = parts[parts.length - 2];
        if (parentPart.contains(':')) {
          parentPart = parentPart.split(':').last;
        }
        parentPart = parentPart.replaceAll(RegExp(r'[\/:*?"<>|]'), '_').trim();
        if (parentPart.isNotEmpty && parentPart != 'document' && parentPart != 'tree') {
          return parentPart;
        }
      }
    } catch (_) {}
    return _extractCleanFolderName(defaultParentUri);
  }

  static String _extractCleanFileName(String fileUri) {
    try {
      final decoded = Uri.decodeFull(fileUri).split('?').first;
      final lastSlash = decoded.lastIndexOf('/');
      final lastColon = decoded.lastIndexOf(':');
      String name = decoded;
      if (lastSlash != -1 || lastColon != -1) {
        final splitPoint = lastColon > lastSlash ? lastColon : lastSlash;
        name = decoded.substring(splitPoint + 1);
      }
      name = name.replaceAll(RegExp(r'[\/:*?"<>|]'), '_').trim();
      if (name.isNotEmpty) return name;
    } catch (_) {}
    return 'image.png';
  }

  static String _generateUniqueBinFileName(Directory dir, String originalName) {
    final lastDot = originalName.lastIndexOf('.');
    final baseName = lastDot != -1 ? originalName.substring(0, lastDot) : originalName;
    final ext = lastDot != -1 ? originalName.substring(lastDot) : '';

    String candidate = '$originalName.sgbin';
    int counter = 1;
    while (File('${dir.path}/$candidate').existsSync()) {
      candidate = '$baseName ($counter)$ext.sgbin';
      counter++;
    }
    return candidate;
  }

  static Future<Directory> _getAndroidBinDir(String folderName) async {
    final baseDir = await _binService.getBinRootDirectory();
    final folderClean = folderName.replaceAll(RegExp(r'[\/:*?"<>|]'), '_').trim();
    final effectiveFolder = folderClean.isEmpty ? 'Screenshots' : folderClean;
    final targetFolder = Directory('${baseDir.path}/$effectiveFolder');
    if (!await targetFolder.exists()) {
      await targetFolder.create(recursive: true);
    }
    return targetFolder;
  }



  static Future<FileDeleteResult> moveToBin(String parentUri, List<String> files) async {
    final succeeded = <String>[];
    final failed = <String>[];
    if (files.isEmpty) return const FileDeleteResult();
    try {
      for (final fileUri in files) {
        try {
          final originalName = _extractCleanFileName(fileUri);
          final relativePath = _extractSubfolderFromUri(parentUri, fileUri);
          final folderName = (relativePath != null && relativePath.isNotEmpty)
              ? relativePath.split('/').last
              : _extractFileFolder(fileUri, parentUri);
          final parentBreadcrumb = _extractCleanFolderName(parentUri);
          final targetBinDir = await _getAndroidBinDir(folderName);
          final binFileName = _generateUniqueBinFileName(targetBinDir, originalName);

          final bytes = await _safStream.readFileBytes(fileUri);
          if (bytes.isNotEmpty) {
            final altered = BinService.alterBytesV2(
              originalBytes: bytes,
              originalName: originalName,
              folderName: folderName,
              relativePath: relativePath,
              parentBreadcrumb: parentBreadcrumb,
              originUri: fileUri,
            );
            final destFile = File('${targetBinDir.path}/$binFileName');
            await destFile.writeAsBytes(altered, flush: true);

            // Verify the encrypted bin file was safely written to disk before deleting source
            if (await destFile.exists() && (await destFile.length()) >= bytes.length) {
              try {
                await SafUtil().delete(fileUri, false);
                succeeded.add(fileUri);
              } catch (e) {
                debugPrint('SAF Error: bin saved but source delete failed for $fileUri: $e');
                failed.add(fileUri);
              }
            } else {
              debugPrint('SAF Warning: Dest bin file verification failed for $binFileName. Preserving original file $fileUri');
              failed.add(fileUri);
            }
          } else {
            debugPrint('SAF Warning: readFileBytes returned empty bytes for $fileUri. Preserving original file.');
            failed.add(fileUri);
          }
        } catch (e) {
          debugPrint('SAF Error: moveToBin failed for $fileUri: $e');
          failed.add(fileUri);
        }
      }
      return FileDeleteResult(succeeded: succeeded, failed: failed);
    } catch (e) {
      debugPrint('SAF Error: moveToBin overall failed: $e');
      for (final fileUri in files) {
        if (!succeeded.contains(fileUri) && !failed.contains(fileUri)) {
          failed.add(fileUri);
        }
      }
      return FileDeleteResult(succeeded: succeeded, failed: failed);
    }
  }

  static Future<bool> deleteFile(String uri) async {
    try {
      await SafUtil().delete(uri, false);
      return true;
    } catch (e) {
      debugPrint('SAF Error: deleteFile failed: $e');
      return false;
    }
  }

  static Future<String?> renameFile(String uri, String newName) async {
    try {
      final doc = await SafUtil().rename(uri, false, newName);
      return doc.uri;
    } catch (e) {
      debugPrint('SAF Error: renameFile failed: $e');
      return null;
    }
  }

  static Future<bool> updateModifiedDate(String uri, DateTime newDate) async {
    // SAF doesn't easily allow overriding native filesystem modified timestamp directly
    return true;
  }

  static Future<bool> removeExifData(String uri) async {
    try {
      // Read + clean exactly once, then overwrite the existing document via its content URI.
      // (writeFileBytes expects a tree/folder URI; passing the file's own URI silently failed.)
      final bytes = await _safStream.readFileBytes(uri);
      final fileName = _extractFileNameFromUri(uri);
      final dotIdx = fileName.lastIndexOf('.');
      final ext = dotIdx != -1 ? fileName.substring(dotIdx + 1).toLowerCase() : 'jpg';
      final cleaned = ExifCleaner.stripMetadata(bytes, ext);
      final ok = await _channel.invokeMethod('writeBytesToUri', {
        'uri': uri,
        'data': cleaned,
      });
      return ok == true;
    } catch (e) {
      debugPrint('SAF Error: removeExifData failed: $e');
      return false;
    }
  }

  static Future<FolderNode?> getFolderTree(String rootUri, {int maxDepth = 3}) async {
    try {
      Future<FolderNode> scanNode(
        String currentUri,
        String currentName,
        String relPath,
        int depth, {
        DateTime? modifiedDate,
      }) async {
        final contents = await SafUtil().list(currentUri);
        int directCount = 0;
        final List<FolderNode> children = [];

        for (final item in contents) {
          if (item.isDir) {
            if (depth < maxDepth) {
              final childRel = relPath.isEmpty ? item.name : '$relPath/${item.name}';
              final childMod = item.lastModified > 0
                  ? DateTime.fromMillisecondsSinceEpoch(item.lastModified)
                  : null;
              if (childMod != null) {
                _statCache[item.uri] = (modified: childMod, size: null);
              }
              final childNode = await scanNode(
                item.uri,
                item.name,
                childRel,
                depth + 1,
                modifiedDate: childMod,
              );
              children.add(childNode);
            }
          } else {
            final lower = item.name.toLowerCase();
            if (lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.webp')) {
              directCount++;
            }
          }
        }

        children.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        int total = directCount;
        for (final c in children) {
          total += c.totalImageCount;
        }

        return FolderNode(
          name: currentName,
          path: currentUri,
          relPath: relPath,
          children: children,
          directImageCount: directCount,
          totalImageCount: total,
          modifiedDate: modifiedDate,
        );
      }

      final rootCleanName = _extractCleanFolderName(rootUri);
      return await scanNode(rootUri, rootCleanName, '', 0);
    } catch (e) {
      debugPrint('SAF Error: getFolderTree failed: $e');
      return null;
    }
  }

  static Future<bool> createNestedFolder(String parentUri, String folderName) async {
    try {
      final segments = folderName.split('/').where((s) => s.trim().isNotEmpty).toList();
      await SafUtil().mkdirp(parentUri, segments);
      return true;
    } catch (e) {
      debugPrint('SAF Error: createNestedFolder failed: $e');
      return false;
    }
  }

  static Future<bool> renameFolderNode(String currentUri, String newName) async {
    try {
      await SafUtil().rename(currentUri, true, newName);
      return true;
    } catch (e) {
      debugPrint('SAF Error: renameFolderNode failed: $e');
      return false;
    }
  }

  static Future<bool> deleteFolderNode(String folderUri) async {
    try {
      await SafUtil().delete(folderUri, true);
      return true;
    } catch (e) {
      debugPrint('SAF Error: deleteFolderNode failed: $e');
      return false;
    }
  }

  /// Lists all non-image file names (relative paths) recursively under [folderUri].
  static Future<List<String>> listNonImageFiles(
    String folderUri, {
    int maxDepth = 10,
  }) async {
    final List<String> nonImages = [];
    final Set<String> visitedDirs = {};

    Future<void> scan(String dirUri, String relPrefix, int depth) async {
      if (depth > maxDepth || !visitedDirs.add(dirUri)) return;
      final docs = await SafUtil().list(dirUri);
      for (final doc in docs) {
        if (doc.isDir) {
          final nextRel = relPrefix.isEmpty ? doc.name : '$relPrefix/${doc.name}';
          await scan(doc.uri, nextRel, depth + 1);
        } else {
          final lower = doc.name.toLowerCase();
          final isImage = lower.endsWith('.png') ||
              lower.endsWith('.jpg') ||
              lower.endsWith('.jpeg') ||
              lower.endsWith('.webp');
          if (!isImage) {
            nonImages.add(relPrefix.isEmpty ? doc.name : '$relPrefix/${doc.name}');
          }
        }
      }
    }

    try {
      await scan(folderUri, '', 0);
    } catch (e) {
      debugPrint('SAF Error: listNonImageFiles failed: $e');
    }
    return nonImages;
  }

  static Future<bool> openInFileManager(String folderUri) async {
    try {
      final res = await _channel.invokeMethod<bool>('openInFileManager', {
        'uri': folderUri,
      });
      return res ?? false;
    } catch (e) {
      debugPrint('SAF Error: openInFileManager failed: $e');
      return false;
    }
  }

  static Future<bool> openImageWith(String imagePath) async {
    try {
      final res = await _channel.invokeMethod<bool>('openWith', {
        'path': imagePath,
      });
      return res ?? false;
    } catch (e) {
      debugPrint('SAF Error: openImageWith failed: $e');
      return false;
    }
  }
}
