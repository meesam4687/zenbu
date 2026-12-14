import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zenbu/services/extension_repo_parser.dart';
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_source.dart';
import 'package:zenbu/services/mangayomi/eval/interface.dart';
import 'package:zenbu/services/mangayomi/eval/dart/service.dart';
import 'package:zenbu/services/mangayomi/eval/javascript/service.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/service.dart';
import 'package:zenbu/services/native_extension_service.dart';

import 'package:zenbu/services/local_source_service.dart';
import 'package:zenbu/services/mangayomi/eval/model/filter.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_manga.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_pages.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_video.dart';
import 'package:zenbu/services/mangayomi/eval/model/source_preference.dart';

class RepoService {
  static const String _reposKey = 'ext_repos';
  static const String _installedKey = 'ext_installed';
  static const String _sourceCodePrefix = 'ext_source_code_';
  static const String _defaultSourceKeyPrefix = 'ext_default_source_';
  static const Duration _memoryCacheTtl = Duration(minutes: 15);
  static final Map<String, ({DateTime fetchedAt, List<ExtSource> items})>
  _memRepoCache = {};

  static Future<File> _repoCacheFile(String jsonUrl) async {
    final dir = await getTemporaryDirectory();
    final cacheDir = Directory('${dir.path}/repo_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return File('${cacheDir.path}/${ExtSource.stablePackageId(jsonUrl)}.bin');
  }

  static Future<void> _writeRepoCache(
    String jsonUrl,
    List<ExtSource> extensions, {
    Uint8List? rawBytes,
  }) async {
    _memRepoCache[jsonUrl] = (fetchedAt: DateTime.now(), items: extensions);
    if (rawBytes == null || rawBytes.isEmpty) return;
    try {
      final file = await _repoCacheFile(jsonUrl);
      await file.writeAsBytes(rawBytes, flush: true);
    } catch (_) {}
  }

  static Future<List<ExtSource>?> _readRepoCache(
    String jsonUrl, {
    String? repoName,
    String? repoWebsite,
  }) async {
    final mem = _memRepoCache[jsonUrl];
    if (mem != null) return mem.items;
    try {
      final file = await _repoCacheFile(jsonUrl);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final parsed = await ExtensionRepoParser.parseRawBytes(
        jsonUrl,
        bytes,
        customName: repoName,
        customWebsite: repoWebsite,
      );
      final stat = await file.stat();
      _memRepoCache[jsonUrl] = (
        fetchedAt: stat.modified,
        items: parsed.extensions,
      );
      return parsed.extensions;
    } catch (_) {
      return null;
    }
  }

  static int getSourceType(ExtSource ext) {
    if (ext.isNovel) return 2;
    if (ext.isAnime) return 1;
    return 0;
  }

  static Future<int?> getDefaultSourceId(int itemType) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('$_defaultSourceKeyPrefix$itemType');
  }

  static Future<void> setDefaultSourceId(int itemType, int sourceId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_defaultSourceKeyPrefix$itemType', sourceId);
  }

