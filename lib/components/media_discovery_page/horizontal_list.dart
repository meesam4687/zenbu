import 'package:zenbu/l10n/l10n_extension.dart';
import 'package:zenbu/components/global/item_card.dart';
import 'package:zenbu/pages/entire_list_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:zenbu/state_provider.dart';

class HorizontalList extends StatelessWidget {
  const HorizontalList({
    super.key,
    required this.heading,
    required this.mediaArray,
    required this.pagetype,
  });

  final String heading;
  final List? mediaArray;
  final PageType pagetype;

  @override
  Widget build(BuildContext context) {
    final effectiveMediaArray = mediaArray ?? [];
    final bool isAnime = pagetype.name.toLowerCase().contains('anime');

    return Container(
      height: 290,
      width: double.infinity,
      margin: const EdgeInsets.only(left: 15, right: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final textScaler = MediaQuery.textScalerOf(context);
              final buttonTextPainter = TextPainter(
                text: TextSpan(
                  text: '${context.l10n.viewAll}  ',
                  style:
                      Theme.of(context).textTheme.labelLarge ??
                      const TextStyle(fontSize: 14),
                ),
                maxLines: 1,
                textDirection: Directionality.of(context),
                textScaler: textScaler,
              )..layout();

              final double fullButtonWidth = buttonTextPainter.width + 48;
              final bool showFullButton =
                  (constraints.maxWidth - fullButtonWidth) >= 120 &&
                  constraints.maxWidth >= 280;

              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      heading,
                      style: const TextStyle(fontSize: 20),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  MaterialButton(
                    minWidth: 0,
                    padding: showFullButton
                        ? const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          )
                        : const EdgeInsets.all(8),
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.all(Radius.circular(100)),
                    ),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) {
                            return EntireListView(
                              heading: heading,
                              type: pagetype,
                            );
                          },
                        ),
                      );
                    },
                    child: showFullButton
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('${context.l10n.viewAll}  '),
                              const Icon(Icons.arrow_forward),
                            ],
                          )
                        : const Icon(Icons.arrow_forward),
                  ),
                ],
              );
            },
          ),
          Container(
            margin: const EdgeInsets.only(top: 12),
            width: double.infinity,
            height: 230,
            child: effectiveMediaArray.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isAnime
                              ? Icons.tv_off_outlined
                              : Icons.menu_book_outlined,
                          size: 40,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          context.l10n.emptyList,
                          style: TextStyle(
                            fontSize: 16,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                      ],
                    ),
                  )
                : Builder(
                    builder: (context) {
                      context.select<StateProvider, String>(
                        (p) => p.titleLanguage,
                      );
                      final provider = Provider.of<StateProvider>(
                        context,
                        listen: false,
                      );
                      return ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: effectiveMediaArray.length,
                        itemBuilder: (context, index) {
                          final Map media = effectiveMediaArray[index];
                          final isFirst = index == 0;
                          final isLast =
                              index == effectiveMediaArray.length - 1;
                          return Padding(
                            padding: EdgeInsets.only(
                              left: isFirst ? 0 : 1,
                              right: isLast ? 0 : 1,
                            ),
                            child: ItemCard(
                              title: provider.resolveTitle(
                                media["title"] as Map?,
                              ),
                              image: media["coverImage"]["large"] ?? '',
                              id: media["id"],
                              type: media["type"].toString().toLowerCase(),
                              mediaListEntry: media["mediaListEntry"] as Map?,
                              listDataPreloaded: true,
                              margin: EdgeInsets.only(
                                left: isFirst ? 0 : 4,
                                right: isLast ? 0 : 4,
                                top: 4,
                                bottom: 4,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
