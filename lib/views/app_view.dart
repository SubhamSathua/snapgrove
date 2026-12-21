import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_log.dart';
import '../viewmodels/app_view_model.dart';
import '../theme/app_theme.dart';
import '../services/notification_service.dart';
import '../services/settings_service.dart';
import '../core/locator.dart';
import 'landing_page.dart';

class SnapgroveApp extends StatelessWidget {
  final AppViewModel viewModel;

  const SnapgroveApp({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, child) {
        return MaterialApp(
          title: 'Snapgrove',
          debugShowCheckedModeBanner: false,
          navigatorObservers: [
            if (kDebugMode) AppLogNavigatorObserver(),
          ],
          scaffoldMessengerKey: locator<NotificationService>().messengerKey,
          themeMode: viewModel.themeMode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          builder: (context, child) {
            final Brightness platformBrightness =
                MediaQuery.platformBrightnessOf(context);
            final bool isDark = viewModel.themeMode == ThemeMode.dark ||
                (viewModel.themeMode == ThemeMode.system &&
                    platformBrightness == Brightness.dark);
            final theme = isDark ? AppTheme.dark() : AppTheme.light();
            final appShell = AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
                statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
                systemNavigationBarContrastEnforced: false,
              ),
              child: AnimatedTheme(
                data: theme,
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeInOutQuart,
                child: child!,
              ),
            );

            if (!locator.isRegistered<SettingsService>()) {
              return appShell;
            }
            final settings = locator<SettingsService>();
            return ListenableBuilder(
              listenable: settings,
              builder: (ctx, _) {
                final mq = MediaQuery.of(ctx);
                final combined = mq.textScaler.scale(1.0) * settings.fontScaleFactor;
                return MediaQuery(
                  data: mq.copyWith(
                    textScaler: TextScaler.linear(combined.clamp(0.85, 1.45)),
                  ),
                  child: appShell,
                );
              },
            );
          },
          home: Stack(
            children: [
              BackgroundCurtain(themeMode: viewModel.themeMode),
              LandingPage(viewModel: viewModel),
            ],
          ),
        );
      },
    );
  }
}

class BackgroundCurtain extends StatefulWidget {
  final ThemeMode themeMode;

  const BackgroundCurtain({super.key, required this.themeMode});

  @override
  State<BackgroundCurtain> createState() => _BackgroundCurtainState();
}

class _BackgroundCurtainState extends State<BackgroundCurtain> {
  Color? _baseColor;
  Color? _curtainColor;
  bool _isAnimating = false;
  Brightness? _lastPlatformBrightness;

  bool _isDarkFor(ThemeMode themeMode, Brightness platformBrightness) {
    return themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system &&
            platformBrightness == Brightness.dark);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final previous = _lastPlatformBrightness;
    if (previous != null &&
        previous != platformBrightness &&
        widget.themeMode == ThemeMode.system) {
      final oldWasDark = _isDarkFor(widget.themeMode, previous);
      final newIsDark = _isDarkFor(widget.themeMode, platformBrightness);
      if (oldWasDark != newIsDark) {
        _startCurtain(oldWasDark, newIsDark);
      }
    }
    _lastPlatformBrightness = platformBrightness;
  }

  void _startCurtain(bool oldWasDark, bool newIsDark) {
    _baseColor =
        oldWasDark ? const Color(0xFF000000) : const Color(0xFFffffff);
    _curtainColor =
        newIsDark ? const Color(0xFF000000) : const Color(0xFFffffff);
    _isAnimating = true;
  }

  @override
  void didUpdateWidget(BackgroundCurtain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.themeMode != oldWidget.themeMode) {
      final Brightness platformBrightness =
          MediaQuery.platformBrightnessOf(context);

      final bool oldWasDark =
          _isDarkFor(oldWidget.themeMode, platformBrightness);
      final bool newIsDark =
          _isDarkFor(widget.themeMode, platformBrightness);

      if (oldWasDark != newIsDark) {
        _startCurtain(oldWasDark, newIsDark);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Brightness platformBrightness =
        MediaQuery.platformBrightnessOf(context);
    final bool isDark = _isDarkFor(widget.themeMode, platformBrightness);
    final Color currentColor =
        isDark ? const Color(0xFF000000) : const Color(0xFFffffff);

    if (!_isAnimating) {
      return Container(color: currentColor);
    }

    return Stack(
      children: [
        Container(color: _baseColor),
        TweenAnimationBuilder<double>(
          key: ValueKey<String>(
            '${widget.themeMode.name}-${isDark ? 'dark' : 'light'}',
          ),
          tween: Tween<double>(begin: -1.0, end: 0.0),
          duration: const Duration(milliseconds: 800),
          curve: Curves.easeInOutQuart,
          onEnd: () => setState(() => _isAnimating = false),
          builder: (context, value, child) {
            return FractionalTranslation(
              translation: Offset(0, value),
              child: Container(color: _curtainColor),
            );
          },
        ),
      ],
    );
  }
}
