import '../models/file_delete_result.dart';
import '../models/folder_node.dart';
import '../models/move_transaction.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import '../core/app_log.dart';
import '../core/locator.dart';
import '../core/queue_utils.dart';
import '../services/feedback_service.dart';
import '../services/file_service.dart';
import '../services/storage_service.dart';
import '../services/settings_service.dart';

enum SortField {
  dateModified,
  name,
  size,
}

enum SortOrder {
  ascending,
  descending,
}

enum DustFadeKind { move, delete }

class GalleryViewModel extends ChangeNotifier {
  final String path;
  final FileService fileService;
  FileService get _fileService => fileService;
  
  List<String> _files = [];
  final Map<String, int> _pathToIndexMap = {};
  final Map<String, DateTime> _statDateCache = {};
  final Map<String, int> _statSizeCache = {};
  bool _isLoading = false;
  
  // Sorting state
  SortField _sortField = SortField.dateModified;
  SortOrder _sortOrder = SortOrder.descending;

  // Subfolders toggle state (in-memory per session, OFF by default)
  static bool _sessionIncludeSubfolders = false;
  @visibleForTesting
  static void resetSessionSettings() {
    _sessionIncludeSubfolders = false;
  }
  bool _includeSubfolders = _sessionIncludeSubfolders;

  // Selection state (path-based file identity)
  bool _isSelectionMode = false;
  final Set<String> _selectedPaths = {};
  String? _selectionAnchorPath;
  
  // Move transaction journal for exact undo
  List<MoveRecord> _lastMoveRecords = [];
  List<MoveRecord> get lastMoveRecords => List.unmodifiable(_lastMoveRecords);

  // Subfolders for chips
  List<String> _subfolders = [];
  FolderNode? _folderTree;

  // Folder / Tag sorting state
  String _folderSortOrder = 'name_asc';
  bool _isTagsLoading = false;

  // Live folder watching and lifecycle synchronization
  StreamSubscription<FileSystemEvent>? _watcherSubscription;
  Timer? _watcherDebounceTimer;
  AppLifecycleListener? _lifecycleListener;
  int _internalOperationCount = 0;
  int _scanGeneration = 0;
  bool get _isInternalFileOperation => _internalOperationCount > 0;
  void _beginInternalOperation() => _internalOperationCount++;
  void _endInternalOperation() {
    if (_internalOperationCount > 0) _internalOperationCount--;
  }
  bool _isDisposed = false;
  final Map<String, DustFadeKind> _fadingOutPaths = {};
  final Map<String, Timer> _dustFadeTimers = {};
  final Set<String> _restoringPaths = {};
  Duration dustFadeDuration = const Duration(milliseconds: 1000);
  FileDeleteResult? _lastDeleteResult;
  FileDeleteResult? get lastDeleteResult => _lastDeleteResult;

  DustFadeKind? fadingKindFor(String filePath) =>
      _fadingOutPaths[normalizePathKey(filePath)];
  bool isRestoringPath(String filePath) =>
      _restoringPaths.contains(normalizePathKey(filePath));
  bool get hasFadingOut => _fadingOutPaths.isNotEmpty;

  void _cancelDustFadeTimers([Iterable<String>? keys]) {
    if (keys == null) {
      for (final timer in _dustFadeTimers.values) {
        timer.cancel();
      }
      _dustFadeTimers.clear();
      _fadingOutPaths.clear();
      return;
    }
    for (final key in keys) {
      _dustFadeTimers.remove(key)?.cancel();
      _fadingOutPaths.remove(key);
    }
  }

  /// Starts the 1s dust-fade removal for [keys]. Timers are tracked so Undo or
  /// a folder reload can cancel them instead of hiding restored files again.
  void _startMoveDustFade(Set<String> keys) {
    if (keys.isEmpty) return;
    for (final key in keys) {
      _dustFadeTimers.remove(key)?.cancel();
      _fadingOutPaths[key] = DustFadeKind.move;
      _dustFadeTimers[key] = Timer(dustFadeDuration, () {
        _dustFadeTimers.remove(key);
        if (_isDisposed) return;
        if (_fadingOutPaths[key] != DustFadeKind.move) return;
        _fadingOutPaths.remove(key);
        _files.removeWhere((f) => normalizePathKey(f) == key);
        _rebuildPathIndexMap();
        _selectedPaths.remove(key);
        notifyListeners();
      });
    }
    notifyListeners();
  }

  GalleryViewModel({
    required this.path,
    required this.fileService,
  }) {
    try {
      _lifecycleListener = AppLifecycleListener(
        onResume: () async {
          await refreshLiveFiles();
        },
      );
    } catch (_) {
      // Handled in headless test environments where WidgetsBinding is not initialized
    }
  }

  List<String> get files => _files;
  bool get isLoading => _isLoading;
  SortField get sortField => _sortField;
  SortOrder get sortOrder => _sortOrder;
  bool get includeSubfolders => _includeSubfolders;
  
  // Selection getters
  bool get isSelectionMode => _isSelectionMode;
  Set<String> get selectedPaths => Set.unmodifiable(_selectedPaths);
  int get selectedCount => _selectedPaths.length;
  bool isPathSelected(String path) => _selectedPaths.contains(normalizePathKey(path));
  bool isSelected(int index) {
    if (index >= 0 && index < _files.length) {
      return isPathSelected(_files[index]);
    }
    return _selectedPaths.contains('#index_$index');
  }

