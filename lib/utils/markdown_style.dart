import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

MarkdownStyleSheet buildAppMarkdownStyleSheet(
  BuildContext context, {
  TextStyle? p,
  TextStyle? h1,
  TextStyle? h2,
  TextStyle? h3,
  TextStyle? blockquote,
  TextStyle? listBullet,
}) {
  final theme = Theme.of(context);
  final defaultColor = theme.colorScheme.onSurface;
  final bodyMedium =
      theme.textTheme.bodyMedium ??
      TextStyle(fontSize: 14, color: defaultColor);
  final baseP = (p ?? bodyMedium).copyWith(
    color: p?.color ?? bodyMedium.color ?? defaultColor,
  );
  TextStyle withColor(TextStyle? style, [TextStyle? fallback]) {
    final resolved = style ?? fallback ?? baseP;
    return resolved.copyWith(color: resolved.color ?? defaultColor);
  }

  final dividerColor = theme.dividerColor;
  final cardColor = theme.cardTheme.color ?? theme.cardColor;

  return MarkdownStyleSheet(
    a: TextStyle(color: theme.colorScheme.primary),
    p: baseP,
    pPadding: EdgeInsets.zero,
    code: baseP.copyWith(
      backgroundColor: cardColor,
      fontFamily: 'monospace',
      fontSize: (baseP.fontSize ?? 14) * 0.85,
    ),
    h1: withColor(h1 ?? theme.textTheme.headlineSmall),
    h1Padding: EdgeInsets.zero,
    h2: withColor(h2 ?? theme.textTheme.titleLarge),
    h2Padding: EdgeInsets.zero,
    h3: withColor(h3 ?? theme.textTheme.titleMedium),
    h3Padding: EdgeInsets.zero,
    h4: withColor(theme.textTheme.bodyLarge),
    h4Padding: EdgeInsets.zero,
    h5: withColor(theme.textTheme.bodyLarge),
    h5Padding: EdgeInsets.zero,
    h6: withColor(theme.textTheme.bodyLarge),
    h6Padding: EdgeInsets.zero,
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: const TextStyle(fontWeight: FontWeight.bold),
    del: const TextStyle(decoration: TextDecoration.lineThrough),
    blockquote: withColor(blockquote, baseP),
    img: baseP,
    checkbox: baseP.copyWith(color: theme.colorScheme.primary),
    listBullet: withColor(listBullet, baseP),
    tableHead: baseP.copyWith(fontWeight: FontWeight.w600),
    tableBody: baseP,
    tableBorder: TableBorder.all(color: dividerColor),
    blockquoteDecoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(2.0),
    ),
    codeblockDecoration: BoxDecoration(
      color: cardColor,
      borderRadius: BorderRadius.circular(2.0),
    ),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(width: 5.0, color: dividerColor)),
    ),
  );
}
