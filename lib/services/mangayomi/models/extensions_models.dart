class ExtRepo {
  final String name;
  final String website;
  final String jsonUrl;
  final String ecosystem;

  ExtRepo({
    required this.name,
    required this.website,
    required this.jsonUrl,
    this.ecosystem = 'mangayomi',
  });

  String get ecosystemLabel => switch (ecosystem) {
    'mihon' => 'Mihon',
    'aniyomi' => 'Aniyomi',
    'lnreader' => 'LNReader',
    _ => 'Mangayomi',
  };

  factory ExtRepo.fromJson(Map<String, dynamic> json) {
    return ExtRepo(
      name: json['meta']?['name'] ?? json['name'] ?? 'Unknown Repo',
      website: json['meta']?['website'] ?? json['website'] ?? '',
      jsonUrl: json['jsonUrl'] ?? '',
      ecosystem: json['ecosystem']?.toString() ?? 'mangayomi',
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'website': website,
    'jsonUrl': jsonUrl,
    'ecosystem': ecosystem,
  };

  @override
  bool operator ==(Object other) {
    return other is ExtRepo && jsonUrl == other.jsonUrl;
  }

  @override
  int get hashCode => jsonUrl.hashCode;
}

class ExtSource {
  final String name;
  final int id;
  final String baseUrl;
  final String lang;
  final String version;
  final String sourceCodeUrl;
  String? sourceCode;
  final String iconUrl;
  final int itemType;
  final bool isNsfw;
  final String apiUrl;
  final String dateFormat;
  final String dateFormatLocale;
  final int sourceCodeLanguage;
  final String pkgName;
  final String sourceId;
  final String ecosystem;
  final List<Map<String, dynamic>> subSources;

  ExtSource({
    required this.name,
    required this.id,
    required this.baseUrl,
    required this.lang,
    required this.version,
    required this.sourceCodeUrl,
    this.sourceCode,
    this.iconUrl = '',
    int? itemType,
    bool? isManga,
    this.isNsfw = false,
    this.apiUrl = '',
    this.dateFormat = '',
    this.dateFormatLocale = '',
    this.sourceCodeLanguage = 1,
    this.pkgName = '',
    this.sourceId = '',
    String? ecosystem,
    this.subSources = const [],
  }) : itemType = itemType ?? (isManga == false ? 1 : 0),
       ecosystem =
           ecosystem ??
           (sourceCodeLanguage == 2
               ? 'mihon'
               : sourceCodeLanguage == 4
               ? 'aniyomi'
               : sourceCodeLanguage == 3
               ? 'lnreader'
               : 'mangayomi');

  bool get isNovel => itemType == 2 || sourceCodeLanguage == 3;
  bool get isAnime => itemType == 1;
  bool get isManga => itemType == 0;
  bool get isMihon => ecosystem == 'mihon' || sourceCodeLanguage == 2;
  bool get isAniyomi => ecosystem == 'aniyomi' || sourceCodeLanguage == 4;
  bool get isApkExtension => isMihon || isAniyomi;

  String get appLabel => switch (ecosystem) {
    'mihon' => 'Mihon',
    'aniyomi' => 'Aniyomi',
    'lnreader' => 'LNReader',
    _ => 'Mangayomi',
  };

  static int stablePackageId(String pkgName) {
    int hash = 0x811c9dc5;
    for (final unit in pkgName.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  static final RegExp _namePrefixRegex = RegExp(
    r'^(Tachiyomi|Aniyomi|Mihon|Anikku):\s*',
  );

  static String cleanExtensionName(String raw) {
    return raw.replaceFirst(_namePrefixRegex, '').trim();
  }

  static String convertLnreaderLang(dynamic langOrMap) {
    final lang = langOrMap is Map ? langOrMap['lang'] : langOrMap;
    if (lang is String) {
      final clean = lang.replaceAll('\u200e', '').trim();
      switch (clean) {
        case "العربية":
          return "ar";
        case "中文, 汉语, 漢語":
          return "zh";
        case "English":
          return "en";
        case "Français":
          return "fr";
        case "Bahasa Indonesia":
          return "id";
        case "日本語":
          return "ja";
        case "조선말, 한국어":
          return "ko";
        case "Polski":
          return "pl";
        case "Português":
          return "pt";
        case "Русский":
          return "ru";
        case "Español":
          return "es";
        case "বাংলা":
          return "bn";
        case "ไทย":
          return "th";
        case "Türkçe":
          return "tr";
        case "Українська":
          return "uk";
        case "Tiếng Việt":
          return "vi";
        case "Multi":
          return "all";
        default:
          return clean.length <= 3 ? clean.toLowerCase() : "all";
      }
    }
    return "all";
  }

  factory ExtSource.fromJson(Map<String, dynamic> json, {String? repoBaseUrl}) {
    final bool isTachiyomiLegacy =
        json.containsKey('pkg') && json.containsKey('apk');
    if (isTachiyomiLegacy) {
      final pkg = json['pkg']?.toString() ?? '';
      final apk = json['apk']?.toString() ?? '';
      final rawName = json['name']?.toString() ?? pkg;
      final isAniyomiPkg =
          pkg.startsWith('eu.kanade.tachiyomi.animeextension') ||
          apk.startsWith('aniyomi-') ||
          rawName.startsWith('Aniyomi:');
      final rawSources = (json['sources'] as List?) ?? const [];
      final sources = rawSources
          .whereType<Map>()
          .map(
            (s) => {
              'id': s['id']?.toString() ?? '',
              'name': s['name']?.toString() ?? '',
              'lang': s['lang']?.toString() ?? json['lang']?.toString() ?? '',
              'baseUrl': s['baseUrl']?.toString() ?? '',
            },
          )
          .toList();
      final firstSrc = sources.isNotEmpty ? sources.first : null;
      final base = repoBaseUrl ?? '';
      final apkUrl = apk.startsWith('http')
          ? apk
          : (base.isNotEmpty ? '$base/apk/$apk' : apk);
      final rawIcon = json['icon']?.toString() ?? json['iconUrl']?.toString();
      final iconUrl = (rawIcon != null && rawIcon.isNotEmpty)
          ? (rawIcon.startsWith('http')
                ? rawIcon
                : (base.isNotEmpty ? '$base/icon/$rawIcon' : rawIcon))
          : (base.isNotEmpty && pkg.isNotEmpty ? '$base/icon/$pkg.png' : '');
      final nsfwVal = json['nsfw'];
      final isNsfw = nsfwVal == 1 || nsfwVal == true || nsfwVal == '1';

      return ExtSource(
        name: cleanExtensionName(rawName),
        id: stablePackageId(pkg),
        baseUrl: firstSrc?['baseUrl']?.toString() ?? '',
        lang:
            json['lang']?.toString() ?? firstSrc?['lang']?.toString() ?? 'all',
        version: json['version']?.toString() ?? '',
        sourceCodeUrl: apkUrl,
        iconUrl: iconUrl,
        itemType: isAniyomiPkg ? 1 : 0,
        isManga: !isAniyomiPkg,
        isNsfw: isNsfw,
        sourceCodeLanguage: isAniyomiPkg ? 4 : 2,
        pkgName: pkg,
        sourceId: firstSrc?['id']?.toString() ?? '',
        ecosystem: isAniyomiPkg ? 'aniyomi' : 'mihon',
        subSources: sources,
      );
    }

    final bool isLnreaderPlugin =
        (json['site'] != null && json['url'] != null) ||
        ((json['id'] is String &&
                int.tryParse(json['id'].toString()) == null) &&
            (json['site'] != null || json['url'] != null));

    final int sourceLang = isLnreaderPlugin
        ? 3
        : (json['sourceCodeLanguage'] is int
              ? json['sourceCodeLanguage'] as int
              : (json['sourceCodeLanguage'] != null
                    ? int.tryParse(json['sourceCodeLanguage'].toString()) ?? 1
                    : 1));

    int parsedItemType;
    if (isLnreaderPlugin) {
      parsedItemType = 2;
    } else if (json['itemType'] is int) {
      parsedItemType = json['itemType'] as int;
    } else if (json['itemType'] != null &&
        int.tryParse(json['itemType'].toString()) != null) {
      parsedItemType = int.parse(json['itemType'].toString());
    } else if (sourceLang == 3) {
      parsedItemType = 2;
    } else if (json['isNovel'] == true) {
      parsedItemType = 2;
    } else if (json['isAnime'] == true) {
      parsedItemType = 1;
    } else if (json['isManga'] == true) {
      parsedItemType = 0;
    } else if (json['isManga'] == false) {
      parsedItemType = 1;
    } else {
      parsedItemType = 0;
    }

    final String rawLnreaderId = isLnreaderPlugin
        ? (json['id']?.toString().trim() ?? '')
        : '';

    final int id = isLnreaderPlugin
        ? ExtSource.stablePackageId(
            'lnreader:${rawLnreaderId.isNotEmpty ? rawLnreaderId : '${json['name']}:${json['lang']}'}',
          )
        : (json['id'] is int
              ? json['id'] as int
              : (int.tryParse(json['id']?.toString() ?? '') ??
                    ExtSource.stablePackageId(
                      '${json['name']}:${json['lang']}',
                    )));

    final String lang = isLnreaderPlugin
        ? convertLnreaderLang(json['lang'])
        : (json['lang']?.toString() ?? '');

    final String? savedEcosystem = isLnreaderPlugin
        ? 'lnreader'
        : json['ecosystem']?.toString();
    final List<Map<String, dynamic>> parsedSubSources =
        (json['subSources'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const [];

    return ExtSource(
      name: json['name'] ?? '',
      id: id,
      baseUrl: json['baseUrl'] ?? json['site'] ?? '',
      lang: lang,
      version: json['version'] ?? '',
      sourceCodeUrl: json['sourceCodeUrl'] ?? json['url'] ?? '',
      sourceCode: json['sourceCode'],
      iconUrl: json['iconUrl'] ?? json['icon'] ?? '',
      itemType: parsedItemType,
      isManga: parsedItemType == 0,
      isNsfw: json['isNsfw'] ?? false,
      apiUrl: json['apiUrl'] ?? '',
      dateFormat: json['dateFormat'] ?? '',
      dateFormatLocale: json['dateFormatLocale'] ?? '',
      sourceCodeLanguage: sourceLang,
      pkgName: json['pkgName']?.toString() ?? '',
      sourceId: rawLnreaderId.isNotEmpty
          ? rawLnreaderId
          : (json['sourceId']?.toString() ?? ''),
      ecosystem: savedEcosystem,
      subSources: parsedSubSources,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'id': id,
    'baseUrl': baseUrl,
    'lang': lang,
    'version': version,
    'sourceCodeUrl': sourceCodeUrl,
    'sourceCode': sourceCode,
    'iconUrl': iconUrl,
    'itemType': itemType,
    'isManga': isManga,
    'isNsfw': isNsfw,
    'apiUrl': apiUrl,
    'dateFormat': dateFormat,
    'dateFormatLocale': dateFormatLocale,
    'sourceCodeLanguage': sourceCodeLanguage,
    if (pkgName.isNotEmpty) 'pkgName': pkgName,
    if (sourceId.isNotEmpty) 'sourceId': sourceId,
    'ecosystem': ecosystem,
    if (subSources.isNotEmpty) 'subSources': subSources,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExtSource && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class ExtEpisode {
  final String name;
  final String url;
  final String? thumbnailUrl;
  final String? description;

  ExtEpisode({
    required this.name,
    required this.url,
    this.thumbnailUrl,
    this.description,
  });

  factory ExtEpisode.fromJson(Map<String, dynamic> json) {
    return ExtEpisode(
      name: json['name'] ?? '',
      url: json['url'] ?? '',
      thumbnailUrl:
          json['thumbnailUrl'] ??
          json['thumbnail'] ??
          json['coverUrl'] ??
          json['cover'],
      description: json['description'],
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'thumbnailUrl': thumbnailUrl,
    'description': description,
  };
}

class ExtSubtitle {
  final String file;
  final String label;

  ExtSubtitle({required this.file, required this.label});

  factory ExtSubtitle.fromJson(Map<String, dynamic> json) {
    return ExtSubtitle(
      file: json['file'] ?? '',
      label: json['label'] ?? 'Unknown',
    );
  }

  Map<String, dynamic> toJson() => {'file': file, 'label': label};
}

class ExtAudio {
  final String file;
  final String label;

  const ExtAudio({required this.file, required this.label});

  factory ExtAudio.fromJson(Map<String, dynamic> json) {
    return ExtAudio(
      file: json['file']?.toString().trim() ?? '',
      label: json['label']?.toString().trim() ?? 'Audio',
    );
  }

  Map<String, dynamic> toJson() => {'file': file, 'label': label};
}

class ExtVideo {
  final String url;
  final String originalUrl;
  final String quality;
  final Map<String, String> headers;
  final List<ExtSubtitle> subtitles;
  final List<ExtAudio> audios;

  ExtVideo({
    required this.url,
    required this.originalUrl,
    required this.quality,
    required this.headers,
    required this.subtitles,
    this.audios = const [],
  });

  factory ExtVideo.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'] ?? {};
    final Map<String, String> parsedHeaders = {};
    rawHeaders.forEach((key, val) {
      parsedHeaders[key.toString()] = val.toString();
    });

    final rawSubs = json['subtitles'] as List? ?? [];
    final parsedSubs = rawSubs
        .whereType<Map>()
        .map((e) => ExtSubtitle.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final rawAudios = json['audios'] as List? ?? [];
    final parsedAudios = rawAudios
        .whereType<Map>()
        .map((e) => ExtAudio.fromJson(Map<String, dynamic>.from(e)))
        .where((a) => a.file.isNotEmpty)
        .toList();

    return ExtVideo(
      url: json['url'] ?? '',
      originalUrl: json['originalUrl'] ?? '',
      quality: json['quality'] ?? 'Auto',
      headers: parsedHeaders,
      subtitles: parsedSubs,
      audios: parsedAudios,
    );
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'originalUrl': originalUrl,
    'quality': quality,
    'headers': headers,
    'subtitles': subtitles.map((e) => e.toJson()).toList(),
    if (audios.isNotEmpty) 'audios': audios.map((e) => e.toJson()).toList(),
  };
}
