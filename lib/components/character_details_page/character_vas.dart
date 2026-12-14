import 'package:zenbu/components/global/item_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class CharacterVAs extends StatelessWidget {
  const CharacterVAs({super.key, required this.vas});

  final List vas;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 12, right: 12),
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.voicedBy,
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
          ),
          Container(
            margin: const EdgeInsets.only(top: 10),
            height: 230,
            width: double.infinity,
            child: SizedBox(
              height: 230,
              width: double.infinity,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: vas.length,
                itemBuilder: (context, index) {
                  final name = (vas[index]["name"]["full"] != null)
                      ? ((vas[index]["name"]["full"] as String).length > 16)
                            ? '${(vas[index]["name"]["full"] as String).substring(0, 16)}...'
                            : (vas[index]["name"]["full"] as String)
                      : context.l10n.na;
                  final isFirst = index == 0;
                  final isLast = index == vas.length - 1;
                  return Padding(
                    padding: EdgeInsets.only(
                      left: isFirst ? 0 : 1,
                      right: isLast ? 0 : 1,
                    ),
                    child: ItemCard(
                      title: name,
                      image: vas[index]["image"]["large"],
                      id: vas[index]["id"],
                      type: "staff",
                      state: vas[index]["languageV2"],
                      margin: EdgeInsets.only(
                        left: isFirst ? 0 : 4,
                        right: isLast ? 0 : 4,
                        top: 4,
                        bottom: 4,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
