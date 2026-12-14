import 'package:zenbu/components/global/item_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class CharactersVoiced extends StatelessWidget {
  const CharactersVoiced({super.key, required this.characters});

  final List characters;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 12, right: 12, top: 12),
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.charactersVoiced,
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
                itemCount: characters.length,
                itemBuilder: (context, index) {
                  final character = characters[index];
                  final fullName = character['name']?['full'] as String?;
                  final name = (fullName != null)
                      ? (fullName.length > 16)
                            ? '${fullName.substring(0, 16)}...'
                            : fullName
                      : context.l10n.na;
                  final isFirst = index == 0;
                  final isLast = index == characters.length - 1;
                  return Padding(
                    padding: EdgeInsets.only(
                      left: isFirst ? 0 : 1,
                      right: isLast ? 0 : 1,
                    ),
                    child: ItemCard(
                      title: name,
                      image: character['image']?['large'],
                      id: character['id'],
                      type: 'character',
                      state: character['role'],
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
