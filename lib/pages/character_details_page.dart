import 'package:zenbu/services/anilist/anilist.dart';
import 'package:zenbu/components/character_details_page/character_description.dart';
import 'package:zenbu/components/character_details_page/character_header.dart';
import 'package:zenbu/components/character_details_page/character_relations.dart';
import 'package:zenbu/components/character_details_page/character_vas.dart';
import 'package:zenbu/components/global/favourite_button.dart';
import 'package:zenbu/components/global/keep_alive_section.dart';
import 'package:zenbu/pages/error_page.dart';
import 'package:material_ui/material_ui.dart';

class CharacterDetailsPage extends StatefulWidget {
  const CharacterDetailsPage({super.key, required this.id});

  final int id;
  @override
  State<CharacterDetailsPage> createState() => _CharacterDetailsPageState();
}

class _CharacterDetailsPageState extends State<CharacterDetailsPage> {
  late Future<Map<String, dynamic>> characterData;
  @override
  void initState() {
    characterData = getCharacterData(widget.id);
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: characterData,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        if (snapshot.hasError) {
          return ErrorPage(
            scaffold: true,
            message: snapshot.error?.toString(),
            onReload: () {
              setState(() {
                characterData = getCharacterData(widget.id);
              });
            },
          );
        }
        final data = snapshot.data!;
        final secondaryNames = [
          if (data["data"]["Character"]["name"]["native"] != null)
            data["data"]["Character"]["name"]["native"],
          ...((data["data"]["Character"]["name"]["alternative"] as List)),
        ];

        final List<dynamic> characterVAs;
        final character = data["data"]["Character"];
        final mediaEdges = character["media"]?["edges"] as List? ?? [];
        final Map<int, dynamic> uniqueVAs = {};
        for (var edge in mediaEdges) {
          final List<dynamic>? edgeVAs = edge["voiceActors"];
          if (edgeVAs != null) {
            for (var va in edgeVAs) {
              if (va != null && va["id"] != null) {
                uniqueVAs[va["id"]] = va;
              }
            }
          }
        }
        characterVAs = uniqueVAs.values.toList();

        final List<Widget> sections = [
          CharacterHeader(
            characterImage: data["data"]["Character"]["image"]["large"],
            characterName: data["data"]["Character"]["name"]["full"],
            characterSecondaryNames: (secondaryNames).join(', '),
          ),
          CharacterDescription(
            characterGender: (data["data"]["Character"]["gender"] != null)
                ? data["data"]["Character"]["gender"]
                : "N/A",
            characterDescription:
                (data["data"]["Character"]["description"] != null)
                ? data["data"]["Character"]["description"]
                : "",
          ),
          CharacterRelations(
            relations: data["data"]["Character"]["media"]["edges"] as List,
          ),
          if (characterVAs.isNotEmpty) CharacterVAs(vas: characterVAs),
        ];

        return Scaffold(
          appBar: AppBar(
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FavouriteButton(
                  isFavourite: (character["isFavourite"] as bool?) ?? false,
                  onToggle: () => toggleFavourite(characterId: widget.id),
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView.builder(
              itemCount: sections.length,
              itemBuilder: (context, index) => KeepAliveSection(
                key: ValueKey('char_sec_$index'),
                child: sections[index],
              ),
            ),
          ),
        );
      },
    );
  }
}
