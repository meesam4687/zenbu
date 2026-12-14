import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zenbu/components/global/spoiler.dart';
import 'package:zenbu/l10n/l10n_extension.dart';
import 'package:zenbu/utils/markdown_style.dart';

class CharacterDescription extends StatelessWidget {
  const CharacterDescription({
    super.key,
    required this.characterGender,
    required this.characterDescription,
  });

  final String characterGender;
  final String characterDescription;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                "${context.l10n.gender} ",
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
              Text(characterGender, style: const TextStyle(fontSize: 17)),
            ],
          ),
          const SizedBox(height: 5),
          SelectionArea(
            child: MarkdownBody(
              data: preprocessSpoilers(characterDescription),
              selectable: false,
              styleSheet: buildAppMarkdownStyleSheet(
                context,
                p: const TextStyle(fontSize: 16),
              ),
              onTapLink: (text, href, title) async {
                if (href != null) {
                  final uri = Uri.parse(href);
                  try {
                    await launchUrl(uri, mode: LaunchMode.platformDefault);
                  } catch (_) {}
                }
              },
              inlineSyntaxes: [SpoilerSyntax()],
              builders: {'spoiler': SpoilerBuilder()},
            ),
          ),
        ],
      ),
    );
  }
}
