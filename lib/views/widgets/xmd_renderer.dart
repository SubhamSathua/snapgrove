import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../core/url_utils.dart';
import '../../core/xmd/xmd_document.dart';
import '../../core/xmd/xmd_parser.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../theme/snap_symbols.dart';

/// Modular renderer for `.xmd` (Extended Markdown) documents.
///
/// Renders editorial typography (Playfair Display headings, Inter body,
/// JetBrains Mono metadata/code) matching the UI-1 design language.
/// Optional header elements (`titleIcon`, `tags`, `info`) are omitted cleanly
/// when not declared in the source document.
class XmdRenderer extends StatefulWidget {
  final String source;
  final ValueChanged<String>? onLinkTap;
  final EdgeInsetsGeometry padding;

  const XmdRenderer({
    super.key,
    required this.source,
    this.onLinkTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
  });

  @override
  State<XmdRenderer> createState() => _XmdRendererState();
}

class _XmdRendererState extends State<XmdRenderer> {
  late XmdDocument _doc;
  final Map<String, GlobalKey> _anchorKeys = {};
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void initState() {
    super.initState();
    _doc = XmdParser.parse(widget.source);
  }

  @override
  void didUpdateWidget(covariant XmdRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _disposeRecognizers();
      _anchorKeys.clear();
      _doc = XmdParser.parse(widget.source);
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  Future<void> _openLink(String url) async {
    if (widget.onLinkTap != null) {
      widget.onLinkTap!(url);
      return;
    }
    await openExternalUrl(url);
  }

  void _jumpToAnchor(String anchorId) {
    final key = _anchorKeys[anchorId];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
    }
  }