  Set<int> get selectedIndices => {
        for (int i = 0; i < _files.length; i++)
          if (isPathSelected(_files[i])) i,
        for (final p in _selectedPaths)
          if (p.startsWith('#index_')) int.tryParse(p.substring(7)) ?? -1,
      }..remove(-1);
  
  // Subfolders getter
  List<String> get subfolders => _subfolders;
  FolderNode? get folderTree => _folderTree;
  String get folderSortOrder => _folderSortOrder;
  bool get isTagsLoading => _isTagsLoading;

  static String normalizePathKey(String filePath) {
    if (filePath.isEmpty) return filePath;
    if (kIsWeb || filePath.startsWith('content://')) {
      return Uri.decodeFull(filePath).trim();
    }
    return p.normalize(filePath).toLowerCase();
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

  static String? extractSubfolderTag(String rootPath, String filePath) {
    if (filePath.isEmpty) return null;
    if (kIsWeb) {
      if (filePath.contains('/')) {
        final idx = filePath.lastIndexOf('/');
        return idx > 0 ? filePath.substring(0, idx) : null;
      }
      return null;
    }
    if (filePath.startsWith('content://')) {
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
              // Require path boundary so "Art2" is not treated as a subfolder of "Art".
              if (lowerDoc == lowerRoot || lowerDoc.startsWith('$lowerRoot/')) {
                final rel = docParentId.substring(rootId.length).replaceAll(RegExp(r'^/+|/+$'), '');
                return rel.isEmpty ? null : rel;
              }
              // Document belongs to a sibling tree (e.g. "Art2" while root is "Art").
              return null;
            }
          }
        }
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
    if (rootPath.isNotEmpty) {
      final parent = p.dirname(filePath);
      final normParent = p.normalize(parent).toLowerCase();
      final normRoot = p.normalize(rootPath).toLowerCase();
      if (normParent != normRoot && normParent.startsWith(normRoot)) {
        final rel = p.relative(parent, from: rootPath).replaceAll(r'\', '/');
        if (rel.isNotEmpty && rel != '.' && !rel.startsWith('..')) {
          return rel;
        }
      }
      return null;
    }
    return null;
  }

  String? getSubfolderTag(String filePath) {
    return extractSubfolderTag(path, filePath);
  }

  Future<void> loadFiles() async {
    _cancelDustFadeTimers();
    if (path.isEmpty) {
      _scanGeneration++;
      _isLoading = false;
      notifyListeners();
      return;
    }

    final generation = ++_scanGeneration;
    Stopwatch? sw;
    if (kDebugMode) {
      sw = Stopwatch()..start();
    }
    _isLoading = true;
    notifyListeners();

    try {
      final storage = locator<StorageService>();
      final savedField = await storage.read('settings', 'sort_field');
      final savedOrder = await storage.read('settings', 'sort_order');
      if (generation != _scanGeneration || _isDisposed) return;
      if (savedField is String) {
        _sortField = SortField.values.firstWhere((e) => e.name == savedField, orElse: () => SortField.dateModified);
      }
      if (savedOrder is String) {
        _sortOrder = SortOrder.values.firstWhere((e) => e.name == savedOrder, orElse: () => SortOrder.descending);
      }

      if (locator.isRegistered<SettingsService>()) {
        _folderSortOrder = locator<SettingsService>().folderSortOrder;
      } else {
        final savedFolderSort = await storage.read('settings', 'folder_sort_order');
        if (generation != _scanGeneration || _isDisposed) return;
        if (savedFolderSort is String && savedFolderSort.isNotEmpty) {
          _folderSortOrder = savedFolderSort;
        }
      }
    } catch (_) {}

    if (generation != _scanGeneration || _isDisposed) return;

    try {
      final loaded = await _fileService.listImages(path, includeSubfolders: _includeSubfolders);
      if (generation != _scanGeneration || _isDisposed) return;
      _files = loaded;
      _statDateCache.clear();
      _statSizeCache.clear();
      await _prefetchStatsAsync(_files);
      if (generation != _scanGeneration || _isDisposed) return;
      _applySort();
      await _loadSubfolders(expectedGeneration: generation);
      if (generation != _scanGeneration || _isDisposed) return;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Loading files failed',
        level: LogLevel.error,
        error: e,
      );
    }

    if (generation != _scanGeneration || _isDisposed) return;

    // Preserve selection by file identity; remove any files that no longer exist on disk
    if (_isSelectionMode && _selectedPaths.isNotEmpty) {
      final currentKeys = _files.map(normalizePathKey).toSet();
      _selectedPaths.retainAll(currentKeys);
    }