  static Future<void> clearDefaultSourceId(int itemType) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_defaultSourceKeyPrefix$itemType');
  }

  static Future<List<ExtRepo>> getRepos() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> raw = prefs.getStringList(_reposKey) ?? [];
    return raw.map((e) => ExtRepo.fromJson(json.decode(e))).toList();
  }

  static Future<void> addRepo(
    String url, {
    String? customName,
    String? customWebsite,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final repos = await getRepos();

    if (repos.any((r) => r.jsonUrl == url)) {
      throw Exception('Repository already exists');
    }

    final parsed = await ExtensionRepoParser.fetchAndParse(
      url,
      customName: customName,
      customWebsite: customWebsite,
    );

    if (repos.any((r) => r.jsonUrl == parsed.repo.jsonUrl)) {
      throw Exception('Repository already exists');
    }

    repos.add(parsed.repo);

    final rawList = repos.map((e) => json.encode(e.toJson())).toList();
    await prefs.setStringList(_reposKey, rawList);
    await _writeRepoCache(
      parsed.repo.jsonUrl,
      parsed.extensions,
      rawBytes: parsed.rawBytes,
    );
  }

  static Future<void> deleteRepo(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final repos = await getRepos();
    repos.removeWhere((r) => r.jsonUrl == url);
    final rawList = repos.map((e) => json.encode(e.toJson())).toList();
    await prefs.setStringList(_reposKey, rawList);
    _memRepoCache.remove(url);
    try {
      final file = await _repoCacheFile(url);
      if (await file.exists()) await file.delete();
      final legacyJson = File(
        '${file.parent.path}/${ExtSource.stablePackageId(url)}.json',
      );
      if (await legacyJson.exists()) await legacyJson.delete();
    } catch (_) {}
  }

  static Future<List<ExtSource>> fetchExtensionsFromRepo(
    ExtRepo repo, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final mem = _memRepoCache[repo.jsonUrl];
      if (mem != null &&
          DateTime.now().difference(mem.fetchedAt) < _memoryCacheTtl) {
        return mem.items;
      }
    }
    try {
      final parsed = await ExtensionRepoParser.fetchAndParse(
        repo.jsonUrl,
        customName: repo.name,
        customWebsite: repo.website,
      );
      await _writeRepoCache(
        repo.jsonUrl,
        parsed.extensions,
        rawBytes: parsed.rawBytes,
      );
      return parsed.extensions;
    } catch (_) {
      return await _readRepoCache(
            repo.jsonUrl,
            repoName: repo.name,
            repoWebsite: repo.website,
          ) ??
          [];
    }
  }

  static Future<List<ExtSource>> getCachedAllExtensions() async {
    final repos = await getRepos();
    if (repos.isEmpty) return [];
    final lists = await Future.wait(
      repos.map(
        (r) =>
            _readRepoCache(r.jsonUrl, repoName: r.name, repoWebsite: r.website),
      ),
    );
    return _deduplicate(lists.whereType<List<ExtSource>>());
  }

  static Future<List<ExtSource>> fetchAllExtensions({
    bool forceRefresh = false,
  }) async {
    final repos = await getRepos();
    if (repos.isEmpty) return [];
    final lists = await Future.wait(
      repos.map(
        (repo) => fetchExtensionsFromRepo(repo, forceRefresh: forceRefresh),
      ),
    );
    return _deduplicate(lists);
  }

  static List<ExtSource> _deduplicate(Iterable<List<ExtSource>> lists) {
    final List<ExtSource> all = [];
    final Set<int> seenIds = {};
    for (final extList in lists) {
      for (final ext in extList) {
        if (seenIds.add(ext.id)) {
          all.add(ext);
        }
      }
    }
    return all;
  }

  static Future<List<ExtSource>> getInstalledExtensions() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> raw = prefs.getStringList(_installedKey) ?? [];
    final list = raw.map((e) => ExtSource.fromJson(json.decode(e))).toList();

    for (final ext in list) {
      ext.sourceCode = prefs.getString('$_sourceCodePrefix${ext.id}');
    }
    return list;
  }

  static Future<bool> isInstalled(int id) async {
    final installed = await getInstalledExtensions();
    return installed.any((e) => e.id == id);
  }

  static Future<void> installExtension(ExtSource source) async {
    final prefs = await SharedPreferences.getInstance();

    ExtSource installedSource = source;
    if (source.isApkExtension) {
      if (!Platform.isAndroid) {
        throw Exception(
          '${source.appLabel} APK extensions are only supported on Android.',
        );
      }
      if (source.sourceCodeUrl.isEmpty) {
        throw Exception('Extension APK download URL is empty.');
      }
      final res = await http
          .get(Uri.parse(source.sourceCodeUrl))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw Exception(
          'Failed to download extension APK (HTTP ${res.statusCode})',
        );
      }

      final tempDir = await getTemporaryDirectory();
      final safePkg = source.pkgName.isNotEmpty
          ? source.pkgName
          : 'ext_${source.id}';
      final tmpApk = File('${tempDir.path}/$safePkg.apk');
      await tmpApk.writeAsBytes(res.bodyBytes, flush: true);

      try {
        final info = await NativeExtensionService.installApk(
          pkgName: source.pkgName,
          filePath: tmpApk.path,
        );
        final resolvedPkg = info['pkgName']?.toString() ?? source.pkgName;
        final resolvedEco = info['ecosystem']?.toString() ?? source.ecosystem;
        final rawSources = (info['sources'] as List?) ?? const [];
        final resolvedSubs = rawSources
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final firstSub = resolvedSubs.isNotEmpty ? resolvedSubs.first : null;

        installedSource = ExtSource(
          name: source.name,
          id: source.id,
          baseUrl: source.baseUrl.isNotEmpty
              ? source.baseUrl
              : (firstSub?['baseUrl']?.toString() ?? ''),
          lang: source.lang,
          version: source.version,
          sourceCodeUrl: source.sourceCodeUrl,
          iconUrl: source.iconUrl,
          itemType: resolvedEco == 'aniyomi' ? 1 : 0,
          isManga: resolvedEco != 'aniyomi',
          isNsfw: source.isNsfw,
          sourceCodeLanguage: resolvedEco == 'aniyomi' ? 4 : 2,
          pkgName: resolvedPkg,
          sourceId: source.sourceId.isNotEmpty
              ? source.sourceId
              : (firstSub?['id']?.toString() ?? ''),
          ecosystem: resolvedEco,
          subSources: resolvedSubs.isNotEmpty
              ? resolvedSubs
              : source.subSources,
        );
      } finally {
        if (await tmpApk.exists()) {
          await tmpApk.delete();
        }
      }
    } else {
      final res = await http.get(
        Uri.parse(source.sourceCodeUrl),
        headers: source.ecosystem == 'lnreader'
            ? const {'pragma': 'no-cache', 'cache-control': 'no-cache'}
            : null,
      );
      if (res.statusCode != 200) {
        throw Exception(
          'Failed to download extension source code (HTTP ${res.statusCode})',
        );
      }
      final sourceCode = utf8.decode(res.bodyBytes, allowMalformed: true);
      installedSource.sourceCode = sourceCode;
      await prefs.setString('$_sourceCodePrefix${source.id}', sourceCode);
    }

    final installed = await getInstalledExtensions();
    installed.removeWhere((e) => e.id == installedSource.id);
    installed.add(installedSource);

    final rawList = installed.map((e) {
      final copy = e.toJson()..remove('sourceCode');
      return json.encode(copy);
    }).toList();
    await prefs.setStringList(_installedKey, rawList);
  }

  static Future<void> uninstallExtension(ExtSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final installed = await getInstalledExtensions();
    installed.removeWhere((e) => e.id == source.id);

    if (source.isApkExtension &&
        Platform.isAndroid &&
        source.pkgName.isNotEmpty) {
      await NativeExtensionService.uninstallApk(source.pkgName);
    } else {
      await prefs.remove('$_sourceCodePrefix${source.id}');
    }

    final rawList = installed.map((e) {
      final copy = e.toJson()..remove('sourceCode');
      return json.encode(copy);
    }).toList();
    await prefs.setStringList(_installedKey, rawList);

    final type = getSourceType(source);
    final currentDefault = prefs.getInt('$_defaultSourceKeyPrefix$type');
    if (currentDefault == source.id) {
      await prefs.remove('$_defaultSourceKeyPrefix$type');
    }
  }

  static Future<ExtensionService> loadExtensionEngine(ExtSource source) async {
    if (source.id == -1) {
      return LocalExtensionService();
    }

    final prefs = await SharedPreferences.getInstance();

    final Map<String, dynamic> userPrefs = {};
    final prefix = 'ext_pref_${source.id}_';
    final keys = prefs.getKeys();
    for (final key in keys) {
      if (key.startsWith(prefix)) {
        final prefKey = key.substring(prefix.length);
        final rawVal = prefs.getString(key);
        if (rawVal != null) {
          try {
            userPrefs[prefKey] = json.decode(rawVal);
          } catch (_) {}
        }
      }
    }

    if (source.isApkExtension) {
      if (!Platform.isAndroid) {
        throw Exception(
          '${source.appLabel} extensions are only supported on Android.',
        );
      }
      final selectedSubSourceId =
          userPrefs['__subsource_id']?.toString() ?? source.sourceId;
      final mSource = Source(
        id: source.id,
        name: source.name,
        baseUrl: source.baseUrl,
        lang: source.lang,
        isNsfw: source.isNsfw,
        sourceCodeUrl: source.sourceCodeUrl,
        iconUrl: source.iconUrl,
        isManga: source.isManga,
        version: source.version,
        sourceCodeLanguage: source.isAniyomi
            ? SourceCodeLanguage.aniyomi
            : SourceCodeLanguage.mihon,
      );
      final nativeService = NativeExtensionService(
        mSource,
        pkgName: source.pkgName,
        ecosystem: source.ecosystem,
        sourceId: selectedSubSourceId,
        userPrefs: userPrefs,
      );
      await nativeService.warmUp();
      return nativeService;
    }

    final sourceCode = prefs.getString('$_sourceCodePrefix${source.id}');
    if (sourceCode == null || sourceCode.isEmpty) {
      throw Exception(
        'Extension source code not found. Please install/re-install it.',
      );
    }

    final mSource = Source(
      id: source.id,
      name: source.name,
      baseUrl: source.baseUrl,
      lang: source.lang,
      isNsfw: source.isNsfw,
      sourceCode: sourceCode,
      sourceCodeUrl: source.sourceCodeUrl,
      iconUrl: source.iconUrl,
      isManga: source.isManga,
      apiUrl: source.apiUrl,
      dateFormat: source.dateFormat,
      dateFormatLocale: source.dateFormatLocale,
      version: source.version,
      sourceCodeLanguage:
          (source.sourceCodeLanguage == 0 ||
              source.sourceCodeUrl
                  .toLowerCase()
                  .split('?')
                  .first
                  .endsWith('.dart'))
          ? SourceCodeLanguage.dart
          : (source.sourceCodeLanguage == 3
                ? SourceCodeLanguage.lnreader
                : SourceCodeLanguage.javascript),
    );

    if (mSource.sourceCodeLanguage == SourceCodeLanguage.dart) {
      return DartExtensionService(mSource);
    } else if (mSource.sourceCodeLanguage == SourceCodeLanguage.lnreader) {
      final lnPluginId = source.sourceId.isNotEmpty
          ? source.sourceId
          : source.id.toString();
      final lnStoragePrefix = 'ln_storage_${lnPluginId}_DB_';
      final Map<String, String> initialStorage = {};
      for (final key in keys) {
        if (key.startsWith(lnStoragePrefix)) {
          final storageKey = key.substring(lnStoragePrefix.length);
          final rawVal = prefs.getString(key);
          if (rawVal != null) {
            initialStorage[storageKey] = rawVal;
          }
        }
      }
      return LNReaderExtensionService(
        mSource,
        userPrefs: userPrefs,
        initialStorage: initialStorage,
        pluginId: lnPluginId,
      );
    } else {
      return JsExtensionService(mSource, userPrefs: userPrefs);
    }
  }

  static Future<List<dynamic>> getExtensionPreferences(ExtSource source) async {
    final service = await loadExtensionEngine(source);
    try {
      if (service is NativeExtensionService) {
        final prefs = await service.getSourcePreferencesAsync();
        final list = prefs.map((e) => e.toJson()).toList();
        if (source.subSources.length > 1) {
          final entries = source.subSources
              .map(
                (s) =>
                    '${s['name'] ?? source.name} (${(s['lang'] ?? 'all').toString().toUpperCase()})',
              )
              .toList();
          final entryValues = source.subSources
              .map((s) => s['id']?.toString() ?? '')
              .toList();
          final currIdx = entryValues.indexOf(source.sourceId);
          list.insert(0, {
            'id': '__subsource_id'.hashCode,
            'sourceId': source.id,
            'key': '__subsource_id',
            'listPreference': {
              'title': 'Source Language',
              'summary':
                  'Select which source/language inside this extension to use',
              'valueIndex': currIdx >= 0 ? currIdx : 0,
              'entries': entries,
              'entryValues': entryValues,
            },
          });
        }
        return list;
      }
      final prefs = service.getSourcePreferences();
      return prefs.map((e) => e.toJson()).toList();
    } finally {
      service.dispose();
    }
  }
}

class LocalExtensionService implements ExtensionService {
  @override
  late Source source;

  @override
  int? get lastStatusCode => 200;

  @override
  String? get lastRequestUrl => null;

  @override
  String get sourceBaseUrl => '';

  @override
  bool get supportsLatest => false;

  @override
  Map<String, String> getHeaders() => {};

  @override
  Future<MPages> getPopular(int page) async => MPages(list: []);

  @override
  Future<MPages> getLatestUpdates(int page) async => MPages(list: []);

  @override
  Future<MPages> search(String query, int page, List<dynamic> filters) async =>
      MPages(list: []);

  @override
  Future<MManga> getDetail(String url) async => MManga();

  @override
  Future<List<PageUrl>> getPageList(String url) async => [];

  @override
  Future<List<Video>> getVideoList(String url) async => [];

  @override
  Future<String> getHtmlContent(String name, String url) async {
    return await LocalSourceService.readLocalNovelContent(url);
  }

  @override
  Future<String> cleanHtmlContent(String html) async => html;

  @override
  FilterList getFilterList() => FilterList([]);

  @override
  List<SourcePreference> getSourcePreferences() => [];

  @override
  void dispose() {}
}
