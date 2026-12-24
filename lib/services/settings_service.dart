import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../core/app_log.dart';
import '../core/queue_utils.dart';
import '../models/folder_node.dart';
import 'storage_service.dart';

class SettingsService extends ChangeNotifier {
  final StorageService _storage;

  SettingsService(this._storage);

  static const String storeName = 'settings';
  static const String keyFolderSortOrder = 'folder_sort_order';
  static const String keyDisableBlur = 'disable_blur';
  static const String keyDisableBlurLowBattery = 'disable_blur_low_battery';
  static const String keyLowBatteryThreshold = 'low_battery_threshold';
  static const String keyBinAuthEnabled = 'bin_auth_enabled';

  // PC Bin password keys
  static const String keyBinPasswordHash = 'bin_password_hash';
  static const String keyBinPasswordHint = 'bin_password_hint';
  static const String keyBinFirstMoveDone = 'bin_first_move_done';
  static const String keyDebugModeEnabled = 'debug_mode_enabled';
  static const String keySoundEnabled = 'sound_enabled';
  static const String keyVibrationEnabled = 'vibration_enabled';
  static const String keyAndroidTagPosition = 'android_tag_position';
  static const String keyTagTapSubfolderAction = 'tag_tap_subfolder_action';
  static const String keyFontScalePreset = 'font_scale_preset';
  static const String keyFolderFrequency = 'folder_frequency';
  static const String keyOrganizedCount = 'organized_count';

  ThemeMode _themeMode = ThemeMode.system;
  String _folderSortOrder = 'name_asc';
  bool _disableBlur = false;
  bool _disableBlurLowBattery = true;
  double _lowBatteryThreshold = 35.0; // 0 to 100; 0 means Off
  bool _binAuthEnabled = !kIsWeb &&
      (defaultTargetPlatform != TargetPlatform.windows &&
       defaultTargetPlatform != TargetPlatform.linux &&
       defaultTargetPlatform != TargetPlatform.macOS);
  bool _debugModeEnabled = false;
  bool _soundEnabled = true;
  bool _vibrationEnabled = true;
  String _androidTagPosition = 'top';
  String _tagTapSubfolderAction = 'tree'; // 'tree' | 'move'
  String _fontScalePreset = 'normal'; // 'normal' | 'medium' | 'large'
  Map<String, int> _folderFrequency = {};
  int _organizedCount = 0;

  // PC bin password state
  String? _binPasswordHash;
  String? _binPasswordHint;
  bool _binFirstMoveDone = false;

  bool _runtimeBlurDisabled = false;
  double? _batteryLevelPercent;

  ThemeMode get themeMode => _themeMode;
  String get folderSortOrder => _folderSortOrder;
  bool get disableBlur => _disableBlur;
  bool get disableBlurLowBattery => _disableBlurLowBattery;
  double get lowBatteryThreshold => _lowBatteryThreshold;
  bool get binAuthEnabled => _binAuthEnabled;
  bool get runtimeBlurDisabled => _runtimeBlurDisabled;
  double? get batteryLevelPercent => _batteryLevelPercent;

  /// Debug mode getters
  bool get isDebugAvailable => kDebugMode;
  bool get debugModeEnabled => kDebugMode && _debugModeEnabled;

  bool get soundEnabled => _soundEnabled;
  bool get vibrationEnabled => _vibrationEnabled;
  int get organizedCount => _organizedCount;
  String get androidTagPosition => _androidTagPosition;
  bool get isAndroidTagsAtBottom => _androidTagPosition == 'bottom';
  String get tagTapSubfolderAction => _tagTapSubfolderAction;
  bool get isTagTapShowsTree => _tagTapSubfolderAction != 'move';
  String get fontScalePreset => _fontScalePreset;
  double get fontScaleFactor {
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (isWindows) {
      return switch (_fontScalePreset) {
        'medium' => 1.20,
        'large' => 1.32,
        _ => 1.10,
      };
    }
    return switch (_fontScalePreset) {
      'medium' => 1.10,
      'large' => 1.20,
      _ => 1.0,
    };
  }
  static String getFontScaleLabel(String preset) => switch (preset) {
        'medium' => 'Medium',
        'large' => 'Large',
        _ => 'Normal',
      };
  Map<String, int> get folderFrequency => Map.unmodifiable(_folderFrequency);
  int getFolderFrequency(String folderKey) {
    final trimmed = folderKey.trim();
    if (trimmed.isEmpty) return 0;
    final direct = _folderFrequency[trimmed];
    if (direct != null) return direct;
    final lower = trimmed.toLowerCase();
    for (final entry in _folderFrequency.entries) {
      if (entry.key.trim().toLowerCase() == lower) return entry.value;
    }
    return 0;
  }

