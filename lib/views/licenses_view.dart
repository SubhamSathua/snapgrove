import 'package:flutter/material.dart';
import 'widgets/esc_back_scope.dart';
import 'package:flutter/services.dart';
import '../core/app_constants.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../theme/snap_symbols.dart';

class LicensesView extends StatefulWidget {
  const LicensesView({super.key});

  @override
  State<LicensesView> createState() => _LicensesViewState();
}

class _LicensesViewState extends State<LicensesView> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final Set<String> _expandedPackages = {};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _copyToClipboard(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$label copied to clipboard',
          style: AppTypography.body(fontSize: 12),
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final contentMax = width >= 900 ? 760.0 : (width >= 600 ? 640.0 : double.infinity);

    final filteredPackages = AppConstants.openSourcePackages.where((pkg) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = pkg['name']?.toLowerCase() ?? '';
      final desc = pkg['description']?.toLowerCase() ?? '';
      final lic = pkg['license']?.toLowerCase() ?? '';
      final author = pkg['author']?.toLowerCase() ?? '';
      return name.contains(q) || desc.contains(q) || lic.contains(q) || author.contains(q);
    }).toList();

    return EscBackScope(
      child: Scaffold(
      backgroundColor: sc.surfaceSubtle,
      body: SafeArea(
        child: SelectionArea(
          child: Column(
            children: [
              // Top Bar
              _buildTopBar(context, sc, isDark),

              // Search Bar
              _buildSearchBar(sc, contentMax),

              // Package List
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: contentMax),
                    child: filteredPackages.isEmpty
                        ? _buildEmptyState(sc)
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            physics: const BouncingScrollPhysics(),
                            itemCount: filteredPackages.length + 1,
                            itemBuilder: (context, index) {
                              if (index == filteredPackages.length) {
                                return _buildLicenseFooter(sc);
                              }
                              final pkg = filteredPackages[index];
                              return _buildPackageCard(pkg, sc, isDark);
                            },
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

  Widget _buildTopBar(BuildContext context, SnapgroveColors sc, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: sc.surfaceElevated.withValues(alpha: 0.85),
        border: Border(
          bottom: BorderSide(
            color: sc.hairline,
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: sc.surfaceMuted,
              shape: BoxShape.circle,
              border: Border.all(
                color: sc.border,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(context).pop(),
                splashColor: sc.rippleColor,
                child: Center(
                  child: Icon(
                    SnapSymbols.arrow_back_ios_new,
                    size: 20,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Open Source Licenses',
                  style: AppTypography.heading(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${AppConstants.openSourcePackages.length} dependencies listed',
                  style: AppTypography.mono(
                    fontSize: 11.5,
                    color: sc.muted,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: sc.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: sc.accent.withValues(alpha: 0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  SnapSymbols.license,
                  size: 13,
                  color: sc.accent,
                ),
                const SizedBox(width: 5),
                Text(
                  'OSL',
                  style: AppTypography.body(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: sc.accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(SnapgroveColors sc, double contentMax) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: contentMax),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            decoration: BoxDecoration(
              color: sc.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: sc.border,
              ),
            ),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _searchQuery = v),
              style: AppTypography.body(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Search packages or licenses...',
                hintStyle: AppTypography.body(
                  fontSize: 13,
                  color: sc.muted.withValues(alpha: 0.8),
                ),
                prefixIcon: Icon(
                  SnapSymbols.search_rounded,
                  size: 18,
                  color: sc.dim,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(SnapSymbols.close, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPackageCard(Map<String, String> pkg, SnapgroveColors sc, bool isDark) {
    final name = pkg['name'] ?? '';
    final version = pkg['version'] ?? '';
    final license = pkg['license'] ?? '';
    final author = pkg['author'] ?? '';
    final description = pkg['description'] ?? '';
    final text = pkg['text'] ?? '';
    final isExpanded = _expandedPackages.contains(name);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: sc.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpanded
              ? sc.accent.withValues(alpha: 0.35)
              : sc.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedPackages.remove(name);
                } else {
                  _expandedPackages.add(name);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.1,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: sc.surfaceMuted,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                version,
                                style: AppTypography.body(
                                  fontSize: 10.5,
                                  color: sc.muted,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: sc.accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                license,
                                style: AppTypography.body(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: sc.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          description,
                          style: AppTypography.body(
                            fontSize: 12.5,
                            color: sc.muted,
                            height: 1.4,
                          ),
                        ),
                        if (author.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            'By $author',
                            style: AppTypography.body(
                              fontSize: 11,
                              color: sc.muted,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    isExpanded ? SnapSymbols.keyboard_arrow_up_rounded : SnapSymbols.keyboard_arrow_down_rounded,
                    color: sc.muted,
                  ),
                ],
              ),
            ),
          ),

          // Collapsible License Text
          if (isExpanded) ...[
            Divider(height: 1, thickness: 1, color: sc.hairline),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              color: sc.surfaceSubtle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Full License Text',
                        style: AppTypography.body(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: sc.muted,
                        ),
                      ),
                      InkWell(
                        onTap: () => _copyToClipboard(text, '$name license'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text(
                            'Copy',
                            style: AppTypography.body(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: sc.accent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: sc.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: sc.border,
                      ),
                    ),
                    child: Text(
                      text,
                      style: AppTypography.body(
                        fontSize: 12,
                        height: 1.55,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(SnapgroveColors sc) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              SnapSymbols.search_off_rounded,
              size: 40,
              color: sc.muted.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              'No matching packages found',
              style: AppTypography.body(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: sc.muted,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Try searching with a different package name or license keyword.',
              textAlign: TextAlign.center,
              style: AppTypography.body(
                fontSize: 12.5,
                color: sc.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLicenseFooter(SnapgroveColors sc) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 24),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: sc.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: sc.border,
        ),
      ),
      child: Column(
        children: [
          Text(
            'Snapgrove itself is licensed under the ${AppConstants.licenseType}.',
            textAlign: TextAlign.center,
            style: AppTypography.body(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'All third-party libraries and fonts remain the property of their respective authors and copyright holders.',
            textAlign: TextAlign.center,
            style: AppTypography.body(
              fontSize: 11.5,
              color: sc.muted,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
