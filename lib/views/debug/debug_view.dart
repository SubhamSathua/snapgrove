import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../widgets/esc_back_scope.dart';
import '../../core/locator.dart';
import '../../services/battery_service.dart';
import '../../services/settings_service.dart';
import '../../theme/app_blur.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';
import '../widgets/m3_switch.dart';
import 'icons_debug_view.dart';
import 'logs_debug_view.dart';

class DebugView extends StatefulWidget {
  const DebugView({super.key});

  @override
  State<DebugView> createState() => _DebugViewState();
}

class _DebugViewState extends State<DebugView> {
  final SettingsService _settingsService = locator<SettingsService>();
  double? _batteryPercent;

  @override
  void initState() {
    super.initState();
    _settingsService.addListener(_onSettingsChanged);
    _batteryPercent = _settingsService.batteryLevelPercent;
    _loadBattery();
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadBattery() async {
    try {
      final info = await locator<BatteryService>().getBatteryInfo();
      if (mounted && info?.level != null) {
        setState(() {
          _batteryPercent = info!.level!.toDouble();
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sc = context.snapgroveColors;
    final width = MediaQuery.of(context).size.width;
    final contentMax = width >= 900 ? 760.0 : (width >= 600 ? 640.0 : double.infinity);

    return EscBackScope(
      child: Scaffold(
      backgroundColor: sc.surfaceSubtle,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context, isDark, sc),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentMax),
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                    physics: const BouncingScrollPhysics(),
                    children: [
                      // Section 1: Developer Settings
                      _buildSectionHeader('DEVELOPER SETTINGS', sc),
                      _buildCardContainer(
                        sc: sc,
                        children: [
                          _buildSwitchTile(
                            sc: sc,
                            title: 'Enable Debug Tools',
                            subtitle:
                                'Toggles debug features across the app. In release builds, kDebugMode is false and debug tools are completely stripped at compile time.',
                            value: _settingsService.debugModeEnabled,
                            onChanged: (val) => _settingsService.setDebugModeEnabled(val),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

                      // Section 2: Debug Tools List
                      if (kDebugMode) ...[
                        _buildSectionHeader('DEBUG TOOLS', sc),
                        _buildCardContainer(
                          sc: sc,
                          children: [
                            _buildNavigationTile(
                              sc: sc,
                              icon: SnapSymbols.palette,
                              title: 'Material 3 Symbols Tester (iconsDebug)',
                              subtitle:
                                  'Interactive variable font axis tester, ligatures, JSON config & Flutter snippet generator',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const IconsDebugView(),
                                  ),
                                );
                              },
                            ),
                            _buildDivider(sc),
                            _buildNavigationTile(
                              sc: sc,
                              icon: SnapSymbols.code,
                              title: 'App Logs (AppLog)',
                              subtitle:
                                  'Live in-memory debug log viewer with level/tag filters, search, and .log export',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const LogsDebugView(),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                      ],

                      // Section 3: App Runtime Diagnostics
                      _buildSectionHeader('APP RUNTIME DIAGNOSTICS', sc),
                      _buildCardContainer(
                        sc: sc,
                        children: [
                          _buildDiagnosticTile(
                            sc: sc,
                            icon: SnapSymbols.display_settings,
                            label: 'Platform Target',
                            value: '${defaultTargetPlatform.name}${kIsWeb ? ' (Web)' : ''}',
                          ),
                          _buildDivider(sc),
                          _buildDiagnosticTile(
                            sc: sc,
                            icon: SnapSymbols.bug_report,
                            label: 'kDebugMode',
                            valueWidget: _buildActiveBadge(
                              label: kDebugMode ? 'true' : 'false',
                              isActive: kDebugMode,
                              sc: sc,
                            ),
                          ),
                          _buildDivider(sc),
                          _buildDiagnosticTile(
                            sc: sc,
                            icon: SnapSymbols.blur_on,
                            label: 'AppBlur Shaders',
                            value: AppBlur.isBlurDisabled
                                ? 'Disabled (Solid fallback)'
                                : 'Active (BackdropFilter)',
                          ),
                          _buildDivider(sc),
                          _buildDiagnosticTile(
                            sc: sc,
                            icon: SnapSymbols.battery_charging_full,
                            label: 'Battery Level',
                            value: _batteryPercent != null
                                ? '${_batteryPercent!.toStringAsFixed(0)}%'
                                : (_settingsService.batteryLevelPercent != null
                                    ? '${_settingsService.batteryLevelPercent!.toStringAsFixed(0)}%'
                                    : 'N/A'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildTopBar(BuildContext context, bool isDark, SnapgroveColors sc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppBlur.getBackgroundColor(
          sc.surfaceElevated.withValues(alpha: 0.85),
        ),
        border: Border(
          bottom: BorderSide(
            color: sc.hairline,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              SnapSymbols.arrow_back,
              color: isDark ? Colors.white : Colors.black,
            ),
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          Text(
            'Debug Tools',
            style: AppTypography.heading(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          const Spacer(),
          if (kDebugMode)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'kDebugMode',
                    style: AppTypography.mono(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF10B981),
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, SnapgroveColors sc) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: AppTypography.mono(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: sc.muted,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _buildCardContainer({
    required SnapgroveColors sc,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppBlur.getBackgroundColor(
          sc.surfaceElevated.withValues(alpha: 0.85),
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: sc.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  Widget _buildDivider(SnapgroveColors sc) {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 16,
      endIndent: 16,
      color: sc.hairline,
    );
  }

  Widget _buildSwitchTile({
    required SnapgroveColors sc,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      mouseCursor: SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.mono(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTypography.body(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: sc.muted,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            M3Switch(
              value: value,
              activeColor: sc.accent,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavigationTile({
    required SnapgroveColors sc,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: sc.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                color: sc.accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.mono(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTypography.body(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: sc.muted,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              SnapSymbols.chevron_right,
              size: 20,
              color: sc.muted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticTile({
    required SnapgroveColors sc,
    required IconData icon,
    required String label,
    String? value,
    Widget? valueWidget,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: sc.muted,
          ),
          const SizedBox(width: 12),
          Text(
            label,
            style: AppTypography.mono(
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const Spacer(),
          if (valueWidget != null)
            valueWidget
          else if (value != null)
            Text(
              value,
              style: AppTypography.mono(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: sc.muted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveBadge({
    required String label,
    required bool isActive,
    required SnapgroveColors sc,
  }) {
    final color = isActive ? const Color(0xFF10B981) : sc.deleteRed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: color.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        label,
        style: AppTypography.mono(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