  IconData? _resolveTitleIcon(String? name) {
    if (name == null) return null;
    switch (name.toLowerCase()) {
      case 'shield':
        return SnapSymbols.shield_outlined;
      case 'info':
        return SnapSymbols.info_outline;
      case 'lock':
        return SnapSymbols.lock;
      case 'code':
        return SnapSymbols.code;
      case 'book':
        return SnapSymbols.bookmark;
      default:
        return SnapSymbols.description;
    }
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final sc = context.snapgroveColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? const Color(0xFFF5F5F7) : Colors.black;
    final hasHeader = _doc.title != null ||
        _doc.titleIcon != null ||
        _doc.tags.isNotEmpty ||
        _doc.info != null;

    return SelectionArea(
      child: Padding(
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasHeader) ...[
              _buildHeroHeader(sc, isDark, textPrimary),
              const SizedBox(height: 16),
            ],
            for (var i = 0; i < _doc.blocks.length; i++)
              _buildBlock(_doc.blocks[i], sc, isDark, textPrimary),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroHeader(
    SnapgroveColors sc,
    bool isDark,
    Color textPrimary,
  ) {
    final iconData = _resolveTitleIcon(_doc.titleIcon);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: sc.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (iconData != null) ...[
            Icon(iconData, size: 24, color: sc.accent),
            const SizedBox(height: 12),
          ],
          if (_doc.title != null)
            Text(
              _doc.title!,
              style: AppTypography.heading(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: textPrimary,
                height: 1.25,
              ),
            ),
          if (_doc.tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _doc.tags.join(' · ').toUpperCase(),
              style: AppTypography.mono(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: sc.accent,
                letterSpacing: 1.2,
              ),
            ),
          ],
          if (_doc.info != null) ...[
            const SizedBox(height: 14),
            Text(
              _doc.info!,
              style: AppTypography.body(
                fontSize: 13.5,
                color: isDark ? const Color(0xFFA1A1AA) : sc.muted,
                height: 1.6,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBlock(
    XmdBlock block,
    SnapgroveColors sc,
    bool isDark,
    Color textPrimary,
  ) {
    switch (block) {
      case XmdHeadingBlock():
        final key = _anchorKeys.putIfAbsent(block.anchorId, GlobalKey.new);
        final fontSize = switch (block.level) {
          1 => 23.0,
          2 => 19.0,
          3 => 16.5,
          _ => 15.0,
        };
        return Padding(
          key: key,
          padding: EdgeInsets.only(
            top: block.level <= 2 ? 18 : 14,
            bottom: 8,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (block.number != null) ...[
                Text(
                  block.number!,
                  style: AppTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: sc.dim,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: AppTypography.heading(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                      height: 1.3,
                    ),
                    children: _buildInlineSpans(
                      block.spans,
                      sc,
                      isDark,
                      textPrimary,
                      baseSize: fontSize,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case XmdParagraphBlock():
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text.rich(
            TextSpan(
              style: AppTypography.body(
                fontSize: 13.5,
                color: sc.muted,
                height: 1.65,
              ),
              children: _buildInlineSpans(
                block.spans,
                sc,
                isDark,
                textPrimary,
                baseSize: 13.5,
              ),
            ),
          ),
        );

      case XmdDividerBlock():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Container(height: 1, color: sc.hairline),
        );

      case XmdNotionInfoBlock():
        return Container(
          margin: const EdgeInsets.only(top: 2, bottom: 14),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: isDark ? const Color(0xFF242429) : sc.border,
                width: 2,
              ),
            ),
          ),
          child: Text.rich(
            TextSpan(
              style: AppTypography.body(
                fontSize: 12.5,
                color: isDark ? const Color(0xFFA1A1AA) : sc.muted,
                height: 1.6,
              ),
              children: [
                if (block.label != null)
                  TextSpan(
                    text: '${block.label}: ',
                    style: AppTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: textPrimary,
                    ),
                  ),
                ..._buildInlineSpans(
                  block.spans,
                  sc,
                  isDark,
                  textPrimary,
                  baseSize: 12.5,
                ),
              ],
            ),
          ),
        );

      case XmdQuoteBlock():
        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: sc.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border(left: BorderSide(color: sc.accent, width: 2.5)),
          ),
          child: Text.rich(
            TextSpan(
              style: AppTypography.body(
                fontSize: 13,
                fontStyle: FontStyle.italic,
                color: isDark ? const Color(0xFFD4D4D8) : sc.muted,
                height: 1.55,
              ),
              children: _buildInlineSpans(
                block.spans,
                sc,
                isDark,
                textPrimary,
                baseSize: 13,
              ),
            ),
          ),
        );

      case XmdCalloutBlock():
        final toneColor = switch (block.tone) {
          'warn' => const Color(0xFFF59E0B),
          'danger' => const Color(0xFFF43F5E),
          'tip' => const Color(0xFF14B8A6),
          _ => sc.accent,
        };
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: sc.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: sc.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (block.title != null) ...[
                Text(
                  block.title!,
                  style: AppTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: toneColor,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text.rich(
                TextSpan(
                  style: AppTypography.body(
                    fontSize: 13,
                    color: sc.muted,
                    height: 1.55,
                  ),
                  children: _buildInlineSpans(
                    block.spans,
                    sc,
                    isDark,
                    textPrimary,
                    baseSize: 13,
                  ),
                ),
              ),
            ],
          ),
        );

      case XmdCodeBlock():
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: sc.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: sc.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (block.language != null) ...[
                Text(
                  block.language!.toUpperCase(),
                  style: AppTypography.mono(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: sc.dim,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(
                  block.code,
                  style: AppTypography.mono(
                    fontSize: 12,
                    color: textPrimary,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        );

      case XmdListBlock():
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var idx = 0; idx < block.items.length; idx++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(
                          block.ordered ? '${idx + 1}.' : '•',
                          style: AppTypography.mono(
                            fontSize: 12.5,
                            color: sc.accent,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: AppTypography.body(
                              fontSize: 13.5,
                              color: sc.muted,
                              height: 1.55,
                            ),
                            children: _buildInlineSpans(
                              block.items[idx],
                              sc,
                              isDark,
                              textPrimary,
                              baseSize: 13.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
    }
  }

  List<InlineSpan> _buildInlineSpans(
    List<XmdInlineSpan> spans,
    SnapgroveColors sc,
    bool isDark,
    Color textPrimary, {
    required double baseSize,
  }) {
    return spans.map((s) {
      TapGestureRecognizer? recognizer;
      if (s.linkUrl != null) {
        recognizer = TapGestureRecognizer()..onTap = () => _openLink(s.linkUrl!);
        _recognizers.add(recognizer);
      } else if (s.jumpTarget != null) {
        recognizer = TapGestureRecognizer()
          ..onTap = () => _jumpToAnchor(s.jumpTarget!);
        _recognizers.add(recognizer);
      }

      if (s.code) {
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: sc.surfaceMuted,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: sc.border),
            ),
            child: Text(
              s.text,
              style: AppTypography.mono(
                fontSize: baseSize - 1.5,
                color: textPrimary,
              ),
            ),
          ),
        );
      }

      final isInteractive = s.linkUrl != null || s.jumpTarget != null;
      if (s.linkUrl != null) {
        final url = s.linkUrl!;
        return WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _XmdInteractiveLink(
            text: s.text,
            baseSize: baseSize,
            bold: s.bold,
            italic: s.italic,
            strikethrough: s.strikethrough,
            accentColor: sc.accent,
            onTap: () => _openLink(url),
          ),
        );
      }

      final decorations = <TextDecoration>[
        if (s.underline || isInteractive) TextDecoration.underline,
        if (s.strikethrough) TextDecoration.lineThrough,
      ];

      return TextSpan(
        text: s.text,
        recognizer: recognizer,
        style: TextStyle(
          fontWeight: s.bold ? FontWeight.w600 : null,
          fontStyle: s.italic ? FontStyle.italic : null,
          color: isInteractive
              ? sc.accent
              : (s.bold ? textPrimary : null),
          backgroundColor: s.highlight
              ? sc.accent.withValues(alpha: isDark ? 0.24 : 0.16)
              : null,
          decoration: decorations.isEmpty
              ? null
              : TextDecoration.combine(decorations),
          decorationColor: isInteractive ? sc.accent : null,
        ),
      );
    }).toList(growable: false);
  }
}

class _XmdInteractiveLink extends StatefulWidget {
  final String text;
  final double baseSize;
  final bool bold;
  final bool italic;
  final bool strikethrough;
  final Color accentColor;
  final VoidCallback onTap;

  const _XmdInteractiveLink({
    required this.text,
    required this.baseSize,
    required this.bold,
    required this.italic,
    required this.strikethrough,
    required this.accentColor,
    required this.onTap,
  });

  @override
  State<_XmdInteractiveLink> createState() => _XmdInteractiveLinkState();
}

class _XmdInteractiveLinkState extends State<_XmdInteractiveLink> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final active = _isHovered || _isFocused;
    final decorations = <TextDecoration>[
      if (!active) TextDecoration.underline,
      if (widget.strikethrough) TextDecoration.lineThrough,
    ];

    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (v) {
        if (_isHovered != v) setState(() => _isHovered = v);
      },
      onShowFocusHighlight: (v) {
        if (_isFocused != v) setState(() => _isFocused = v);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: active ? 7 : 2,
            vertical: 1.5,
          ),
          decoration: BoxDecoration(
            color: active
                ? widget.accentColor.withValues(alpha: _isFocused ? 0.16 : 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: _isFocused
                ? Border.all(
                    color: widget.accentColor.withValues(alpha: 0.55),
                    width: 1,
                  )
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                widget.text,
                style: AppTypography.body(
                  fontSize: widget.baseSize,
                  fontWeight: widget.bold ? FontWeight.w600 : FontWeight.w500,
                  fontStyle: widget.italic ? FontStyle.italic : null,
                  color: widget.accentColor,
                  decoration: decorations.isEmpty
                      ? null
                      : TextDecoration.combine(decorations),
                  decorationColor: widget.accentColor,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                SnapSymbols.open_in_new,
                size: widget.baseSize - 1,
                color: widget.accentColor,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
