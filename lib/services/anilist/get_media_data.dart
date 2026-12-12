import 'package:zenbu/services/anilist/anilist_client.dart';

Future<Map<String, dynamic>> getAnimeData(int id) async {
  const String query = '''
    query(\$id: Int) {
      Media(id: \$id) {
        idMal
        isFavourite
        title {
          english
          native
          romaji
        }
        synonyms
        format
        coverImage {
          extraLarge
        }
        bannerImage
        status
        episodes
        streamingEpisodes {
          title
          thumbnail
        }
        startDate {
          day
          month
          year
        }
        endDate {
          day
          month
          year
        }
        season
        seasonYear
        description
        duration
        nextAiringEpisode {
          airingAt
          episode
        }
        countryOfOrigin
        source
        genres
        meanScore
        studios {
          nodes {
            name
          }
        }
        staff(page: 1, perPage: 12) {
          pageInfo {
            hasNextPage
          }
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
        recommendations(page: 1, perPage: 12) {
          pageInfo {
            hasNextPage
          }
          edges {
            node {
              media: mediaRecommendation {
                id
                title {
                  romaji
                }
                coverImage {
                  extraLarge
                } 
                type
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
            }
          }
        }
        externalLinks {
          id
          url
          site
          type
          language
          color
          icon
          notes
          isDisabled
        } 
        tags {
          name
        }
        relations {
          edges {
            relationType(version: 2)
              node {
                id
                type
                title {
                  romaji
                }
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
          }
        }
        characters(page: 1, perPage: 12, sort: [ROLE]) {
          pageInfo {
            hasNextPage
          }
          characters: edges {
            role
            node {
              id
              name { 
                full
                native
              }
              image {
                large
              } 
            }
          }
        }
        mediaListEntry {
          id
          mediaId
          progress
          status
          startedAt { 
            day 
            month 
            year 
          } 
          completedAt { 
            day 
            month 
            year 
          } 
          score 
          repeat
        }
      }
    }
  ''';

  return executeQuery(query, variables: {"id": id});
}

Future<Map<String, dynamic>> getMangaData(int id) async {
  const String query = '''
    query(\$id: Int) {
      Media(id: \$id) {
        isFavourite
        title {
          english
          native
          romaji
        }
        synonyms
        format
        coverImage {
          extraLarge
        }
        bannerImage
        status
        chapters
        startDate {
          day
          month
          year
        }
        endDate {
          day
          month
          year
        }
        season
        seasonYear
        description
        duration
        countryOfOrigin
        source
        genres
        meanScore
        staff(page: 1, perPage: 12) {
          pageInfo {
            hasNextPage
          }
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
        recommendations(page: 1, perPage: 12) {
          pageInfo {
            hasNextPage
          }
          edges {
            node {
              media: mediaRecommendation {
                id
                title {
                  romaji
                }
                coverImage {
                  extraLarge
                } 
                type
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
            }
          }
        }
        externalLinks {
          id
          url
          site
          type
          language
          color
          icon
          notes
          isDisabled
        } 
        tags {
          name
        }
        relations {
          edges {
            relationType(version: 2)
              node {
                id
                type
                title {
                  romaji
                }
                coverImage {
                  extraLarge
                }
              }
          }
        }
        characters(page: 1, perPage: 12, sort: [ROLE]) {
          pageInfo {
            hasNextPage
          }
          characters: edges {
            role
            node {
              id
              name { 
                full
                native
              }
              image {
                large
              } 
            }
          }
        }
        mediaListEntry {
          id
          mediaId
          progress
          status
          startedAt { 
            day 
            month 
            year 
          } 
          completedAt { 
            day 
            month 
            year 
          } 
          score 
          repeat
        }
      }
    }
  ''';

  return executeQuery(query, variables: {"id": id});
}

Future<Map<String, dynamic>> getMediaCharacters(int id, int page) async {
  const String query = '''
    query(\$id: Int, \$page: Int) {
      Media(id: \$id) {
        characters(page: \$page, perPage: 12, sort: [ROLE]) {
          pageInfo {
            hasNextPage
          }
          characters: edges {
            role
            node {
              id
              name { 
                full
                native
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

  return executeQuery(query, variables: {"id": id, "page": page});
}

Future<Map<String, dynamic>> getMediaStaff(int id, int page) async {
  const String query = '''
    query(\$id: Int, \$page: Int) {
      Media(id: \$id) {
        staff(page: \$page, perPage: 12) {
          pageInfo {
            hasNextPage
          }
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

  return executeQuery(query, variables: {"id": id, "page": page});
}

Future<Map<String, dynamic>> getMediaRecommendations(int id, int page) async {
  const String query = '''
    query(\$id: Int, \$page: Int) {
      Media(id: \$id) {
        recommendations(page: \$page, perPage: 12) {
          pageInfo {
            hasNextPage
          }
          edges {
            node {
              media: mediaRecommendation {
                id
                title {
                  romaji
                }
                coverImage {
                  extraLarge
                } 
                type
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
            }
          }
        }
      }
    }
  ''';

  return executeQuery(query, variables: {"id": id, "page": page});
}
