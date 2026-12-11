import 'xmd_document.dart';

/// Fast, zero-dependency parser for `.xmd` (Extended Markdown) strings.
///
/// Supported metadata directives (optional, omitted from output if absent):
/// - `@title: ...`
/// - `@icon: shield`
/// - `@tags: TAG 1 · TAG 2` (or comma-separated)
/// - `@info: ...`
///
/// Supported block syntax:
/// - `#` .. `####` headings (optional `[01]` or `01.` heading number, optional `{#anchor}`)
/// - `---` / `***` horizontal divider
/// - `> quote`
/// - `> [!NOTE]` / `> [!TIP]` / `> [!INFO]` / `> [!WARN]` / `> [!CAUTION]` callouts
/// - `:::callout[tone|Optional Title] ... :::` multi-line callouts
/// - `| Label: text` Notion-style left-accented info block
/// - ```` ```lang ```` fenced code blocks
/// - `- item` / `* item` and `1. item` lists
///
/// Supported inline syntax:
/// - `**bold**`, `*italic*`, `++underline++`, `==highlight==`, `~~strike~~`, `` `code` ``
/// - `[text](https://...)` external links, `[text](#anchor)` in-doc jumps
abstract final class XmdParser {
  static final RegExp _headingRegex = RegExp(
    r'^(#{1,4})\s+(?:\[([^\]]+)\]\s+)?(.+?)(?:\s+\{#([a-zA-Z0-9_-]+)\})?$',
  );
  static final RegExp _calloutStartRegex = RegExp(
    r'^:::callout\[([a-zA-Z]+)(?:\|([^\]]*))?\]\s*$',
  );
  static final RegExp _quoteAlertRegex = RegExp(
    r'^\[!(NOTE|TIP|INFO|WARN|WARNING|CAUTION|DANGER)\]\s*(.*)$',
    caseSensitive: false,
  );
  static final RegExp _notionInfoRegex = RegExp(
    r'^\|\s*(?:([^:]+):\s*)?(.*)$',
  );
  static final RegExp _orderedListRegex = RegExp(r'^\d+\.\s+(.*)$');

  static XmdDocument parse(String source) {
    final lines = source.replaceAll('\r\n', '\n').split('\n');

    String? title;
    String? titleIcon;
    List<String> tags = const [];
    String? info;
    final blocks = <XmdBlock>[];

    var i = 0;
    // Parse leading metadata directives.
    while (i < lines.length) {
      final trimmed = lines[i].trim();
      if (trimmed.isEmpty) {
        i++;
        continue;
      }
      if (trimmed.startsWith('@title:')) {
        title = trimmed.substring(7).trim();
        i++;
      } else if (trimmed.startsWith('@icon:')) {
        final raw = trimmed.substring(6).trim();
        if (raw.isNotEmpty) titleIcon = raw;
        i++;
      } else if (trimmed.startsWith('@tags:')) {
        final raw = trimmed.substring(6).trim();
        if (raw.isNotEmpty) {
          tags = raw
              .split(RegExp(r'\s*[·|,]\s*'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false);
        }
        i++;
      } else if (trimmed.startsWith('@info:')) {
        final raw = trimmed.substring(6).trim();
        if (raw.isNotEmpty) info = raw;
        i++;
      } else {
        break;
      }
    }

    final paragraphBuffer = <String>[];

    void flushParagraph() {
      if (paragraphBuffer.isEmpty) return;
      final joined = paragraphBuffer.join(' ').trim();
      paragraphBuffer.clear();
      if (joined.isNotEmpty) {
        blocks.add(XmdParagraphBlock(parseInline(joined)));
      }
    }

    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        flushParagraph();
        i++;
        continue;
      }

      // Fenced code block
      if (trimmed.startsWith('```')) {
        flushParagraph();
        final lang = trimmed.substring(3).trim();
        final codeLines = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++; // skip closing ```
        blocks.add(
          XmdCodeBlock(
            language: lang.isEmpty ? null : lang,
            code: codeLines.join('\n'),
          ),
        );
        continue;
      }

      // Multi-line :::callout[tone|title]
      final calloutMatch = _calloutStartRegex.firstMatch(trimmed);
      if (calloutMatch != null) {
        flushParagraph();
        final tone = calloutMatch.group(1)!.toLowerCase();
        final calloutTitle = calloutMatch.group(2)?.trim();
        final bodyLines = <String>[];
        i++;
        while (i < lines.length && lines[i].trim() != ':::') {
          bodyLines.add(lines[i].trim());
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(
          XmdCalloutBlock(
            tone: tone,
            title: (calloutTitle == null || calloutTitle.isEmpty)
                ? null
                : calloutTitle,
            spans: parseInline(bodyLines.join(' ').trim()),
          ),
        );
        continue;
      }

      // Divider
      if (trimmed == '---' || trimmed == '***') {
        flushParagraph();
        blocks.add(const XmdDividerBlock());
        i++;
        continue;
      }

      // Heading (# .. ####)
      final headingMatch = _headingRegex.firstMatch(trimmed);
      if (headingMatch != null) {
        flushParagraph();
        final level = headingMatch.group(1)!.length;
        final number = headingMatch.group(2)?.trim();
        final text = headingMatch.group(3)!.trim();
        final anchor = headingMatch.group(4)?.trim() ?? _slugify(text);
        blocks.add(
          XmdHeadingBlock(
            level: level,
            number: number,
            spans: parseInline(text),
            anchorId: anchor,
          ),
        );
        i++;
        continue;
      }

      // Notion-style left-accented info block: `| Label: text`
      final notionMatch = _notionInfoRegex.firstMatch(trimmed);
      if (notionMatch != null) {
        flushParagraph();
        final label = notionMatch.group(1)?.trim();
        final contentLines = <String>[notionMatch.group(2)!.trim()];
        i++;
        while (i < lines.length) {
          final next = lines[i].trim();
          final nextMatch = _notionInfoRegex.firstMatch(next);
          if (nextMatch != null && nextMatch.group(1) == null) {
            contentLines.add(nextMatch.group(2)!.trim());
            i++;
          } else {
            break;
          }
        }
        blocks.add(
          XmdNotionInfoBlock(
            label: (label == null || label.isEmpty) ? null : label,
            spans: parseInline(contentLines.join(' ').trim()),
          ),
        );
        continue;
      }

      // Blockquote or > [!NOTE] callout
      if (trimmed.startsWith('>')) {
        flushParagraph();
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          final stripped = lines[i].trim().substring(1).trim();
          quoteLines.add(stripped);
          i++;
        }
        final firstLine = quoteLines.isNotEmpty ? quoteLines.first : '';
        final alertMatch = _quoteAlertRegex.firstMatch(firstLine);
        if (alertMatch != null) {
          final rawTone = alertMatch.group(1)!.toLowerCase();
          final tone = switch (rawTone) {
            'warning' => 'warn',
            'caution' => 'danger',
            _ => rawTone,
          };
          final rest = [
            if (alertMatch.group(2)!.trim().isNotEmpty)
              alertMatch.group(2)!.trim(),
            ...quoteLines.skip(1),
          ].join(' ').trim();
          blocks.add(
            XmdCalloutBlock(
              tone: tone,
              title: rawTone.toUpperCase(),
              spans: parseInline(rest),
            ),
          );
        } else {
          blocks.add(XmdQuoteBlock(parseInline(quoteLines.join(' ').trim())));
        }
        continue;
      }

      // Unordered list
      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        flushParagraph();
        final items = <List<XmdInlineSpan>>[];
        while (i < lines.length) {
          final t = lines[i].trim();
          if (t.startsWith('- ') || t.startsWith('* ')) {
            items.add(parseInline(t.substring(2).trim()));
            i++;
          } else {
            break;
          }
        }
        blocks.add(XmdListBlock(ordered: false, items: items));
        continue;
      }

