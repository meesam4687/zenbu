import 'package:zenbu/services/anilist/anilist_client.dart';

Future<Map<String, dynamic>> getStaffData(int id) async {
  const String query = '''
    query(\$id: Int) {
      Staff(id: \$id) { 
        isFavourite
        name { 
          full 
          native 
          alternative
        } 
        image {
          large 
        } 
        gender 
        description(asHtml: false)
        staffMedia {
          edges { 
            node { 
              id 
              title { 
                romaji 
              } 
              type 
              coverImage { 
                extraLarge 
              } 
              mediaListEntry {
                id
                status
                progress
                score
                repeat
                startedAt { day month year }
                completedAt { day month year }
              }
            } 
            staffRole
          } 
        } 
        characters(sort: FAVOURITES_DESC) {
          edges { 
            role
            node { 
              id 
              name { 
                full 
              } 
              image { 
                large 
              } 
            } 
          } 
        } 
      }
    }
  ''';

  return executeQuery(query, variables: {"id": id});
}