    _isLoading = false;
    if (kDebugMode) {
      AppLog.io(
        'loadFiles: ${_files.length} files in ${sw?.elapsedMilliseconds ?? 0}ms '
        '(subfolders=$_includeSubfolders)',
      );
    }
    notifyListeners();
    startWatching();
  }

  Future<void> setIncludeSubfolders(bool enabled) async {
    _sessionIncludeSubfolders = enabled;
    _includeSubfolders = enabled;
    await loadFiles();
  }

  Future<void> setSort(SortField field, SortOrder order) async {
    _sortField = field;
    _sortOrder = order;
    if (kDebugMode) {
      AppLog.sort('setSort: field=${field.name}, order=${order.name} (${_files.length} files)');
    }
    _applySort();
    notifyListeners();
    try {
      final storage = locator<StorageService>();
      await Future.wait([
        storage.write('settings', 'sort_field', field.name),
        storage.write('settings', 'sort_order', order.name),
      ]);
    } catch (_) {}
    if (_isDisposed) return;

    // If any files were not yet stat-cached, fetch async and re-sort smoothly
    if (!kIsWeb &&
        _files.any((p) =>
            !_statDateCache.containsKey(p) || !_statSizeCache.containsKey(p))) {
      await _prefetchStatsAsync(_files);
      if (_isDisposed) return;
      _applySort();
      notifyListeners();
    }
  }

  /// Pre-fetches File.stat() asynchronously in small batches so _applySort
  /// never performs synchronous disk I/O on the UI thread.
  /// For Android SAF `content://` URIs, reads from the in-memory stat cache
  /// populated during directory listing with zero extra SAF calls.
  Future<void> _prefetchStatsAsync(List<String> files) async {
    if (kIsWeb || files.isEmpty) return;

    final pending = <String>[];
    for (final p in files) {
      if (_statDateCache.containsKey(p) && _statSizeCache.containsKey(p)) {
        continue;
      }
      if (p.startsWith('content://')) {
        final cached = _fileService.getCachedStat(p);
        if (cached != null) {
          if (cached.modified != null) _statDateCache[p] = cached.modified!;
          if (cached.size != null) _statSizeCache[p] = cached.size!;
        }
        continue;
      }
      pending.add(p);
    }

    const int chunkSize = 64;
    for (int i = 0; i < pending.length; i += chunkSize) {
      if (_isDisposed) return;
      final end = (i + chunkSize < pending.length) ? i + chunkSize : pending.length;
      final chunk = pending.sublist(i, end);
      await Future.wait(chunk.map((filePath) async {
        try {
          final stat = await File(filePath).stat();
          if (stat.type != FileSystemEntityType.notFound) {
            _statDateCache[filePath] = stat.modified;
            _statSizeCache[filePath] = stat.size;
          }
        } catch (_) {}
      }));
    }
  }

  void _rebuildPathIndexMap() {
    _pathToIndexMap.clear();
    for (int i = 0; i < _files.length; i++) {
      _pathToIndexMap[normalizePathKey(_files[i])] = i;
    }
  }

  /// O(1) constant-time lookup for child index in gallery scroll recycler
  int? indexOfPath(String path) {
    return _pathToIndexMap[path] ?? _pathToIndexMap[normalizePathKey(path)];
  }

  /// O(1) constant-time lookup for already-normalized key
  int? indexOfNormalizedKey(String normalizedKey) {
    return _pathToIndexMap[normalizedKey];
  }

  /// Keeps the gallery list in sync when Preview renames a file on disk.
  void handleFileRenamed(String oldPath, String newPath) {
    final oldKey = normalizePathKey(oldPath);
    final newKey = normalizePathKey(newPath);
    final index = _files.indexWhere((f) => normalizePathKey(f) == oldKey);
    if (index != -1) {
      _files[index] = newPath;
    }
    if (_selectedPaths.remove(oldKey)) {
      _selectedPaths.add(newKey);
    }
    _statDateCache.remove(oldPath);
    _statSizeCache.remove(oldPath);
    _statDateCache.remove(newPath);
    _statSizeCache.remove(newPath);
    _dustFadeTimers.remove(oldKey)?.cancel();
    _fadingOutPaths.remove(oldKey);
    _restoringPaths.remove(oldKey);
    _applySort();
    notifyListeners();
    _refreshStatsThenSort([newPath]);
  }

  /// Clears cached date/size for a file whose metadata changed in Preview so
  /// date/size sorting reflects the new values immediately.
  void handleFileMetadataChanged(String filePath) {
    _statDateCache.remove(filePath);
    _statSizeCache.remove(filePath);
    _applySort();
    notifyListeners();
    _refreshStatsThenSort([filePath]);
  }

  void _refreshStatsThenSort(List<String> paths) {
    if (kIsWeb || paths.isEmpty) return;
    unawaited(_prefetchStatsAsync(paths).then((_) {
      if (_isDisposed) return;
      _applySort();
      notifyListeners();
    }));
  }

  void _applySort() {
    if (_files.isEmpty) {
      _pathToIndexMap.clear();
      return;
    }

    switch (_sortField) {
      case SortField.name:
        _files.sort((a, b) {
          final nameA = _extractFileName(a).toLowerCase();
          final nameB = _extractFileName(b).toLowerCase();
          final cmp = naturalCompare(nameA, nameB);
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;

      case SortField.dateModified:
        final dateMap = <String, DateTime>{};
        for (final path in _files) {
          dateMap[path] = _getDateForPath(path);
        }

        _files.sort((a, b) {
          final dateA = dateMap[a]!;
          final dateB = dateMap[b]!;
          int cmp = dateA.compareTo(dateB);
          if (cmp == 0) {
            final nameA = _extractFileName(a).toLowerCase();
            final nameB = _extractFileName(b).toLowerCase();
            cmp = naturalCompare(nameA, nameB);
          }
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;

      case SortField.size:
        final sizeMap = <String, int>{};
        for (final path in _files) {
          sizeMap[path] = _getSizeForPath(path);
        }

        _files.sort((a, b) {
          final sizeA = sizeMap[a]!;
          final sizeB = sizeMap[b]!;
          int cmp = sizeA.compareTo(sizeB);
          if (cmp == 0) {
            final nameA = _extractFileName(a).toLowerCase();
            final nameB = _extractFileName(b).toLowerCase();
            cmp = naturalCompare(nameA, nameB);
          }
          return _sortOrder == SortOrder.ascending ? cmp : -cmp;
        });
        break;
    }

    _rebuildPathIndexMap();
  }

  static int naturalCompare(String a, String b) {
    final regex = RegExp(r'(\d+|\D+)');
    final matchesA = regex.allMatches(a).map((m) => m.group(0)!).toList();
    final matchesB = regex.allMatches(b).map((m) => m.group(0)!).toList();

    final minLength = matchesA.length < matchesB.length ? matchesA.length : matchesB.length;
    for (int i = 0; i < minLength; i++) {
      final segA = matchesA[i];
      final segB = matchesB[i];

      final numA = int.tryParse(segA);
      final numB = int.tryParse(segB);

      if (numA != null && numB != null) {
        final cmp = numA.compareTo(numB);
        if (cmp != 0) return cmp;
      } else {
        final cmp = segA.compareTo(segB);
        if (cmp != 0) return cmp;
      }
    }
    return matchesA.length.compareTo(matchesB.length);
  }

  DateTime _getDateForPath(String path) {
    final cached = _statDateCache[path];
    if (cached != null) return cached;

    final filename = _extractFileName(path);
    final dateMatch = RegExp(r'(\d{4})[-_]?(\d{2})[-_]?(\d{2})(?:[_\s-]?(\d{2})[-_]?(\d{2})[-_]?(\d{2})?)?').firstMatch(filename);
    if (dateMatch != null) {
      try {
        final year = int.parse(dateMatch.group(1)!);
        final month = int.parse(dateMatch.group(2)!);
        final day = int.parse(dateMatch.group(3)!);
        final hour = dateMatch.group(4) != null ? int.parse(dateMatch.group(4)!) : 0;
        final minute = dateMatch.group(5) != null ? int.parse(dateMatch.group(5)!) : 0;
        final second = dateMatch.group(6) != null ? int.parse(dateMatch.group(6)!) : 0;
        if (year >= 1990 && year <= 2100 && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
          return DateTime(year, month, day, hour, minute, second);
        }
      } catch (_) {}
    }

    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  int _getSizeForPath(String path) {
    return _statSizeCache[path] ?? 0;
  }

  static String _extractFileName(String path) {
    if (path.isEmpty) return '';
    String decoded = path;
    if (path.startsWith('content://')) {
      try {
        decoded = Uri.decodeComponent(path);
      } catch (_) {}
    }
    final clean = decoded.replaceAll(r'\', '/');
    final lastSlash = clean.lastIndexOf('/');
    return lastSlash != -1 ? clean.substring(lastSlash + 1) : clean;
  }

  Future<void> _loadSubfolders({int? expectedGeneration}) async {
    bool isStale() =>
        _isDisposed ||
        (expectedGeneration != null && expectedGeneration != _scanGeneration);
    try {
      final folders = await _fileService.listSubfolders(path);
      if (isStale()) return;
      final tree = await _fileService.getFolderTree(path);
      if (isStale()) return;
      _subfolders = folders;
      _folderTree = tree;
      _applyFolderSort();
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Loading folders failed',
        level: LogLevel.error,
        error: e,
      );
      if (isStale()) return;
      _subfolders = [];
    }
  }

  void _applyFolderSort() {
    if (_subfolders.isEmpty) return;

    final nodeMap = <String, FolderNode>{};
    if (_folderTree != null) {
      for (final child in _folderTree!.children) {
        nodeMap[child.name.toLowerCase()] = child;
      }
    }

    _subfolders.sort((a, b) {
      final nodeA = nodeMap[a.toLowerCase()];
      final nodeB = nodeMap[b.toLowerCase()];

      switch (_folderSortOrder) {
        case 'name_desc':
          return b.toLowerCase().compareTo(a.toLowerCase());
        case 'items_desc':
          final countA = nodeA?.totalImageCount ?? 0;
          final countB = nodeB?.totalImageCount ?? 0;
          final cmp = countB.compareTo(countA);
          return cmp != 0 ? cmp : a.toLowerCase().compareTo(b.toLowerCase());
        case 'items_asc':
          final countA = nodeA?.totalImageCount ?? 0;
          final countB = nodeB?.totalImageCount ?? 0;
          final cmp = countA.compareTo(countB);
          return cmp != 0 ? cmp : a.toLowerCase().compareTo(b.toLowerCase());
        case 'date_desc':
          final dateA = nodeA?.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final dateB = nodeB?.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final cmp = dateB.compareTo(dateA);
          return cmp != 0 ? cmp : a.toLowerCase().compareTo(b.toLowerCase());
        case 'date_asc':
          final dateA = nodeA?.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final dateB = nodeB?.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final cmp = dateA.compareTo(dateB);
          return cmp != 0 ? cmp : a.toLowerCase().compareTo(b.toLowerCase());
        case 'frequent_desc':
          final settings = locator.isRegistered<SettingsService>()
              ? locator<SettingsService>()
              : null;
          final keyA = nodeA?.relPath.isNotEmpty == true ? nodeA!.relPath : a;
          final keyB = nodeB?.relPath.isNotEmpty == true ? nodeB!.relPath : b;
          final freqA = settings?.getFolderFrequency(keyA) ?? 0;
          final freqB = settings?.getFolderFrequency(keyB) ?? 0;
          final cmp = freqB.compareTo(freqA);
          return cmp != 0 ? cmp : a.toLowerCase().compareTo(b.toLowerCase());
        case 'name_asc':
        default:
          return a.toLowerCase().compareTo(b.toLowerCase());
      }
    });

    if (_folderTree != null && locator.isRegistered<SettingsService>()) {
      locator<SettingsService>().sortFolderNodes(_folderTree!.children);
    }
    pinQueueFirst(_subfolders, (s) => s);
  }

  /// Smoothly refreshes the tags/subfolders sorting with an animated skeleton loader.
  /// Selection state (_selectedPaths, _isSelectionMode, and _files) is kept 100% intact.
  Future<void> refreshTagsSmoothly({String? newSortOrder}) async {
    if (newSortOrder != null && newSortOrder.isNotEmpty) {
      _folderSortOrder = newSortOrder;
    } else {
      try {
        if (locator.isRegistered<SettingsService>()) {
          _folderSortOrder = locator<SettingsService>().folderSortOrder;
        } else {
          final storage = locator<StorageService>();
          final saved = await storage.read('settings', 'folder_sort_order');
          if (saved is String && saved.isNotEmpty) {
            _folderSortOrder = saved;
          }
        }
      } catch (_) {}
    }

    _isTagsLoading = true;
    notifyListeners();

    try {
      final fresh = await _fileService.listSubfolders(path);
      _subfolders = fresh;
      if (_folderSortOrder.startsWith('items_') || _folderSortOrder.startsWith('date_')) {
        _folderTree = await _fileService.getFolderTree(path);
      }
      _applyFolderSort();
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Refreshing folders failed',
        level: LogLevel.error,
        error: e,
      );
      _applyFolderSort();
    } finally {
      // Selection state remains untouched
      _isTagsLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshFolderTree() async {
    try {
      _folderTree = await _fileService.getFolderTree(path);
      _subfolders = await _fileService.listSubfolders(path);
      _applyFolderSort();
      notifyListeners();
    } catch (_) {}
  }

  void enterSelectionMode({int? initialIndex, String? initialPath}) {
    if (_isSelectionMode) {
      if (initialPath != null) {
        toggleSelection(initialPath);
      } else if (initialIndex != null) {
        toggleSelection(initialIndex);
      }
      return;
    }
    _isSelectionMode = true;
    _selectedPaths.clear();
    _selectionAnchorPath = null;
    if (_folderSortOrder == 'frequent_desc') {
      _applyFolderSort();
    }
    if (initialPath != null) {
      final key = normalizePathKey(initialPath);
      _selectedPaths.add(key);
      _selectionAnchorPath = key;
    } else if (initialIndex != null) {
      if (initialIndex >= 0 && initialIndex < _files.length) {
        final key = normalizePathKey(_files[initialIndex]);
        _selectedPaths.add(key);
        _selectionAnchorPath = key;
      } else if (_files.isEmpty) {
        final key = '#index_$initialIndex';
        _selectedPaths.add(key);
        _selectionAnchorPath = key;
      }
    }
    if (kDebugMode) {
      AppLog.ui('enterSelectionMode (initialSelected=${_selectedPaths.length})');
    }
    notifyListeners();
  }

  void selectRestoredPaths(Iterable<String> restoredPaths) {
    final fileKeys = _files.map(normalizePathKey).toSet();
    final matchedKeys = <String>{};
    for (final p in restoredPaths) {
      final key = normalizePathKey(p);
      if (fileKeys.contains(key)) {
        matchedKeys.add(key);
      }
    }
    _isSelectionMode = true;
    _selectedPaths
      ..clear()
      ..addAll(matchedKeys);
    _selectionAnchorPath = null;
    if (_folderSortOrder == 'frequent_desc') {
      _applyFolderSort();
    }
    notifyListeners();
  }

  /// Marks [restoredPaths] for a 1-second yellow tonal highlight overlay.
  void markRestoredPaths(Iterable<String> restoredPaths) {
    final fileKeys = _files.map(normalizePathKey).toSet();
    final matchedKeys = <String>{};
    for (final p in restoredPaths) {
      final key = normalizePathKey(p);
      if (fileKeys.contains(key)) {
        matchedKeys.add(key);
      }
    }
    if (matchedKeys.isEmpty) return;
    _restoringPaths.addAll(matchedKeys);
    notifyListeners();
    unawaited(
      Future<void>.delayed(dustFadeDuration).then((_) {
        if (_isDisposed) return;
        _restoringPaths.removeAll(matchedKeys);
        notifyListeners();
      }),
    );
  }

  void exitSelectionMode() {
    if (_isSelectionMode) {
      _isSelectionMode = false;
      _selectedPaths.clear();
      _selectionAnchorPath = null;
      if (kDebugMode) {
        AppLog.ui('exitSelectionMode');
      }
      notifyListeners();
    }
  }

  void toggleSelection(dynamic item) {
    if (!_isSelectionMode) return;
    String? path;
    if (item is String) {
      path = item;
    } else if (item is int) {
      if (item >= 0 && item < _files.length) {
        path = _files[item];
      } else if (_files.isEmpty) {
        path = '#index_$item';
      }
    }
    if (path == null) return;

    final key = path.startsWith('#index_') ? path : normalizePathKey(path);
    if (_fadingOutPaths.containsKey(key)) return;
    if (_selectedPaths.contains(key)) {
      _selectedPaths.remove(key);
    } else {
      _selectedPaths.add(key);
    }
    _selectionAnchorPath = key;
    notifyListeners();
  }

  /// Selects all non-fading items between the current selection anchor and
  /// [targetPath] inclusive, keeping the anchor unchanged so repeated
  /// Shift+Clicks adjust the range cleanly.
  void selectRangeTo(String targetPath) {
    final anchorPath = _selectionAnchorPath;
    final anchorIdx = anchorPath != null ? indexOfPath(anchorPath) : null;
    final targetIdx = indexOfPath(targetPath);
    if (anchorIdx == null || targetIdx == null) {
      if (!_isSelectionMode) {
        enterSelectionMode(initialPath: targetPath);
      } else {
        toggleSelection(targetPath);
      }
      return;
    }
    final start = math.min(anchorIdx, targetIdx);
    final end = math.max(anchorIdx, targetIdx);
    if (!_isSelectionMode) {
      _isSelectionMode = true;
      if (_folderSortOrder == 'frequent_desc') {
        _applyFolderSort();
      }
    }
    for (final filePath in _files.sublist(start, end + 1)) {
      final key = normalizePathKey(filePath);
      if (_fadingOutPaths.containsKey(key)) continue;
      _selectedPaths.add(key);
    }
    notifyListeners();
  }

  /// Replaces the active selection with [baseSelection] unioned with all
  /// non-fading items in `[min(startIdx, endIdx) .. max(startIdx, endIdx)]`.
  void applyDragSelectionRange(
    Set<String> baseSelection,
    int startIdx,
    int endIdx,
  ) {
    if (!_isSelectionMode) {
      _isSelectionMode = true;
      if (_folderSortOrder == 'frequent_desc') {
        _applyFolderSort();
      }
    }
    _selectedPaths
      ..clear()
      ..addAll(
        baseSelection.map(
          (item) => item.startsWith('#index_') ? item : normalizePathKey(item),
        ),
      );
    if (_files.isNotEmpty) {
      final start = math.min(startIdx, endIdx).clamp(0, _files.length - 1);
      final end = math.max(startIdx, endIdx).clamp(0, _files.length - 1);
      for (int i = start; i <= end; i++) {
        final key = normalizePathKey(_files[i]);
        if (_fadingOutPaths.containsKey(key)) continue;
        _selectedPaths.add(key);
      }
    }
    notifyListeners();
  }

  void selectAll() {
    if (!_isSelectionMode) return;
    _selectedPaths.clear();
    for (final f in _files) {
      final key = normalizePathKey(f);
      if (_fadingOutPaths.containsKey(key)) continue;
      _selectedPaths.add(key);
    }
    notifyListeners();
  }

  void clearSelection() {
    _selectedPaths.clear();
    _selectionAnchorPath = null;
    notifyListeners();
  }

  List<String> getSelectedFiles() {
    return _files
        .where((f) {
          final key = normalizePathKey(f);
          return _selectedPaths.contains(key) && !_fadingOutPaths.containsKey(key);
        })
        .toList();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  void startWatching() {
    stopWatching();
    if (path.isEmpty || _isDisposed) return;
    try {
      final stream = _fileService.watchDirectory(path, recursive: _includeSubfolders);
      if (stream != null) {
        _watcherSubscription = stream.listen(
          (event) {
            if (_isInternalFileOperation || _isDisposed) return;
            _watcherDebounceTimer?.cancel();
            _watcherDebounceTimer = Timer(const Duration(milliseconds: 350), () async {
              if (!_isDisposed && !_isInternalFileOperation) {
                if (kDebugMode) {
                  AppLog.watch('Directory watcher triggered refreshLiveFiles');
                }
                await refreshLiveFiles();
              }
            });
          },
          onError: (e) {
            if (kDebugMode) {
              AppLog.e(LogTag.watch, 'Directory watcher error', e);
            }
          },
        );
      }
    } catch (e) {
      if (kDebugMode) {
        AppLog.e(LogTag.watch, 'Error starting directory watcher', e);
      }
    }
  }

  void stopWatching() {
    _watcherDebounceTimer?.cancel();
    _watcherDebounceTimer = null;
    _watcherSubscription?.cancel();
    _watcherSubscription = null;
  }

  Future<void> refreshLiveFiles() async {
    if (path.isEmpty || _isLoading || _isInternalFileOperation || _isDisposed) return;

    final generation = ++_scanGeneration;
    try {
      final newFiles = await _fileService.listImages(path, includeSubfolders: _includeSubfolders);
      if (_isDisposed || generation != _scanGeneration) return;

      final currentKeys = _files.map(normalizePathKey).toSet();
      final newKeys = newFiles.map(normalizePathKey).toSet();
      final filesChanged = currentKeys.length != newKeys.length ||
          !currentKeys.containsAll(newKeys);
      final addedCount = filesChanged ? newKeys.difference(currentKeys).length : 0;
      final removedCount = filesChanged ? currentKeys.difference(newKeys).length : 0;

      if (filesChanged) {
        // Folder contents changed/reloaded: cancel pending dust-fade hides so
        // restored or externally changed files are not hidden by stale timers.
        _cancelDustFadeTimers();
        _files = newFiles;
        _statDateCache.clear();
        _statSizeCache.clear();
        await _prefetchStatsAsync(_files);
        if (_isDisposed || generation != _scanGeneration) return;
        _applySort();
      } else if ((_sortField == SortField.dateModified ||
              _sortField == SortField.size) &&
          !kIsWeb &&
          _files.isNotEmpty) {
        _statDateCache.clear();
        _statSizeCache.clear();
        await _prefetchStatsAsync(_files);
        if (_isDisposed || generation != _scanGeneration) return;
        _applySort();
      }

      // Always refresh subfolders, even when only empty folders changed outside.
      await _loadSubfolders(expectedGeneration: generation);
      if (_isDisposed || generation != _scanGeneration) return;

      if (filesChanged && _isSelectionMode && _selectedPaths.isNotEmpty) {
        _selectedPaths.retainAll(newKeys);
      }
      if (_isSelectionMode && _files.isEmpty) {
        _isSelectionMode = false;
        _selectedPaths.clear();
      }

      if (kDebugMode) {
        AppLog.watch(
          'refreshLiveFiles: filesChanged=$filesChanged (+$addedCount / -$removedCount), '
          'total=${_files.length}',
        );
      }

      notifyListeners();
    } catch (e) {
      if (kDebugMode) {
        AppLog.e(LogTag.watch, 'Error syncing live files', e);
      }
    }
  }

  Future<bool> createSubfolder(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    if (_subfolders.any((s) => s.toLowerCase() == trimmed.toLowerCase())) {
      return false;
    }

    _beginInternalOperation();
    try {
      // Optimistically update subfolders list in memory
      _subfolders = [..._subfolders, trimmed];
      _applyFolderSort();
      notifyListeners();

      final success = await _fileService.createSubfolder(path, trimmed);
      if (!success) {
        _subfolders = _subfolders.where((s) => s != trimmed).toList();
        _applyFolderSort();
        notifyListeners();
      } else if (!_isDisposed) {
        try {
          final tree = await _fileService.getFolderTree(path);
          if (tree != null && !_isDisposed) {
            _folderTree = tree;
          }
        } catch (_) {}
        if (!_isDisposed) {
          _applyFolderSort();
          notifyListeners();
        }
      }
      return success;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Creating folder failed',
        level: LogLevel.error,
        error: e,
      );
      _subfolders = _subfolders.where((s) => s != trimmed).toList();
      _applyFolderSort();
      notifyListeners();
      return false;
    } finally {
      _endInternalOperation();
    }
  }

  Future<MoveResult> moveFilesToFolder(
    List<String> files,
    String folderName, {
    bool animateDustFade = false,
  }) async {
    _beginInternalOperation();
    try {
      final bool isMovingToRoot = (folderName == 'ROOT' || folderName.isEmpty);
      final filesToMove = files.where((f) {
        final currentTag = getSubfolderTag(f);
        if (isMovingToRoot) {
          return currentTag != null;
        } else {
          return currentTag == null || currentTag.toLowerCase() != folderName.toLowerCase();
        }
      }).toList();

      if (filesToMove.isEmpty) {
        return MoveResult(
          succeededRecords: files
              .map((f) => MoveRecord(
                    originalSource: f,
                    exactDestination: f,
                    targetFolder: folderName,
                    timestamp: DateTime.now(),
                  ))
              .toList(),
        );
      }

      final result = await _fileService.moveFilesToFolder(path, folderName, filesToMove);
      if (kDebugMode) {
        AppLog.io(
          'moveFilesToFolder "$folderName": requested=${filesToMove.length}, '
          'moved=${result.totalMoved}, failed=${result.failedSources.length}',
        );
      }
      _lastMoveRecords = List<MoveRecord>.from(result.succeededRecords);

      if (result.totalMoved > 0 &&
          !isMovingToRoot &&
          locator.isRegistered<SettingsService>()) {
        unawaited(
          locator<SettingsService>().incrementFolderFrequency(
            folderName,
            delta: result.totalMoved,
          ),
        );
      }

      if (result.totalMoved > 0 && locator.isRegistered<SettingsService>()) {
        _recordOrganized(result.totalMoved);
      }

      // Trigger move feedback on every successful move (regardless of mode/target).
      if (result.totalMoved > 0 && locator.isRegistered<FeedbackService>()) {
        unawaited(locator<FeedbackService>().onMoveComplete());
      }

      // Optimistic removal or 1s Dust-Fade skeleton: remove ONLY files that genuinely succeeded!
      if (!_includeSubfolders && !isMovingToRoot) {
        final movedKeys = result.succeededRecords.map((r) => normalizePathKey(r.originalSource)).toSet();
        _selectedPaths.removeWhere((p) => movedKeys.contains(p));
        _restoringPaths.removeAll(movedKeys);
        if (animateDustFade && movedKeys.isNotEmpty) {
          _startMoveDustFade(movedKeys);
        } else {
          _files.removeWhere((f) => movedKeys.contains(normalizePathKey(f)));
          _rebuildPathIndexMap();
          notifyListeners();
        }
      } else {
        await loadFiles();
      }

      return result;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Moving files to "$folderName" failed',
        level: LogLevel.error,
        error: e,
      );
      await loadFiles();
      return MoveResult(succeededRecords: [], failedSources: files);
    } finally {
      _endInternalOperation();
    }
  }

  Future<bool> undoMoveFiles(List<String> files, String folderName, {List<MoveRecord>? records}) async {
    _beginInternalOperation();
    try {
      final effectiveRecords = (records ?? _lastMoveRecords)
          .where((r) => r.originalSource != r.exactDestination)
          .toList();
      if (effectiveRecords.isEmpty && records == null && _lastMoveRecords.isEmpty && files.isEmpty) {
        return true;
      }
      // Cancel any pending Dust-Fade hides for files being restored by Undo.
      final affectedKeys = <String>{
        ...files.map(normalizePathKey),
        ...effectiveRecords.map((r) => normalizePathKey(r.originalSource)),
      };
      _cancelDustFadeTimers(affectedKeys);
      final success = await _fileService.undoMoveFiles(
        path,
        folderName,
        files,
        records: effectiveRecords.isNotEmpty ? effectiveRecords : null,
      );
      if (kDebugMode) {
        AppLog.io(
          'undoMoveFiles "$folderName": success=$success, '
          'count=${effectiveRecords.isNotEmpty ? effectiveRecords.length : files.length}',
        );
      }
      if (success) {
        _lastMoveRecords.clear();
        final restoredCount = effectiveRecords.isNotEmpty
            ? effectiveRecords.length
            : files.length;
        if (restoredCount > 0) {
          _recordOrganized(-restoredCount);
        }
        await loadFiles();
      }
      notifyListeners();
      return success;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Undoing move failed',
        level: LogLevel.error,
        error: e,
      );
      return false;
    } finally {
      _endInternalOperation();
    }
  }

  Future<bool> deleteFile(String filePath) async {
    _beginInternalOperation();
    final key = normalizePathKey(filePath);
    _files.removeWhere((f) => normalizePathKey(f) == key);
    _rebuildPathIndexMap();
    _selectedPaths.remove(key);
    notifyListeners();

    try {
      final success = await _fileService.deleteFile(filePath);
      if (kDebugMode) {
        AppLog.io('deleteFile: success=$success');
      }
      if (success) {
        _recordOrganized(1);
        if (locator.isRegistered<FeedbackService>()) {
          unawaited(locator<FeedbackService>().onDeleteComplete());
        }
      } else {
        await loadFiles();
      }
      return success;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        'Deleting file failed',
        level: LogLevel.error,
        error: e,
      );
      await loadFiles();
      return false;
    } finally {
      _endInternalOperation();
    }
  }

  Future<bool> _executeDeleteOperation(
    List<String> files, {
    required bool animateDustFade,
    required Future<FileDeleteResult> Function() runAction,
    required String errorLabel,
  }) async {
    _beginInternalOperation();
    _lastDeleteResult = null;
    final requestedKeys = files.map(normalizePathKey).toSet();
    _restoringPaths.removeAll(requestedKeys);

    try {
      final result = await runAction();
      if (kDebugMode) {
        AppLog.io(
          'delete/bin operation: requested=${files.length}, '
          'succeeded=${result.succeeded.length}, failed=${result.failed.length}',
        );
      }
      _lastDeleteResult = result;
      final succeededKeys = result.succeeded.map(normalizePathKey).toSet();
      final failedKeys = result.failed.map(normalizePathKey).toSet();

      // Only unselect files that actually succeeded; failed files stay selected.
      _selectedPaths.removeAll(succeededKeys);
      if (result.anySucceeded) {
        _recordOrganized(result.succeeded.length);
      }
      if (locator.isRegistered<FeedbackService>() && result.anySucceeded) {
        unawaited(locator<FeedbackService>().onDeleteComplete());
      }

      if (animateDustFade && result.success && result.anySucceeded) {
        for (final key in succeededKeys) {
          _fadingOutPaths[key] = DustFadeKind.delete;
        }
        notifyListeners();
        await Future<void>.delayed(dustFadeDuration);
        if (!_isDisposed) {
          for (final key in succeededKeys) {
            _fadingOutPaths.remove(key);
          }
          _files = _files
              .where((f) => !succeededKeys.contains(normalizePathKey(f)))
              .toList();
          _rebuildPathIndexMap();
          notifyListeners();
        }
        return result.success;
      }

      if (result.anySucceeded) {
        _files = _files
            .where((f) => !succeededKeys.contains(normalizePathKey(f)))
            .toList();
        _rebuildPathIndexMap();
        notifyListeners();
      }

      if (result.hasFailures) {
        // Re-sync with disk so any failed files stay visible/selectable.
        await loadFiles();
        _selectedPaths.removeAll(failedKeys.difference(
          _files.map(normalizePathKey).toSet(),
        ));
      }
      return result.success;
    } catch (e) {
      AppLog.user(
        LogTag.io,
        errorLabel,
        level: LogLevel.error,
        error: e,
      );
      _lastDeleteResult = FileDeleteResult.allFailed(files);
      await loadFiles();
      return false;
    } finally {
      _endInternalOperation();
    }
  }

  Future<bool> moveToBin(List<String> files, {bool animateDustFade = false}) {
    return _executeDeleteOperation(
      files,
      animateDustFade: animateDustFade,
      runAction: () => _fileService.moveToBin(path, files),
      errorLabel: 'Error moving files to bin',
    );
  }

  void _recordOrganized(int delta) {
    if (delta == 0 || !locator.isRegistered<SettingsService>()) return;
    unawaited(locator<SettingsService>().incrementOrganizedCount(delta));
  }

  Future<bool> deleteFilesPermanently(
    List<String> files, {
    bool animateDustFade = false,
  }) {
    return _executeDeleteOperation(
      files,
      animateDustFade: animateDustFade,
      runAction: () => _fileService.deleteFilesPermanently(files),
      errorLabel: 'Error permanently deleting files',
    );
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _cancelDustFadeTimers();
    stopWatching();
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    super.dispose();
  }
}