      // Ordered list
      if (_orderedListRegex.hasMatch(trimmed)) {
        flushParagraph();
        final items = <List<XmdInlineSpan>>[];
        while (i < lines.length) {
          final m = _orderedListRegex.firstMatch(lines[i].trim());
          if (m != null) {
            items.add(parseInline(m.group(1)!.trim()));
            i++;
          } else {
            break;
          }
        }
        blocks.add(XmdListBlock(ordered: true, items: items));
        continue;
      }

      paragraphBuffer.add(trimmed);
      i++;
    }

    flushParagraph();

    return XmdDocument(
      title: title,
      titleIcon: titleIcon,
      tags: tags,
      info: info,
      blocks: blocks,
    );
  }

  static String _slugify(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '-');
  }

  static final RegExp _tokenRegex = RegExp(
    r'(\*\*[^*]+\*\*)|'
    r'(\+\+[^+]+\+\+)|'
    r'(==[^=]+==)|'
    r'(~~[^~]+~~)|'
    r'(`[^`]+`)|'
    r'(\*[^*]+\*)|'
    r'(\[[^\]]+\]\([^)]+\))',
  );

  /// Tokenizes inline `.xmd` formatting into lightweight [XmdInlineSpan]s.
  static List<XmdInlineSpan> parseInline(String input) {
    if (input.isEmpty) return const [];
    final spans = <XmdInlineSpan>[];
    var cursor = 0;

    for (final match in _tokenRegex.allMatches(input)) {
      if (match.start > cursor) {
        spans.add(XmdInlineSpan(input.substring(cursor, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(XmdInlineSpan(token.substring(2, token.length - 2), bold: true));
      } else if (token.startsWith('++') && token.endsWith('++')) {
        spans.add(XmdInlineSpan(token.substring(2, token.length - 2), underline: true));
      } else if (token.startsWith('==') && token.endsWith('==')) {
        spans.add(XmdInlineSpan(token.substring(2, token.length - 2), highlight: true));
      } else if (token.startsWith('~~') && token.endsWith('~~')) {
        spans.add(XmdInlineSpan(token.substring(2, token.length - 2), strikethrough: true));
      } else if (token.startsWith('`') && token.endsWith('`')) {
        spans.add(XmdInlineSpan(token.substring(1, token.length - 1), code: true));
      } else if (token.startsWith('*') && token.endsWith('*')) {
        spans.add(XmdInlineSpan(token.substring(1, token.length - 1), italic: true));
      } else if (token.startsWith('[')) {
        final closeBracket = token.indexOf(']');
        final label = token.substring(1, closeBracket);
        final target = token.substring(closeBracket + 2, token.length - 1).trim();
        if (target.startsWith('#')) {
          spans.add(XmdInlineSpan(label, jumpTarget: target.substring(1)));
        } else {
          spans.add(XmdInlineSpan(label, linkUrl: target));
        }
      }
      cursor = match.end;
    }

    if (cursor < input.length) {
      spans.add(XmdInlineSpan(input.substring(cursor)));
    }
    return spans;
  }
}