  /// Whether a PC bin password has been created.
  bool get isBinPasswordSet => _binPasswordHash != null && _binPasswordHash!.isNotEmpty;

  /// The optional hint for the PC bin password.
  String? get binPasswordHint => _binPasswordHint;

  /// Whether the user has moved a file to bin at least once on PC.
  bool get binFirstMoveDone => _binFirstMoveDone;

  /// Explicitly sets the runtime blur disabled state (e.g. from low battery detection).
  void setRuntimeBlurDisabled(bool value) {
    if (_runtimeBlurDisabled == value) return;
    _runtimeBlurDisabled = value;
    notifyListeners();
  }

  /// Updates detected battery level and updates runtime blur if applicable.
  void updateBatteryLevel(double? percent) {
    _batteryLevelPercent = percent;
    if (_disableBlurLowBattery &&
        _lowBatteryThreshold > 0 &&
        percent != null &&
        percent <= _lowBatteryThreshold) {
      _runtimeBlurDisabled = true;
    } else if (!_disableBlur) {
      _runtimeBlurDisabled = false;
    }
    notifyListeners();
  }

  /// Returns true if blur should currently be disabled based on settings, runtime state, and battery level.
  bool shouldDisableBlur({double? batteryLevelPercent}) {
    if (_disableBlur || _runtimeBlurDisabled) return true;
    final level = batteryLevelPercent ?? _batteryLevelPercent;
    if (_disableBlurLowBattery && _lowBatteryThreshold > 0 && level != null) {
      return level <= _lowBatteryThreshold;
    }
    return false;
  }

  Future<void> init() async {
    try {
      _themeMode = await _storage.getThemeMode();
    } catch (_) {}

    try {
      final savedSort = await _storage.read(storeName, keyFolderSortOrder);
      if (savedSort is String && savedSort.isNotEmpty) {
        _folderSortOrder = savedSort;
      }
    } catch (_) {}

    try {
      final savedTagTap = await _storage.read(storeName, keyTagTapSubfolderAction);
      if (savedTagTap == 'tree' || savedTagTap == 'move') {
        _tagTapSubfolderAction = savedTagTap as String;
      }
    } catch (_) {}

    try {
      final savedFontScale = await _storage.read(storeName, keyFontScalePreset);
      if (savedFontScale == 'normal' ||
          savedFontScale == 'medium' ||
          savedFontScale == 'large') {
        _fontScalePreset = savedFontScale as String;
      }
    } catch (_) {}

    try {
      final savedBlur = await _storage.read(storeName, keyDisableBlur);
      if (savedBlur is bool) {
        _disableBlur = savedBlur;
      }
    } catch (_) {}

    try {
      final savedLowBatt = await _storage.read(storeName, keyDisableBlurLowBattery);
      if (savedLowBatt is bool) {
        _disableBlurLowBattery = savedLowBatt;
      }
    } catch (_) {}

    try {
      final savedThreshold = await _storage.read(storeName, keyLowBatteryThreshold);
      if (savedThreshold is num) {
        _lowBatteryThreshold = savedThreshold.toDouble();
      }
    } catch (_) {}

    try {
      final savedBinAuth = await _storage.read(storeName, keyBinAuthEnabled);
      if (savedBinAuth is bool) {
        _binAuthEnabled = savedBinAuth;
      } else {
        final isPc = !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
             defaultTargetPlatform == TargetPlatform.linux ||
             defaultTargetPlatform == TargetPlatform.macOS);
        _binAuthEnabled = !isPc;
      }
    } catch (_) {}

