import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import '../core/app_log.dart';
import '../core/locator.dart';
import '../services/file_service.dart';
import '../services/notification_service.dart';
import '../services/picker_service.dart';
import '../services/settings_service.dart';
import '../theme/app_blur.dart';
import '../theme/app_springs.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';
import '../viewmodels/app_view_model.dart';
import 'theme_dialog.dart';
import 'debug/debug_view.dart';
import 'widgets/bin_password_prompt_dialog.dart';
import 'widgets/esc_back_scope.dart';
import 'widgets/m3_switch.dart';

class SettingsView extends StatefulWidget {
  final bool highlightBinAuth;

  const SettingsView({super.key, this.highlightBinAuth = false});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _settingsService = locator<SettingsService>();
  final _appViewModel = locator<AppViewModel>();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _isSearchFocused = false;
  double _lastBottomInset = 0.0;
  final GlobalKey _binAuthKey = GlobalKey();
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settingsService.addListener(_onSettingsChanged);
    _appViewModel.addListener(_onSettingsChanged);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _pulseAnimation = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeOut,
    );

    if (widget.highlightBinAuth && (!kIsWeb && defaultTargetPlatform != TargetPlatform.windows)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAndPulseBinAuth();
      });
    }
  }

  void _onSearchFocusChanged() {
    if (mounted) {
      setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final bottomInset = View.maybeOf(context)?.viewInsets.bottom ?? 0.0;
    if (_lastBottomInset > 0 && bottomInset == 0.0 && _searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    _lastBottomInset = bottomInset;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsService.removeListener(_onSettingsChanged);
    _appViewModel.removeListener(_onSettingsChanged);
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _pulseController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _scrollToAndPulseBinAuth() {
    if (!mounted) return;
    final ctx = _binAuthKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
        alignment: 0.5,
      );
    }
    _pulseController.forward(from: 0.0);
  }

  Future<bool> _showCreateBinPasswordDialog(BuildContext context) async {
    return await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'CreateBinPassword',
      barrierColor: Colors.black.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? 0.45 : 0.25,
      ),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (ctx, anim1, anim2) => _CreateBinPasswordDialog(
        settings: _settingsService,
      ),
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    ) ?? false;
  }

  Future<void> _handleBinAuthToggle(bool val, bool isPc) async {
    if (isPc) {
      if (val) {
        if (!_settingsService.isBinPasswordSet) {
          final success = await _showCreateBinPasswordDialog(context);
          if (!success) {
            // Cancelled or backed out without saving -> toggle remains OFF
            return;
          }
        } else {
          final authenticated = await PcBinPasswordPromptDialog.show(
            context,
            settings: _settingsService,
            subtitle: 'Enter your Bin password to enable Bin protection.',
          );
          if (!authenticated) return;
          await _settingsService.setBinAuthEnabled(true);
        }
      } else {
        if (_settingsService.isBinPasswordSet) {
          final authenticated = await PcBinPasswordPromptDialog.show(
            context,
            settings: _settingsService,
            subtitle: 'Enter your Bin password to disable Bin protection.',
          );
          if (!authenticated) return;
        }
        await _settingsService.setBinAuthEnabled(false);
      }
      return;
    }

    // Mobile (Android / iOS): require biometric or device credential to toggle ON or OFF
    try {
      final auth = LocalAuthentication();
      final isDeviceSupported = await auth.isDeviceSupported();
      final canCheckBiometrics = await auth.canCheckBiometrics;

      if (isDeviceSupported || canCheckBiometrics) {
        final authenticated = await auth.authenticate(
          localizedReason: val
              ? 'Authenticate to enable Bin protection'
              : 'Authenticate to disable Bin protection',
          options: const AuthenticationOptions(
            stickyAuth: true,
            biometricOnly: false,
          ),
        );
        if (!authenticated) return;
      }
      await _settingsService.setBinAuthEnabled(val);
    } on PlatformException catch (e) {
      if (kDebugMode) {
        AppLog.e(
          LogTag.auth,
          'LocalAuth PlatformException on BinAuth toggle: ${e.code} ${e.message}',
          e,
        );
      }
      if (mounted) {
        locator<NotificationService>().showSnackBar(
          'Authentication required to change Bin protection',
          isError: true,
        );
      }
    } catch (e) {
      if (kDebugMode) {
        AppLog.e(LogTag.auth, 'Biometrics auth error on BinAuth toggle', e);
      }
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  bool _matchesQuery(List<String> keywords) {
    if (_searchQuery.trim().isEmpty) return true;
    final q = _searchQuery.toLowerCase().trim();
    return keywords.any((k) => k.toLowerCase().contains(q));
  }

  void _showThemePicker(BuildContext context) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? 0.45 : 0.2,
      ),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (ctx, anim1, anim2) => ThemeDialog(
        currentTheme: _settingsService.themeMode,
        onThemeChanged: (mode) {
          _settingsService.setThemeMode(mode);
          _appViewModel.setThemeMode(mode);
        },
      ),
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  void _showFontSizePicker(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    const options = <Map<String, String>>[
      {
        'key': 'normal',
        'title': 'Normal',
        'subtitle': 'Default balanced sizing (1.0×)',
      },
      {
        'key': 'medium',
        'title': 'Medium',
        'subtitle': 'Slightly larger text for comfortable reading (1.10×)',
      },
      {
        'key': 'large',
        'title': 'Large',
        'subtitle': 'Maximum size across titles, labels, and documents (1.20×)',
      },
    ];

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return ListenableBuilder(
          listenable: _settingsService,
          builder: (ctx, _) {
            final activePreset = _settingsService.fontScalePreset;
            final previewScale = _settingsService.fontScaleFactor;
            return Center(
              child: Material(
                color: Colors.transparent,
                child: AppBlur(
                  borderRadius: BorderRadius.circular(14),
                  sigmaX: 20,
                  sigmaY: 20,
                  solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
                  blurOpacity: 0.88,
                  width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 420.0),
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    border: Border.all(color: sc.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Text Size',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.heading(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: sc.iconBg,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => Navigator.of(ctx).pop(),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: sc.iconBorder),
                                ),
                                child: Icon(
                                  SnapSymbols.close_rounded,
                                  size: 18,
                                  color: sc.muted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Live preview box
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: sc.surfaceMuted,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: sc.border),
                        ),
                        child: MediaQuery(
                          data: MediaQuery.of(ctx).copyWith(
                            textScaler: TextScaler.linear(previewScale),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Preview Heading',
                                style: AppTypography.heading(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Organize screenshots effortlessly with comfortable reading.',
                                style: AppTypography.body(
                                  fontSize: 13,
                                  color: sc.muted,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      ...options.map((opt) {
                        final key = opt['key']!;
                        final isSelected = activePreset == key;
                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _settingsService.setFontScalePreset(key),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? sc.accent.withValues(alpha: 0.1)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: isSelected
                                    ? Border.all(
                                        color: sc.accent.withValues(alpha: 0.35),
                                      )
                                    : null,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          opt['title']!,
                                          style: AppTypography.heading(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                            color: isSelected
                                                ? sc.accent
                                                : (isDark
                                                    ? Colors.white
                                                    : Colors.black),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          opt['subtitle']!,
                                          style: AppTypography.body(
                                            fontSize: 12.5,
                                            color: sc.muted,
                                            height: 1.45,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected) ...[
                                    const SizedBox(width: 10),
                                    Icon(
                                      SnapSymbols.check_rounded,
                                      size: 18,
                                      color: sc.accent,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  void _showSubfolderTapInfo(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final gestureLabel = isAndroid ? 'Touch and hold' : 'Right-click';
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.88,
              width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 430.0),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                border: Border.all(color: sc.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(SnapSymbols.info_outline, size: 19, color: sc.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Parent Folder Tap Action',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.heading(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: sc.iconBg,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: sc.iconBorder),
                            ),
                            child: Icon(SnapSymbols.close_rounded, size: 18, color: sc.muted),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Choose whether tapping a folder that contains subfolders opens its subfolder list or moves items immediately:',
                    style: AppTypography.body(fontSize: 13.5, color: sc.muted, height: 1.55),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '• Show Subfolder Picker: Display subfolders inside as a Folder Tree so you can select a specific location.\n'
                    '• Move Immediately: Move items straight into the tapped folder. $gestureLabel to see subfolders.',
                    style: AppTypography.body(
                      fontSize: 13,
                      color: sc.muted,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  void _showTagTapActionPicker(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final baseBodyStyle = AppTypography.body(
      fontSize: 13,
      color: sc.muted,
      height: 1.55,
    );
    final boldBodyStyle = AppTypography.body(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: sc.muted,
      height: 1.55,
    );

    final options = <Map<String, dynamic>>[
      {
        'key': 'tree',
        'title': 'Show Subfolder Picker',
        'subtitle': TextSpan(
          style: baseBodyStyle,
          children: [
            const TextSpan(text: 'Display subfolders inside as a '),
            TextSpan(text: 'Folder Tree', style: boldBodyStyle),
            const TextSpan(text: ' so you can select a '),
            TextSpan(text: 'specific location', style: boldBodyStyle),
            const TextSpan(text: '.'),
          ],
        ),
        'icon': SnapSymbols.snippet_folder_outlined,
      },
      {
        'key': 'move',
        'title': 'Move Immediately',
        'subtitle': TextSpan(
          style: baseBodyStyle,
          children: [
            const TextSpan(text: 'Move items straight into the tapped folder. '),
            TextSpan(
              text: isAndroid ? 'Touch and hold' : 'Right-click',
              style: boldBodyStyle,
            ),
            const TextSpan(text: ' to see subfolders.'),
          ],
        ),
        'icon': SnapSymbols.drive_file_move_outlined,
      },
    ];

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.85,
              width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 430.0),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                border: Border.all(color: sc.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Parent Folder Tap Action',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.heading(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: sc.iconBg,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: sc.iconBorder),
                            ),
                            child: Icon(SnapSymbols.close_rounded, size: 18, color: sc.muted),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ...options.map((opt) {
                    final key = opt['key'] as String;
                    final isSelected = _settingsService.tagTapSubfolderAction == key;
                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          _settingsService.setTagTapSubfolderAction(key);
                          Navigator.of(ctx).pop();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? sc.accent.withValues(alpha: 0.1)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: isSelected
                                ? Border.all(color: sc.accent.withValues(alpha: 0.35))
                                : null,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                opt['icon'] as IconData,
                                size: 20,
                                color: isSelected ? sc.accent : sc.muted,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      opt['title'] as String,
                                      style: AppTypography.body(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: isSelected
                                            ? sc.accent
                                            : (isDark ? Colors.white : Colors.black),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text.rich(opt['subtitle'] as TextSpan),
                                  ],
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 10),
                                Icon(SnapSymbols.check_rounded, size: 18, color: sc.accent),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  void _showAndroidTagPositionPicker(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final positionOptions = <Map<String, dynamic>>[
      {
        'key': 'top',
        'title': 'Top Header',
        'subtitle': 'Show folder tags below the top gallery header',
        'icon': SnapSymbols.keyboard_arrow_up_rounded,
      },
      {
        'key': 'bottom',
        'title': 'Bottom Bar',
        'subtitle': 'Merge folder tags into the bottom navigation blur bar',
        'icon': SnapSymbols.keyboard_arrow_down_rounded,
      },
    ];

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.85,
              width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 340.0),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Tag Bar Position',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.heading(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: Icon(SnapSymbols.close_rounded, size: 20, color: sc.muted),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  for (int i = 0; i < positionOptions.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        color: isDark ? const Color(0x14FFFFFF) : const Color(0x0F000000),
                      ),
                    Builder(
                      builder: (_) {
                        final opt = positionOptions[i];
                        final isSelected = opt['key'] == _settingsService.androidTagPosition;
                        return InkWell(
                          onTap: () {
                            _settingsService.setAndroidTagPosition(opt['key'] as String);
                            Navigator.of(ctx).pop();
                          },
                          borderRadius: BorderRadius.circular(10),
                          hoverColor: sc.menuHover,
                          splashColor: sc.rippleColor,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            child: Row(
                              children: [
                                Icon(
                                  opt['icon'] as IconData,
                                  size: 19,
                                  color: isSelected ? sc.accent : sc.muted,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        opt['title'] as String,
                                        style: AppTypography.body(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w400,
                                          color: isSelected
                                              ? sc.accent
                                              : (isDark ? Colors.white : Colors.black),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        opt['subtitle'] as String,
                                        style: AppTypography.body(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w400,
                                          color: sc.muted.withValues(alpha: 0.85),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isSelected)
                                  Icon(SnapSymbols.check_rounded, size: 18, color: sc.accent),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  void _showFolderSortPicker(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final sortOptions = <Map<String, dynamic>>[
      {
        'key': 'name_asc',
        'title': 'Name (A to Z)',
        'subtitle': 'Alphabetical order',
        'icon': SnapSymbols.sort_by_alpha_rounded,
      },
      {
        'key': 'name_desc',
        'title': 'Name (Z to A)',
        'subtitle': 'Reverse alphabetical order',
        'icon': SnapSymbols.sort_by_alpha_rounded,
      },
      {
        'key': 'items_desc',
        'title': 'Items (Most first)',
        'subtitle': 'Folders with most images at the top',
        'icon': SnapSymbols.photo_library_outlined,
      },
      {
        'key': 'items_asc',
        'title': 'Items (Fewest first)',
        'subtitle': 'Folders with fewest images at the top',
        'icon': SnapSymbols.photo_library_outlined,
      },
      {
        'key': 'date_desc',
        'title': 'Date (Newest first)',
        'subtitle': 'Recently modified folders first',
        'icon': SnapSymbols.calendar_today_outlined,
      },
      {
        'key': 'date_asc',
        'title': 'Date (Oldest first)',
        'subtitle': 'Oldest modified folders first',
        'icon': SnapSymbols.history_rounded,
      },
      {
        'key': 'frequent_desc',
        'title': 'Most Frequent',
        'subtitle': 'Folders you organize into most often first',
        'icon': SnapSymbols.star,
      },
    ];

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.85,
              width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 360.0),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
              ),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Folder Sort Order',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.heading(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black,
                              ),
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: Icon(SnapSymbols.close_rounded, size: 20, color: sc.muted),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: sortOptions.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: isDark ? const Color(0x14FFFFFF) : const Color(0x0F000000),
                          ),
                          itemBuilder: (context, index) {
                            final opt = sortOptions[index];
                            final isSelected = opt['key'] == _settingsService.folderSortOrder;

                            return InkWell(
                              onTap: () {
                                _settingsService.setFolderSortOrder(opt['key'] as String);
                                Navigator.of(ctx).pop();
                              },
                              borderRadius: BorderRadius.circular(10),
                              hoverColor: sc.menuHover,
                              splashColor: sc.rippleColor,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                child: Row(
                                  children: [
                                    Icon(
                                      opt['icon'] as IconData,
                                      size: 19,
                                      color: isSelected ? sc.accent : sc.muted,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            opt['title'] as String,
                                            style: AppTypography.body(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w400,
                                              color: isSelected
                                                  ? sc.accent
                                                  : (isDark ? Colors.white : Colors.black),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            opt['subtitle'] as String,
                                            style: AppTypography.body(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w400,
                                              color: sc.muted.withValues(alpha: 0.85),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (isSelected)
                                      Icon(
                                        SnapSymbols.check_rounded,
                                        size: 18,
                                        color: sc.accent,
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
      transitionBuilder: (ctx, anim1, anim2, child) {
        final curve = Curves.easeOutBack.transform(anim1.value);
        return Transform.scale(
          scale: 0.9 + (0.1 * curve),
          child: Opacity(
            opacity: anim1.value,
            child: child,
          ),
        );
      },
    );
  }

  Future<void> _changePermanentScreenshotFolder() async {
    if (kIsWeb) {
      // Browsers cannot persist permanent directory access and picking here
      // would overwrite the active Browse handle.
      return;
    }
    final dir = await PickerService.pickDirectory();
    if (dir != null) {
      _appViewModel.setPermanentScreenshotDir(dir);
    }
  }

  void _showFolderPathModal(
    BuildContext context, {
    required String title,
    required String path,
    required bool showChangeFolder,
  }) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.25),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
              borderRadius: BorderRadius.circular(14),
              sigmaX: 20,
              sigmaY: 20,
              solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
              blurOpacity: 0.85,
              width: (MediaQuery.sizeOf(ctx).width * 0.92).clamp(0.0, 420.0),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                border: Border.all(color: sc.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(SnapSymbols.folder_open_rounded, size: 20, color: sc.accent),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.heading(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: sc.iconBg,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: sc.iconBorder),
                            ),
                            child: Icon(SnapSymbols.close_rounded, size: 18, color: sc.muted),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: sc.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: sc.border),
                    ),
                    child: SelectableText(
                      path,
                      style: AppTypography.body(
                        fontSize: 12.5,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (showChangeFolder) ...[
                        Expanded(
                          child: _DialogActionBtn(
                            label: 'Change Folder',
                            isPrimary: false,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _changePermanentScreenshotFolder();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: _DialogActionBtn(
                          label: (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                              ? 'Open in Files'
                              : 'Open in File Explorer',
                          isPrimary: true,
                          onTap: () async {
                            Navigator.of(ctx).pop();
                            final opened = await locator<FileService>().openInFileManager(path);
                            if (!opened) {
                              locator<NotificationService>().showSnackBar(
                                'Could not open folder in file manager',
                                isError: true,
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: AppSprings.dialogTransitionBuilder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final isPc = !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux || defaultTargetPlatform == TargetPlatform.macOS);
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    // Filter checks — section-level matchers reveal all platform-eligible tiles in a section
    final matchAppearance = _matchesQuery(['appearance']);
    final matchPerformance = _matchesQuery(['performance & battery', 'performance', 'battery']);
    final matchFolders = _matchesQuery(['folders & tags', 'folders', 'tags']);
    final matchFeedback = _matchesQuery(['sound & haptics', 'sound', 'haptics', 'feedback']);
    final matchSecurity = _matchesQuery(['security']);
    final matchStorage = _matchesQuery(['storage & locations', 'storage', 'locations']);
    final matchDebug = _matchesQuery(['developer & debug', 'developer', 'debug']);

    final showTheme = matchAppearance ||
        _matchesQuery(['theme', 'dark mode', 'light mode', 'appearance', 'color']);
    final showFontSize = matchAppearance ||
        _matchesQuery(['font', 'size', 'text', 'scale', 'normal', 'medium', 'large', 'appearance', 'readability']);
    final showBlur = matchAppearance ||
        _matchesQuery(['blur', 'effects', 'transparency', 'disable blur', 'performance', 'appearance']);
    final showBatterySaver = matchPerformance ||
        _matchesQuery(['battery', 'blur', 'battery saver', 'low battery', 'performance', 'power']);
    final showBatterySlider = showBatterySaver;
    final showFolderSort = matchFolders ||
        _matchesQuery(['folder', 'folders', 'sort', 'folder sort order', 'tags', 'alphabetical', 'items', 'date']);
    final showTagTapAction = matchFolders ||
        _matchesQuery(['tag', 'tags', 'tap', 'subfolder', 'sub-folder', 'tree', 'move', 'parent', 'folder', 'folders']);
    final showAndroidTagPosition = isAndroid &&
        (matchFolders || _matchesQuery(['tag', 'tags', 'position', 'top', 'bottom', 'navigation', 'layout', 'folders']));
    final showSound = matchFeedback ||
        _matchesQuery(['sound', 'audio', 'music', 'effects', 'feedback', 'haptics']);
    final showVibration = matchFeedback ||
        _matchesQuery(['vibration', 'haptic', 'haptics', 'tactile', 'feedback']);
    final showBinAuth = !kIsWeb &&
        !isWindows &&
        (matchSecurity || _matchesQuery(['bin', 'security', 'auth', 'biometric', 'fingerprint', 'password', 'trash', 'lock']));
    final showScreenshotFolder = !kIsWeb &&
        (matchStorage || _matchesQuery(['storage', 'locations', 'folder', 'folders', 'screenshot', 'permanent', 'path', 'browse']));
    final showActiveBrowseFolder = _appViewModel.screenshotDir != null &&
        (matchStorage || _matchesQuery(['storage', 'locations', 'folder', 'folders', 'screenshot', 'permanent', 'path', 'browse']));
    final showStorage = showScreenshotFolder || showActiveBrowseFolder;
    final showDebug = kDebugMode &&
        (matchDebug || _matchesQuery(['debug', 'developer', 'tools', 'icons', 'diagnostics']));

    final hasAppearance = showTheme || showFontSize || showBlur;
    final hasPerformance = showBatterySaver || showBatterySlider;
    final hasFolders = showFolderSort || showTagTapAction || showAndroidTagPosition;
    final hasFeedback = showSound || showVibration;
    final hasSecurity = showBinAuth;
    final hasStorage = showStorage;
    final hasDebug = showDebug;

    return EscBackScope(
      child: Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: SafeArea(
        child: Column(
          children: [
            // ── Top Navigation Bar (Full width across window) ──────────
            Container(
              key: const Key('settings_top_nav_bar'),
              width: double.infinity,
              padding: EdgeInsets.symmetric(
                horizontal: isPc ? 24 : 16,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: isDark ? const Color(0x18FFFFFF) : const Color(0x10000000),
                    width: 1.0,
                  ),
                ),
              ),
              child: Row(
                children: [
                  // Back button
                  _TopBarCircleButton(
                    icon: SnapSymbols.arrow_back_ios_new,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                'Settings',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.heading(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black,
                                ),
                              ),
                            ),
                            if (isPc && !isWindows && !_settingsService.isBinPasswordSet) ...[
                              const SizedBox(width: 8),
                              Tooltip(
                                message: 'Bin Password Not Set (Click to configure)',
                                child: _BlinkingYellowDot(onTap: _scrollToAndPulseBinAuth),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),

                // ── Settings Content Area (Centered constrained width) ─────
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        children: [
                          // ── Search Bar matching settings.png ────────────────
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    height: 44,
                    decoration: BoxDecoration(
                      color: _isSearchFocused
                          ? Color.alphaBlend(
                              sc.accent.withValues(alpha: isDark ? 0.08 : 0.06),
                              sc.surfaceElevated,
                            )
                          : sc.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isSearchFocused
                            ? sc.accent.withValues(alpha: 0.45)
                            : sc.border,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(
                          SnapSymbols.search_rounded,
                          size: 20,
                          color: _isSearchFocused
                              ? sc.accent
                              : sc.muted.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            focusNode: _searchFocusNode,
                            onChanged: (val) => setState(() => _searchQuery = val),
                            style: TextStyle(
                              fontFamily: 'JetBrains Mono',
                              fontSize: 13,
                              color: isDark ? Colors.white : Colors.black,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Search settings...',
                              hintStyle: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 13,
                                color: sc.muted.withValues(alpha: 0.5),
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        if (_searchQuery.isNotEmpty)
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  SnapSymbols.clear_rounded,
                                  size: 16,
                                  color: sc.muted.withValues(alpha: 0.7),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // ── Settings Sections Scroll View ──────────────────
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                    physics: const BouncingScrollPhysics(),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      // ── APPEARANCE ──────────────────────────────
                      if (hasAppearance) ...[
                        _buildSectionHeader('APPEARANCE', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showTheme)
                              _SettingsTile(
                                icon: SnapSymbols.palette_outlined,
                                title: 'Theme',
                                subtitle: 'Choose between light, dark, or system theme',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _getThemeShortLabel(_settingsService.themeMode),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12,
                                          color: sc.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      SnapSymbols.chevron_right_rounded,
                                      size: 19,
                                      color: sc.muted,
                                    ),
                                  ],
                                ),
                                onTap: () => _showThemePicker(context),
                              ),
                            if (showTheme && (showFontSize || showBlur)) _buildDivider(isDark),
                            if (showFontSize)
                              _SettingsTile(
                                icon: SnapSymbols.display_settings,
                                title: 'Text Size',
                                subtitle: 'Adjust text readability across the app',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        SettingsService.getFontScaleLabel(
                                          _settingsService.fontScalePreset,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12,
                                          color: sc.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      SnapSymbols.chevron_right_rounded,
                                      size: 19,
                                      color: sc.muted,
                                    ),
                                  ],
                                ),
                                onTap: () => _showFontSizePicker(context),
                              ),
                            if (showFontSize && showBlur) _buildDivider(isDark),
                            if (showBlur)
                              _SettingsTile(
                                icon: SnapSymbols.blur_on_rounded,
                                title: 'Disable Blur',
                                subtitle: 'Turn off background blur effects across the app',
                                trailing: _buildSwitch(
                                  value: _settingsService.disableBlur,
                                  sc: sc,
                                  isDark: isDark,
                                  onChanged: (val) => _settingsService.setDisableBlur(val),
                                ),
                                onTap: () => _settingsService.setDisableBlur(!_settingsService.disableBlur),
                              ),
                          ],
                        ),
                      ],

                      // ── PERFORMANCE & BATTERY ───────────────────
                      if (hasPerformance) ...[
                        _buildSectionHeader('PERFORMANCE & BATTERY', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showBatterySaver)
                              _SettingsTile(
                                icon: SnapSymbols.battery_saver_rounded,
                                title: 'Disable Blur on Low Battery',
                                subtitle: 'Automatically turn off blur when battery is low to save power',
                                trailing: _buildSwitch(
                                  value: _settingsService.disableBlurLowBattery,
                                  sc: sc,
                                  isDark: isDark,
                                  onChanged: (val) => _settingsService.setDisableBlurLowBattery(val),
                                ),
                                onTap: () => _settingsService.setDisableBlurLowBattery(
                                  !_settingsService.disableBlurLowBattery,
                                ),
                              ),
                            if (showBatterySaver && showBatterySlider) _buildDivider(isDark),
                            if (showBatterySlider)
                              _buildLowBatterySliderTile(
                                isDark: isDark,
                                sc: sc,
                                isEnabled: _settingsService.disableBlurLowBattery && !_settingsService.disableBlur,
                              ),
                          ],
                        ),
                      ],

                      // ── FOLDERS & TAGS ──────────────────────────
                      if (hasFolders) ...[
                        _buildSectionHeader('FOLDERS & TAGS', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showFolderSort)
                              _SettingsTile(
                                icon: SnapSymbols.sort_rounded,
                                title: 'Folder Sort Order',
                                subtitle: 'Choose how folder tags are ordered in the gallery',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        SettingsService.getFolderSortLabel(_settingsService.folderSortOrder),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12,
                                          color: sc.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      SnapSymbols.chevron_right_rounded,
                                      size: 19,
                                      color: sc.muted,
                                    ),
                                  ],
                                ),
                                onTap: () => _showFolderSortPicker(context),
                              ),
                            if (showFolderSort && (showTagTapAction || showAndroidTagPosition)) _buildDivider(isDark),
                            if (showTagTapAction)
                              _SettingsTile(
                                icon: SnapSymbols.snippet_folder_outlined,
                                title: 'Parent Folder Tap Action',
                                titleSuffix: Tooltip(
                                  message: 'How this works',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: () => _showSubfolderTapInfo(context),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                        SnapSymbols.info_outline,
                                        size: 15,
                                        color: sc.muted,
                                      ),
                                    ),
                                  ),
                                ),
                                subtitle: 'If a folder contains subfolders, choose to open subfolder list or move immediately.',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _settingsService.isTagTapShowsTree ? 'Picker' : 'Move',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12,
                                          color: sc.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      SnapSymbols.chevron_right_rounded,
                                      size: 19,
                                      color: sc.muted,
                                    ),
                                  ],
                                ),
                                onTap: () => _showTagTapActionPicker(context),
                              ),
                            if (showTagTapAction && showAndroidTagPosition) _buildDivider(isDark),
                            if (showAndroidTagPosition)
                              _SettingsTile(
                                icon: SnapSymbols.label,
                                title: 'Tag Bar Position',
                                subtitle: 'Choose where the folder tag bar appears in the gallery',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _settingsService.isAndroidTagsAtBottom ? 'Bottom' : 'Top',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'JetBrains Mono',
                                          fontSize: 12,
                                          color: sc.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      SnapSymbols.chevron_right_rounded,
                                      size: 19,
                                      color: sc.muted,
                                    ),
                                  ],
                                ),
                                onTap: () => _showAndroidTagPositionPicker(context),
                              ),
                          ],
                        ),
                      ],

                      // ── SOUND & HAPTICS ─────────────────────────
                      if (hasFeedback) ...[
                        _buildSectionHeader('SOUND & HAPTICS', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showSound)
                              _SettingsTile(
                                icon: SnapSymbols.volume_up,
                                title: 'Sound Effects',
                                subtitle: 'Play subtle audio cues on organize actions',
                                trailing: _buildSwitch(
                                  value: _settingsService.soundEnabled,
                                  sc: sc,
                                  isDark: isDark,
                                  onChanged: (val) => _settingsService.setSoundEnabled(val),
                                ),
                                onTap: () => _settingsService.setSoundEnabled(!_settingsService.soundEnabled),
                              ),
                            if (showSound && showVibration) _buildDivider(isDark),
                            if (showVibration)
                              _SettingsTile(
                                icon: SnapSymbols.vibration,
                                title: 'Vibration',
                                subtitle: 'Tactile haptic feedback when moving or deleting',
                                trailing: _buildSwitch(
                                  value: _settingsService.vibrationEnabled,
                                  sc: sc,
                                  isDark: isDark,
                                  onChanged: (val) => _settingsService.setVibrationEnabled(val),
                                ),
                                onTap: () => _settingsService.setVibrationEnabled(!_settingsService.vibrationEnabled),
                              ),
                          ],
                        ),
                      ],

                      // ── SECURITY ────────────────────────────────
                      if (hasSecurity) ...[
                        _buildSectionHeader('SECURITY', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showBinAuth)
                              KeyedSubtree(
                                key: _binAuthKey,
                                child: AnimatedBuilder(
                                  animation: _pulseAnimation,
                                  builder: (context, child) {
                                    final pulseVal = 1.0 - _pulseAnimation.value;
                                    final isPulsing = _pulseController.isAnimating;
                                    final Color? pulseBg = isPulsing
                                        ? const Color(0xFFF59E0B).withValues(alpha: 0.16 * pulseVal)
                                        : null;

                                    return Container(
                                      decoration: BoxDecoration(
                                        color: pulseBg,
                                        borderRadius: BorderRadius.circular(14),
                                        border: isPulsing
                                            ? Border.all(
                                                color: const Color(0xFFF59E0B).withValues(alpha: 0.65 * pulseVal),
                                                width: 1.5,
                                              )
                                            : null,
                                      ),
                                      child: child,
                                    );
                                  },
                                  child: _SettingsTile(
                                    icon: SnapSymbols.security_rounded,
                                    title: 'Bin Authentication',
                                    titleSuffix: (isPc && !_settingsService.isBinPasswordSet)
                                        ? _BlinkingYellowDot(onTap: _scrollToAndPulseBinAuth)
                                        : null,
                                    subtitle: isPc
                                        ? (_settingsService.isBinPasswordSet
                                            ? (_settingsService.binAuthEnabled
                                                ? 'Password required to open Bin'
                                                : 'Password configured (Protection disabled)')
                                            : 'Require password to open Bin (No password set)')
                                        : 'Require biometrics or device credentials to open Bin',
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (isPc && _settingsService.isBinPasswordSet)
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              minimumSize: Size.zero,
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            ),
                                            onPressed: () => _showCreateBinPasswordDialog(context),
                                            child: Text(
                                              'Change',
                                              style: TextStyle(
                                                fontFamily: 'JetBrains Mono',
                                                fontSize: 11,
                                                color: sc.accent,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        _buildSwitch(
                                          value: isPc
                                              ? (_settingsService.isBinPasswordSet && _settingsService.binAuthEnabled)
                                              : _settingsService.binAuthEnabled,
                                          sc: sc,
                                          isDark: isDark,
                                          onChanged: (val) => _handleBinAuthToggle(val, isPc),
                                        ),
                                      ],
                                    ),
                                    onTap: () {
                                      if (isPc && !_settingsService.isBinPasswordSet) {
                                        _showCreateBinPasswordDialog(context);
                                      } else {
                                        final current = isPc
                                            ? (_settingsService.isBinPasswordSet && _settingsService.binAuthEnabled)
                                            : _settingsService.binAuthEnabled;
                                        _handleBinAuthToggle(!current, isPc);
                                      }
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],

                      // ── SYSTEM & STORAGE ────────────────────────
                      if (hasStorage) ...[
                        _buildSectionHeader('STORAGE & LOCATIONS', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            if (showScreenshotFolder)
                              _SettingsTile(
                                icon: SnapSymbols.folder_special_rounded,
                                title: 'Screenshot Folder',
                                subtitle: _appViewModel.permanentScreenshotDir ?? 'Not configured (Tap to choose)',
                                subtitleMaxLines: 1,
                                subtitleOverflow: TextOverflow.ellipsis,
                                trailing: Icon(
                                  SnapSymbols.drive_file_move_outline,
                                  size: 19,
                                  color: sc.muted,
                                ),
                                onTap: () {
                                  final path = _appViewModel.permanentScreenshotDir;
                                  if (path != null) {
                                    _showFolderPathModal(
                                      context,
                                      title: 'Screenshot Folder',
                                      path: path,
                                      showChangeFolder: true,
                                    );
                                  } else {
                                    _changePermanentScreenshotFolder();
                                  }
                                },
                              ),
                            if (showScreenshotFolder && showActiveBrowseFolder)
                              _buildDivider(isDark),
                            if (showActiveBrowseFolder)
                              _SettingsTile(
                                icon: SnapSymbols.folder_open_rounded,
                                title: 'Active Browse Folder',
                                subtitle: _appViewModel.screenshotDir!,
                                subtitleMaxLines: 1,
                                subtitleOverflow: TextOverflow.ellipsis,
                                trailing: Icon(
                                  SnapSymbols.chevron_right_rounded,
                                  size: 19,
                                  color: sc.muted,
                                ),
                                onTap: () => _showFolderPathModal(
                                  context,
                                  title: 'Active Browse Folder',
                                  path: _appViewModel.screenshotDir!,
                                  showChangeFolder: false,
                                ),
                              ),
                          ],
                        ),
                      ],

                      // ── DEVELOPER & DEBUG ────────────────────────
                      if (kDebugMode && hasDebug) ...[
                        _buildSectionHeader('DEVELOPER & DEBUG', sc),
                        _buildCardContainer(
                          isDark: isDark,
                          sc: sc,
                          children: [
                            _SettingsTile(
                              icon: SnapSymbols.bug_report,
                              title: 'Debug Tools',
                              subtitle: 'Developer settings, icon tester & runtime diagnostics',
                              trailing: Icon(
                                SnapSymbols.chevron_right,
                                size: 19,
                                color: sc.muted,
                              ),
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const DebugView()),
                                );
                              },
                            ),
                          ],
                        ),
                      ],

                      if (!hasAppearance && !hasPerformance && !hasFolders && !hasFeedback && !hasSecurity && !hasStorage && !(kDebugMode && hasDebug))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Center(
                            child: Text(
                              'No settings found matching "$_searchQuery"',
                              style: TextStyle(
                                fontFamily: 'JetBrains Mono',
                                fontSize: 13,
                                color: sc.muted,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  ),
),
),
),
);
  }

  Widget _buildSectionHeader(String title, SnapgroveColors sc) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, top: 22, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontFamily: 'JetBrains Mono',
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: sc.muted.withValues(alpha: 0.65),
        ),
      ),
    );
  }

  Widget _buildCardContainer({
    required bool isDark,
    required SnapgroveColors sc,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: sc.border,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _buildDivider(bool isDark) {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 52,
      endIndent: 12,
      color: isDark ? const Color(0xFF1A1A1E) : const Color(0x0E000000),
    );
  }

  Widget _buildSwitch({
    required bool value,
    required SnapgroveColors sc,
    required bool isDark,
    required ValueChanged<bool> onChanged,
  }) {
    return M3Switch(
      value: value,
      activeColor: sc.accent,
      onChanged: onChanged,
    );
  }

  Widget _buildLowBatterySliderTile({
    required bool isDark,
    required SnapgroveColors sc,
    required bool isEnabled,
  }) {
    final threshold = _settingsService.lowBatteryThreshold;
    final effectiveColor = isEnabled ? (isDark ? Colors.white : Colors.black) : sc.muted.withValues(alpha: 0.5);

    return Opacity(
      opacity: isEnabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  SnapSymbols.battery_charging_full_rounded,
                  size: 20,
                  color: effectiveColor,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Low Battery Threshold',
                    style: AppTypography.heading(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: effectiveColor,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: threshold == 0 ? sc.muted.withValues(alpha: 0.15) : sc.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    threshold == 0 ? 'Off' : '${threshold.toInt()}%',
                    style: TextStyle(
                      fontFamily: 'JetBrains Mono',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: threshold == 0 ? sc.muted : sc.accent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: sc.accent,
                inactiveTrackColor: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                thumbColor: sc.accent,
                overlayColor: sc.accent.withValues(alpha: 0.15),
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: MouseRegion(
                cursor: isEnabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
                child: Slider(
                  value: threshold.clamp(0.0, 100.0),
                  min: 0,
                  max: 100,
                  label: threshold == 0 ? 'Off' : '${threshold.toInt()}%',
                  onChanged: isEnabled
                      ? (val) {
                          _settingsService.setLowBatteryThreshold(val);
                        }
                      : null,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Off (0%)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 10,
                        fontWeight: threshold == 0 ? FontWeight.w700 : FontWeight.normal,
                        color: threshold == 0 ? sc.accent : sc.muted.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      'On (100%)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 10,
                        fontWeight: threshold == 100 ? FontWeight.w700 : FontWeight.normal,
                        color: threshold == 100 ? sc.accent : sc.muted.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getThemeShortLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System';
      case ThemeMode.dark:
        return 'Dark';
      case ThemeMode.light:
        return 'Light';
    }
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? titleSuffix;
  final String subtitle;
  final int? subtitleMaxLines;
  final TextOverflow? subtitleOverflow;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.titleSuffix,
    required this.subtitle,
    this.subtitleMaxLines,
    this.subtitleOverflow,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;

    return InkWell(
      onTap: onTap,
      mouseCursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      hoverColor: sc.menuHover,
      focusColor: sc.menuHover,
      splashColor: sc.rippleColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: isDark ? Colors.white : Colors.black87,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.heading(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                      if (titleSuffix != null) ...[
                        const SizedBox(width: 8),
                        titleSuffix!,
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: subtitleMaxLines,
                    overflow: subtitleOverflow,
                    style: AppTypography.body(
                      fontSize: 12,
                      color: sc.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 10),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: trailing!,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TopBarCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _TopBarCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(19),
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isDark ? const Color(0x22FFFFFF) : const Color(0x0F000000),
              border: Border.all(
                color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
              ),
            ),
            child: Icon(
              icon,
              size: 20,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Blinking Yellow Notification Dot ─────────────────────────────────────────

class _BlinkingYellowDot extends StatefulWidget {
  final VoidCallback? onTap;

  const _BlinkingYellowDot({this.onTap});

  @override
  State<_BlinkingYellowDot> createState() => _BlinkingYellowDotState();
}

class _BlinkingYellowDotState extends State<_BlinkingYellowDot> with SingleTickerProviderStateMixin {
  static const double _dotSize = 8.0;
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.25, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedBuilder(
        animation: _animation,
        builder: (context, child) {
          final val = _animation.value;
          return Container(
            width: _dotSize + 8,
            height: _dotSize + 8,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFFF59E0B).withValues(alpha: 0.2 * val),
            ),
            child: Container(
              width: _dotSize,
              height: _dotSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFF59E0B).withValues(alpha: val),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.6 * val),
                    blurRadius: 4 * val,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
}

// ── Create PC Bin Password Dialog ────────────────────────────────────────────

class _CreateBinPasswordDialog extends StatefulWidget {
  final SettingsService settings;

  const _CreateBinPasswordDialog({required this.settings});

  @override
  State<_CreateBinPasswordDialog> createState() => _CreateBinPasswordDialogState();
}

class _CreateBinPasswordDialogState extends State<_CreateBinPasswordDialog> {
  final TextEditingController _currentPasswordController = TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();
  final TextEditingController _hintController = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _errorMessage;

  bool get _isChanging => widget.settings.isBinPasswordSet;

  @override
  void initState() {
    super.initState();
    if (widget.settings.binPasswordHint != null) {
      _hintController.text = widget.settings.binPasswordHint!;
    }
  }

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    _hintController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final currentPass = _currentPasswordController.text;
    final newPass = _newPasswordController.text;
    final confirmPass = _confirmPasswordController.text;

    if (_isChanging && !widget.settings.verifyBinPassword(currentPass)) {
      setState(() => _errorMessage = 'Current password is incorrect.');
      return;
    }

    if (newPass.isEmpty) {
      setState(() => _errorMessage = 'Password cannot be empty.');
      return;
    }

    if (newPass != confirmPass) {
      setState(() => _errorMessage = 'Passwords do not match.');
      return;
    }

    await widget.settings.setBinPassword(
      newPass,
      hint: _hintController.text.trim(),
    );
    await widget.settings.setBinAuthEnabled(true);

    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;

    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Material(
            color: Colors.transparent,
            child: AppBlur(
          borderRadius: BorderRadius.circular(14),
          sigmaX: 20,
          sigmaY: 20,
          solidColor: isDark ? const Color(0xFF0A0A0B) : Colors.white,
          blurOpacity: 0.85,
          width: screenWidth * 0.92 > 380 ? 380 : screenWidth * 0.92,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            border: Border.all(
              color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(SnapSymbols.shield_outlined, size: 20, color: sc.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _isChanging ? 'Change Bin Password' : 'Create Bin Password',
                      style: AppTypography.heading(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _isChanging
                    ? 'Enter your current password before setting a new one.'
                    : 'Set a password to protect deleted screenshots in Bin.',
                style: AppTypography.body(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: sc.muted,
                ),
              ),
              const SizedBox(height: 18),
              if (_isChanging) ...[
                _buildInputField(
                  controller: _currentPasswordController,
                  hintText: 'Current Password',
                  obscureText: _obscureCurrent,
                  isDark: isDark,
                  sc: sc,
                  onToggleObscure: () => setState(() => _obscureCurrent = !_obscureCurrent),
                  autofocus: true,
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 10),
              ],
              // New Password
              _buildInputField(
                controller: _newPasswordController,
                hintText: 'New Password',
                obscureText: _obscureNew,
                isDark: isDark,
                sc: sc,
                onToggleObscure: () => setState(() => _obscureNew = !_obscureNew),
                autofocus: !_isChanging,
              ),
              const SizedBox(height: 10),
              // Confirm Password
              _buildInputField(
                controller: _confirmPasswordController,
                hintText: 'Confirm Password',
                obscureText: _obscureConfirm,
                isDark: isDark,
                sc: sc,
                onToggleObscure: () => setState(() => _obscureConfirm = !_obscureConfirm),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              // Optional Hint
              _buildInputField(
                controller: _hintController,
                hintText: 'Password Hint (Optional)',
                obscureText: false,
                isDark: isDark,
                sc: sc,
                onSubmitted: (_) => _submit(),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  style: AppTypography.body(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w400,
                    color: sc.deleteRed,
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: _DialogActionBtn(
                      label: 'Cancel',
                      isPrimary: false,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DialogActionBtn(
                      label: 'Save',
                      isPrimary: true,
                      onTap: _submit,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    ),
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String hintText,
    required bool obscureText,
    required bool isDark,
    required SnapgroveColors sc,
    VoidCallback? onToggleObscure,
    bool autofocus = false,
    ValueChanged<String>? onSubmitted,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141414) : const Color(0xFFF7F7F7),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: autofocus,
              obscureText: obscureText,
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              onSubmitted: onSubmitted,
              style: AppTypography.body(
                fontSize: 13,
                fontWeight: FontWeight.w400,
                color: isDark ? Colors.white : Colors.black,
              ),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: AppTypography.body(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: sc.muted.withValues(alpha: 0.5),
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (onToggleObscure != null)
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: Icon(
                obscureText ? SnapSymbols.visibility_off_outlined : SnapSymbols.visibility_outlined,
                size: 17,
                color: sc.muted,
              ),
              onPressed: onToggleObscure,
            ),
        ],
      ),
    );
  }
}

class _DialogActionBtn extends StatelessWidget {
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _DialogActionBtn({
    required this.label,
    required this.isPrimary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final Color bgColor = isPrimary ? sc.accent : Colors.transparent;
    final Color fgColor = isPrimary
        ? (sc.accent.computeLuminance() > 0.4 ? Colors.black : Colors.white)
        : sc.muted;

    return Container(
      constraints: const BoxConstraints(minHeight: 38),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          hoverColor: isPrimary ? Colors.black.withValues(alpha: 0.1) : sc.menuHover,
          splashColor: isPrimary ? Colors.white.withValues(alpha: 0.2) : sc.rippleColor,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
            child: Center(
              child: Text(
                label,
                style: AppTypography.button(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: fgColor,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
