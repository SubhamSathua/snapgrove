/// Lightweight AST models for `.xmd` (Extended Markdown) documents.
///
/// Designed to be parsed from pure Dart constant strings and rendered by
/// `XmdRenderer` with minimal allocations.
class XmdDocument {
  final String? title;
  final String? titleIcon;
  final List<String> tags;
  final String? info;
  final List<XmdBlock> blocks;

  const XmdDocument({
    this.title,
    this.titleIcon,
    this.tags = const [],
    this.info,
    this.blocks = const [],
  });
}

/// Inline span with composable formatting flags and optional link/jump targets.
class XmdInlineSpan {
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool highlight;
  final bool strikethrough;
  final bool code;
  final String? linkUrl;
  final String? jumpTarget;

  const XmdInlineSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.highlight = false,
    this.strikethrough = false,
    this.code = false,
    this.linkUrl,
    this.jumpTarget,
  });
}

sealed class XmdBlock {
  const XmdBlock();
}

class XmdHeadingBlock extends XmdBlock {
  final int level; // 1..4
  final String? number;
  final List<XmdInlineSpan> spans;
  final String anchorId;

  const XmdHeadingBlock({
    required this.level,
    this.number,
    required this.spans,
    required this.anchorId,
  });
}

class XmdParagraphBlock extends XmdBlock {
  final List<XmdInlineSpan> spans;

  const XmdParagraphBlock(this.spans);
}

class XmdDividerBlock extends XmdBlock {
  const XmdDividerBlock();
}

class XmdQuoteBlock extends XmdBlock {
  final List<XmdInlineSpan> spans;

  const XmdQuoteBlock(this.spans);
}

class XmdCalloutBlock extends XmdBlock {
  final String tone; // 'info', 'note', 'tip', 'warn', 'danger'
  final String? title;
  final List<XmdInlineSpan> spans;

  const XmdCalloutBlock({
    required this.tone,
    this.title,
    required this.spans,
  });
}

class XmdNotionInfoBlock extends XmdBlock {
  final String? label;
  final List<XmdInlineSpan> spans;

  const XmdNotionInfoBlock({
    this.label,
    required this.spans,
  });
}

class XmdCodeBlock extends XmdBlock {
  final String? language;
  final String code;

  const XmdCodeBlock({
    this.language,
    required this.code,
  });
}

class XmdListBlock extends XmdBlock {
  final bool ordered;
  final List<List<XmdInlineSpan>> items;

  const XmdListBlock({
    required this.ordered,
    required this.items,
  });
}