    try {
      final savedHash = await _storage.read(storeName, keyBinPasswordHash);
      if (savedHash is String && savedHash.isNotEmpty) {
        _binPasswordHash = savedHash;
      }
    } catch (_) {}

    try {
      final savedHint = await _storage.read(storeName, keyBinPasswordHint);
      if (savedHint is String) {
        _binPasswordHint = savedHint.isEmpty ? null : savedHint;
      }
    } catch (_) {}

    try {
      final savedFirst = await _storage.read(storeName, keyBinFirstMoveDone);
      if (savedFirst is bool) {
        _binFirstMoveDone = savedFirst;
      }
    } catch (_) {}

    try {
      final savedDebug = await _storage.read(storeName, keyDebugModeEnabled);
      if (savedDebug is bool) {
        _debugModeEnabled = savedDebug;
      }
    } catch (_) {}

    try {
      final savedSound = await _storage.read(storeName, keySoundEnabled);
      if (savedSound is bool) {
        _soundEnabled = savedSound;
      }
    } catch (_) {}

    try {
      final savedVibration = await _storage.read(storeName, keyVibrationEnabled);
      if (savedVibration is bool) {
        _vibrationEnabled = savedVibration;
      }
    } catch (_) {}

    try {
      final savedTagPos = await _storage.read(storeName, keyAndroidTagPosition);
      if (savedTagPos == 'top' || savedTagPos == 'bottom') {
        _androidTagPosition = savedTagPos as String;
      }
    } catch (_) {}

    try {
      final savedFreq = await _storage.read(storeName, keyFolderFrequency);
      if (savedFreq is String && savedFreq.isNotEmpty) {
        final decoded = jsonDecode(savedFreq);
        if (decoded is Map) {
          _folderFrequency = {
            for (final entry in decoded.entries)
              if (entry.key is String && entry.value is num && (entry.value as num) > 0)
                entry.key as String: (entry.value as num).toInt(),
          };
        }
      }
    } catch (_) {}

    try {
      final savedOrganized = await _storage.read(storeName, keyOrganizedCount);
      if (savedOrganized is num && savedOrganized >= 0) {
        _organizedCount = savedOrganized.toInt();
      }
    } catch (_) {}

    if (kDebugMode) {
      AppLog.settings(
        'SettingsService.init: theme=${_themeMode.name}, sort=$_folderSortOrder, '
        'fontScale=$_fontScalePreset, disableBlur=$_disableBlur, '
        'binAuth=$_binAuthEnabled, isBinPasswordSet=$isBinPasswordSet, '
        'debugMode=$_debugModeEnabled',
      );
    }

