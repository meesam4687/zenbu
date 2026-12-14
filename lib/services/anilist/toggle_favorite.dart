import 'package:zenbu/services/anilist/anilist_client.dart';

Future<Map<String, dynamic>> toggleFavourite({
  int? animeId,
  int? mangaId,
  int? characterId,
  int? staffId,
}) async {
  const String query = '''
    mutation (\$animeId: Int, \$mangaId: Int, \$characterId: Int, \$staffId: Int) {
      ToggleFavourite(
        animeId: \$animeId,
        mangaId: \$mangaId,
        characterId: \$characterId,
        staffId: \$staffId
      ) {
        anime {
          pageInfo {
            total
          }
        }
        manga {
          pageInfo {
            total
          }
        }
        characters {
          pageInfo {
            total
          }
        }
        staff {
          pageInfo {
            total
          }
        }
      }
    }
  ''';

  return executeQuery(
    query,
    variables: {
      "animeId": ?animeId,
      "mangaId": ?mangaId,
      "characterId": ?characterId,
      "staffId": ?staffId,
    },
  );
}