    notifyListeners();
  }

  Future<void> setDebugModeEnabled(bool value) async {
    if (_debugModeEnabled == value) return;
    _debugModeEnabled = value;
    AppLog.user(LogTag.settings, 'Debug mode ${value ? 'enabled' : 'disabled'}');
    notifyListeners();
    await _storage.write(storeName, keyDebugModeEnabled, value);
  }

  Future<void> setSoundEnabled(bool value) async {
    if (_soundEnabled == value) return;
    _soundEnabled = value;
    AppLog.user(LogTag.settings, 'Sound ${value ? 'enabled' : 'disabled'}');
    notifyListeners();
    await _storage.write(storeName, keySoundEnabled, value);
  }

  Future<void> setVibrationEnabled(bool value) async {
    if (_vibrationEnabled == value) return;
    _vibrationEnabled = value;
    AppLog.user(LogTag.settings, 'Vibration ${value ? 'enabled' : 'disabled'}');
    notifyListeners();
    await _storage.write(storeName, keyVibrationEnabled, value);
  }

  Future<void> setAndroidTagPosition(String position) async {
    final normalized = position == 'bottom' ? 'bottom' : 'top';
    if (_androidTagPosition == normalized) return;
    _androidTagPosition = normalized;
    AppLog.user(LogTag.settings, 'Tag bar position set to $normalized');
    notifyListeners();
    await _storage.write(storeName, keyAndroidTagPosition, normalized);
  }

  Future<void> setTagTapSubfolderAction(String action) async {
    final normalized = action == 'move' ? 'move' : 'tree';
    if (_tagTapSubfolderAction == normalized) return;
    _tagTapSubfolderAction = normalized;
    AppLog.user(LogTag.settings, 'Parent folder tap action set to $normalized');
    notifyListeners();
    await _storage.write(storeName, keyTagTapSubfolderAction, normalized);
  }

  Future<void> setFontScalePreset(String preset) async {
    final normalized = (preset == 'medium' || preset == 'large') ? preset : 'normal';
    if (_fontScalePreset == normalized) return;
    _fontScalePreset = normalized;
    AppLog.user(LogTag.settings, 'Text size set to $normalized');
    notifyListeners();
    await _storage.write(storeName, keyFontScalePreset, normalized);
  }

  Future<void> incrementFolderFrequency(String folderKey, {int delta = 1}) async {
    final trimmed = folderKey.trim();
    if (trimmed.isEmpty || delta <= 0) return;
    final lower = trimmed.toLowerCase();
    String key = trimmed;
    for (final existing in _folderFrequency.keys) {
      if (existing.trim().toLowerCase() == lower) {
        key = existing;
        break;
      }
    }
    _folderFrequency[key] = (_folderFrequency[key] ?? 0) + delta;
    notifyListeners();
    await _storage.write(storeName, keyFolderFrequency, jsonEncode(_folderFrequency));
  }

  Future<void> resetFolderFrequency() async {
    if (_folderFrequency.isEmpty) return;
    _folderFrequency.clear();
    notifyListeners();
    await _storage.write(storeName, keyFolderFrequency, '{}');
  }

  /// Increments (or decrements, for Undo) the persisted count of photos
  /// organized through successful moves or deletions.
  Future<void> incrementOrganizedCount([int delta = 1]) async {
    if (delta == 0) return;
    final next = _organizedCount + delta;
    final clamped = next < 0 ? 0 : next;
    if (clamped == _organizedCount) return;
    _organizedCount = clamped;
    notifyListeners();
    await _storage.write(storeName, keyOrganizedCount, _organizedCount);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    AppLog.user(LogTag.settings, 'Theme changed to ${mode.name}');
    notifyListeners();
    await _storage.saveThemeMode(mode);
  }

  Future<void> setFolderSortOrder(String order) async {
    if (_folderSortOrder == order) return;
    _folderSortOrder = order;
    AppLog.user(LogTag.settings, 'Folder sort order set to $order');
    notifyListeners();
    await _storage.write(storeName, keyFolderSortOrder, order);
  }

  Future<void> setDisableBlur(bool value) async {
    if (_disableBlur == value) return;
    _disableBlur = value;
    AppLog.user(LogTag.settings, 'Blur ${value ? 'disabled' : 'enabled'}');
    notifyListeners();
    await _storage.write(storeName, keyDisableBlur, value);
  }

  Future<void> setDisableBlurLowBattery(bool value) async {
    if (_disableBlurLowBattery == value) return;
    _disableBlurLowBattery = value;
    if (_batteryLevelPercent != null) {
      _runtimeBlurDisabled = _disableBlurLowBattery &&
          _lowBatteryThreshold > 0 &&
          _batteryLevelPercent! <= _lowBatteryThreshold;
    }
    AppLog.user(
      LogTag.settings,
      'Low battery blur protection ${value ? 'enabled' : 'disabled'}',
    );
    notifyListeners();
    await _storage.write(storeName, keyDisableBlurLowBattery, value);
  }

  Future<void> setLowBatteryThreshold(double value) async {
    if (_lowBatteryThreshold == value) return;
    _lowBatteryThreshold = value;
    if (_batteryLevelPercent != null) {
      _runtimeBlurDisabled = _disableBlurLowBattery &&
          _lowBatteryThreshold > 0 &&
          _batteryLevelPercent! <= _lowBatteryThreshold;
    }
    AppLog.user(
      LogTag.settings,
      'Low battery threshold set to ${value.round()}%',
    );
    notifyListeners();
    await _storage.write(storeName, keyLowBatteryThreshold, value);
  }

  Future<void> setBinAuthEnabled(bool value) async {
    if (_binAuthEnabled == value) return;
    _binAuthEnabled = value;
    AppLog.user(
      LogTag.auth,
      'Bin protection ${value ? 'enabled' : 'disabled'}',
    );
    notifyListeners();
    await _storage.write(storeName, keyBinAuthEnabled, value);
  }

  /// Sets or clears the PC bin password. Pass null/empty to remove it.
  Future<void> setBinPassword(String? plainPassword, {String? hint}) async {
    if (plainPassword == null || plainPassword.isEmpty) {
      _binPasswordHash = null;
      _binPasswordHint = null;
      await _storage.write(storeName, keyBinPasswordHash, '');
      await _storage.write(storeName, keyBinPasswordHint, '');
      AppLog.user(LogTag.auth, 'Bin password cleared');
    } else {
      _binPasswordHash = _hashPassword(plainPassword);
      _binPasswordHint = hint?.isNotEmpty == true ? hint : null;
      await _storage.write(storeName, keyBinPasswordHash, _binPasswordHash!);
      await _storage.write(storeName, keyBinPasswordHint, _binPasswordHint ?? '');
      AppLog.user(
        LogTag.auth,
        'Bin password set (hasHint=${_binPasswordHint != null})',
      );
    }
    notifyListeners();
  }

  /// Verifies a plain password against the stored hash.
  bool verifyBinPassword(String plainPassword) {
    if (_binPasswordHash == null || _binPasswordHash!.isEmpty) {
      AppLog.user(LogTag.auth, 'Bin password verify skipped (no password set)');
      return false;
    }
    final matched = _hashPassword(plainPassword) == _binPasswordHash;
    AppLog.user(LogTag.auth, 'Bin password verify: matched=$matched');
    return matched;
  }

  /// Marks that the user has moved a file to Bin for the first time (PC).
  Future<void> markBinFirstMoveDone() async {
    if (_binFirstMoveDone) return;
    _binFirstMoveDone = true;
    notifyListeners();
    await _storage.write(storeName, keyBinFirstMoveDone, true);
  }

  static String _hashPassword(String plain) {
    final bytes = utf8.encode(plain);
    final digest = crypto.sha256.convert(bytes);
    return digest.toString();
  }

  /// Sorts a list of [FolderNode] in place according to [folderSortOrder].
  void sortFolderNodes(List<FolderNode> nodes) {
    switch (_folderSortOrder) {
      case 'name_desc':
        nodes.sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
        break;
      case 'items_desc':
        nodes.sort((a, b) => b.totalImageCount.compareTo(a.totalImageCount));
        break;
      case 'items_asc':
        nodes.sort((a, b) => a.totalImageCount.compareTo(b.totalImageCount));
        break;
      case 'date_desc':
        nodes.sort((a, b) {
          final da = a.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = b.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          return db.compareTo(da);
        });
        break;
      case 'date_asc':
        nodes.sort((a, b) {
          final da = a.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = b.modifiedDate ?? DateTime.fromMillisecondsSinceEpoch(0);
          return da.compareTo(db);
        });
        break;
      case 'frequent_desc':
        nodes.sort((a, b) {
          // Frequency is recorded using the full relative folder path.
          final fa = getFolderFrequency(a.relPath.isNotEmpty ? a.relPath : a.name);
          final fb = getFolderFrequency(b.relPath.isNotEmpty ? b.relPath : b.name);
          final cmp = fb.compareTo(fa);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        break;
      case 'name_asc':
      default:
        nodes.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
    }
    pinQueueFirst(nodes, (n) => n.name);
  }

  static String getFolderSortLabel(String order) {
    switch (order) {
      case 'name_desc':
        return 'Name (Z to A)';
      case 'items_desc':
        return 'Items (Most first)';
      case 'items_asc':
        return 'Items (Fewest first)';
      case 'date_desc':
        return 'Date (Newest first)';
      case 'date_asc':
        return 'Date (Oldest first)';
      case 'frequent_desc':
        return 'Most Frequent';
      case 'name_asc':
      default:
        return 'Name (A to Z)';
    }
  }
}
