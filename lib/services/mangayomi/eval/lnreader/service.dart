import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zenbu/services/mangayomi/eval/interface.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/http.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_cheerio.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_htmlparser.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_libs.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_polyfills.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/m_plugin.dart';
import 'package:zenbu/services/mangayomi/eval/model/filter.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_chapter.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_manga.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_pages.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_source.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_video.dart';
import 'package:zenbu/services/mangayomi/eval/model/source_preference.dart';

class LNReaderExtensionService implements ExtensionService {
  late JavascriptRuntime runtime;
  @override
  late Source source;
  final Map<String, dynamic> userPrefs;
  final Map<String, String> initialStorage;
  final String pluginId;
  bool _isInitialized = false;
  late JsCheerio _jsCheerio;

  @override
  int? lastStatusCode;
  @override
  String? lastRequestUrl;

  LNReaderExtensionService(
    this.source, {
    Map<String, dynamic>? userPrefs,
    Map<String, String>? initialStorage,
    String? pluginId,
  }) : userPrefs = userPrefs != null
           ? Map<String, dynamic>.from(userPrefs)
           : {},
       initialStorage = initialStorage != null
           ? Map<String, String>.from(initialStorage)
           : {},
       pluginId = (pluginId != null && pluginId.isNotEmpty)
           ? pluginId
           : (source.id?.toString() ?? 'default');

  String get _storagePrefix => 'ln_storage_${pluginId}_DB_';

  void _init() {
    if (_isInitialized) return;
    runtime = getJavascriptRuntime();
    JsPolyfills(runtime).init();
    JsLibs(runtime).init();
    JsHttpClient(
      runtime,
      onResponseMeta: (url, status) {
        if (url != null) lastRequestUrl = url;
        if (status != null) lastStatusCode = status;
      },
      siteProvider: () => source.baseUrl ?? '',
    ).init();
    JsHtmlParser(runtime).init();
    _jsCheerio = JsCheerio(runtime)..init();

    final Map<String, String> storageCache = Map<String, String>.from(
      initialStorage,
    );

    runtime.onMessage('ln_storage_get', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      final key = list.isNotEmpty ? list[0]?.toString() : null;
      if (key == null) return null;
      if (storageCache.containsKey(key)) {
        return storageCache[key];
      }
      if (userPrefs.containsKey(key)) {
        return jsonEncode({
          'created': DateTime.now().toIso8601String(),
          'value': userPrefs[key],
        });
      }
      return null;
    });

    runtime.onMessage('ln_storage_set', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      final key = list.isNotEmpty ? list[0]?.toString() : null;
      final rawJson = list.length > 1 ? list[1]?.toString() : null;
      if (key == null || rawJson == null) return null;
      storageCache[key] = rawJson;
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map && decoded.containsKey('value')) {
          userPrefs[key] = decoded['value'];
        }
      } catch (_) {}
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('$_storagePrefix$key', rawJson);
      });
      return null;
    });

    runtime.onMessage('ln_storage_delete', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      final key = list.isNotEmpty ? list[0]?.toString() : null;
      if (key == null) return null;
      storageCache.remove(key);
      userPrefs.remove(key);
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove('$_storagePrefix$key');
      });
      return null;
    });

    runtime.onMessage('ln_storage_keys', (dynamic _) {
      return jsonEncode(storageCache.keys.toList());
    });

    userPrefs.forEach((key, val) {
      storageCache[key] = jsonEncode({
        'created': DateTime.now().toIso8601String(),
        'value': val,
      });
    });

    evalJsOrThrow(runtime, '''
const _lnDefaultCover = 'https://github.com/lnreader/lnreader-plugins/blob/master/public/static/coverNotAvailable.webp?raw=true';
const _lnPluginId = ${jsonEncode(pluginId)};
const _lnDefaultUserAgent = ${jsonEncode(JsHttpClient.defaultUserAgent)};

class _LNStorage {
  constructor(id) {
    this._id = id;
    this._mem = {};
  }
  set(key, value, expires) {
    const exp = expires instanceof Date ? expires.getTime() : expires;
    const item = { created: new Date().toISOString(), value: value };
    if (exp !== undefined) item.expires = exp;
    const serialized = JSON.stringify(item);
    this._mem[key] = serialized;
    sendMessage('ln_storage_set', JSON.stringify([key, serialized]));
  }
  get(key, raw) {
    let serialized = this._mem[key];
    if (serialized === undefined) {
      serialized = sendMessage('ln_storage_get', JSON.stringify([key]));
      if (serialized !== undefined && serialized !== null) {
        this._mem[key] = serialized;
      }
    }
    if (serialized !== undefined && serialized !== null && serialized !== '') {
      try {
        const item = typeof serialized === 'string' ? JSON.parse(serialized) : serialized;
        if (item && item.expires && Date.now() > item.expires) {
          this.delete(key);
          return undefined;
        }
        return raw ? item : (item ? item.value : undefined);
      } catch (_) {
        return raw ? { created: new Date().toISOString(), value: serialized } : serialized;
      }
    }
    if (typeof extension !== 'undefined' && extension && extension.pluginSettings && extension.pluginSettings[key]) {
      const defVal = extension.pluginSettings[key].value;
      if (defVal !== undefined) {
        return raw ? { created: new Date().toISOString(), value: defVal } : defVal;
      }
    }
    return undefined;
  }
  delete(key) {
    delete this._mem[key];
    sendMessage('ln_storage_delete', JSON.stringify([key]));
  }
  clearAll() {
    for (const k of this.getAllKeys()) this.delete(k);
  }
  getAllKeys() {
    const persisted = JSON.parse(sendMessage('ln_storage_keys', '[]') || '[]');
    const set = new Set([...persisted, ...Object.keys(this._mem)]);
    return Array.from(set);
  }
}

class _LNWebStorage {
  constructor() { this._data = {}; }
  get() { return Object.keys(this._data).length ? this._data : undefined; }
}

const _lnStorageInstance = new _LNStorage(_lnPluginId);
const _lnLocalStorageInstance = new _LNWebStorage();
const _lnSessionStorageInstance = new _LNWebStorage();

const _lnPackages = {
  'htmlparser2': { Parser: Parser },
  'cheerio': { load: load },
  'dayjs': dayjs,
  'urlencode': { encode: urlencode, decode: urldecode },
  '@libs/novelStatus': { NovelStatus: NovelStatus },
  '@libs/pluginError': {
    PluginError: PluginError,
    createPluginError: createPluginError,
    httpError: httpError,
    checkResponse: checkResponse,
    isChallengeHtml: isChallengeHtml,
    assertNoChallenge: assertNoChallenge,
    isPluginError: isPluginError,
  },
  '@libs/fetch': {
    fetchApi: globalThis.fetchApi,
    fetchText: globalThis.fetchText,
    fetchFile: globalThis.fetchFile,
    fetchProto: globalThis.fetchProto,
    fetchViaWebview: globalThis.fetchViaWebview,
  },
  '@libs/isAbsoluteUrl': { isUrlAbsolute: isUrlAbsolute },
  '@libs/filterInputs': {
    FilterTypes: FilterTypes,
    isPickerValue: isPickerValue,
    isCheckboxValue: isCheckboxValue,
    isSwitchValue: isSwitchValue,
    isTextValue: isTextValue,
    isXCheckboxValue: isXCheckboxValue,
  },
  '@libs/defaultCover': { defaultCover: _lnDefaultCover },
  '@libs/aes': { gcm: gcm },
  '@libs/utils': { utf8ToBytes: utf8ToBytes, bytesToUtf8: bytesToUtf8 },
  '@libs/storage': {
    storage: _lnStorageInstance,
    localStorage: _lnLocalStorageInstance,
    sessionStorage: _lnSessionStorageInstance,
  },
};

const _lnRequire = (pkg) => _lnPackages[pkg] || {};
globalThis.require = _lnRequire;
''', 'ln_packages');

    final rawCodeJson = jsonEncode(source.sourceCode ?? '');
    evalJsOrThrow(runtime, '''
const _lnInitPlugin = (rawCode) => {
  const mod = { exports: {} };
  const fn = new Function('require', 'module', 'exports', rawCode + '\\nreturn (exports && exports.default) ? exports.default : ((module && module.exports && module.exports.default) ? module.exports.default : (module ? module.exports : null));');
  const plugin = fn(_lnRequire, mod, mod.exports);
  if (plugin) {
    if (!plugin.imageRequestInit) {
      plugin.imageRequestInit = { headers: { 'User-Agent': _lnDefaultUserAgent } };
    } else {
      if (!plugin.imageRequestInit.headers) {
        plugin.imageRequestInit.headers = {};
      }
      const hasUa = Object.keys(plugin.imageRequestInit.headers).some(
        h => h.toLowerCase() === 'user-agent'
      );
      if (!hasUa) {
        plugin.imageRequestInit.headers['User-Agent'] = _lnDefaultUserAgent;
      }
    }
  }
  return plugin;
};
var extension = _lnInitPlugin($rawCodeJson);
if (!extension) {
  throw new Error('LNReader plugin did not export a default plugin instance');
}
globalThis.extension = extension;
async function jsonStringify(fn) {
  return JSON.stringify(await fn());
}
''', 'plugin_init');

    _isInitialized = true;
  }

  @override
  void dispose() {
    if (!_isInitialized) return;
    _jsCheerio.dispose();
    runtime.dispose();
    _isInitialized = false;
  }

  @override
  Map<String, String> getHeaders() {
    _init();
    try {
      final res = runtime.evaluate(
        'JSON.stringify((extension && extension.imageRequestInit && extension.imageRequestInit.headers) ? extension.imageRequestInit.headers : {})',
      );
      final decoded = jsonDecode(res.stringResult);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        );
      }
    } catch (_) {}
    return {'User-Agent': JsHttpClient.defaultUserAgent};
  }

  @override
  bool get supportsLatest => true;

  @override
  String get sourceBaseUrl {
    _init();
    try {
      final res = runtime.evaluate(
        '(extension && extension.site) ? String(extension.site) : ""',
      );
      final site = res.stringResult.trim();
      if (site.isNotEmpty) return site;
    } catch (_) {}
    return source.baseUrl ?? '';
  }

  String _resolveCoverUrl(String? cover) {
    if (cover == null || cover.trim().isEmpty) return '';
    final trimmed = cover.trim();
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (trimmed.contains('://')) return trimmed;
    final site = sourceBaseUrl;
    if (site.isEmpty) return trimmed;
    final normalizedSite = site.endsWith('/')
        ? site.substring(0, site.length - 1)
        : site;
    final normalizedPath = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    return '$normalizedSite$normalizedPath';
  }

  List<MManga> _mapNovelItems(List<dynamic> rawList) {
    return rawList
        .whereType<Map>()
        .map((e) => NovelItem.fromJson(Map<String, dynamic>.from(e)))
        .map(
          (e) => MManga(
            name: e.name,
            imageUrl: _resolveCoverUrl(e.cover),
            link: e.path,
            chapters: [],
          ),
        )
        .toList();
  }

  @override
  Future<MPages> getPopular(int page) async {
    final List rawList = await _extensionCallAsync(
      'popularNovels($page, {showLatestNovels: false, filters: extension ? extension.filters : undefined})',
      [],
    );
    final items = _mapNovelItems(rawList);
    return MPages(list: items, hasNextPage: items.isNotEmpty);
  }

  @override
  Future<MPages> getLatestUpdates(int page) async {
    final List rawList = await _extensionCallAsync(
      'popularNovels($page, {showLatestNovels: true, filters: extension ? extension.filters : undefined})',
      [],
    );
    final items = _mapNovelItems(rawList);
    return MPages(list: items, hasNextPage: items.isNotEmpty);
  }

  @override
  Future<MPages> search(String query, int page, List<dynamic> filters) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isNotEmpty) {
      final List rawList = await _extensionCallAsync(
        'searchNovels(${jsonEncode(trimmedQuery)}, $page)',
        [],
      );
      final items = _mapNovelItems(rawList);
      return MPages(list: items, hasNextPage: items.isNotEmpty);
    }

    final filterPayload = _convertFiltersToLnReader(filters);
    final filtersExpr = filterPayload.isEmpty
        ? '(extension ? extension.filters : undefined)'
        : jsonEncode(filterPayload);
    final List rawList = await _extensionCallAsync(
      'popularNovels($page, {showLatestNovels: false, filters: $filtersExpr})',
      [],
    );
    final items = _mapNovelItems(rawList);
    return MPages(list: items, hasNextPage: items.isNotEmpty);
  }

  Map<String, dynamic> _convertFiltersToLnReader(List<dynamic> filters) {
    final out = <String, dynamic>{};
    for (final f in filters) {
      if (f is TextFilter && f.type != null && f.type!.isNotEmpty) {
        out[f.type!] = {'type': 'Text', 'value': f.state};
      } else if (f is SelectFilter && f.type != null && f.type!.isNotEmpty) {
        final idx = f.state;
        final val = (idx >= 0 && idx < f.values.length)
            ? (f.values[idx] is SelectFilterOption
                  ? (f.values[idx] as SelectFilterOption).value
                  : '')
            : '';
        out[f.type!] = {'type': 'Picker', 'value': val};
      } else if (f is CheckBoxFilter && f.type != null && f.type!.isNotEmpty) {
        out[f.type!] = {'type': 'Switch', 'value': f.state};
      } else if (f is GroupFilter && f.type != null && f.type!.isNotEmpty) {
        final firstState = f.state;
        final hasTriState = firstState.any((el) => el is TriStateFilter);
        if (hasTriState) {
          final include = <String>[];
          final exclude = <String>[];
          for (final item in firstState) {
            if (item is TriStateFilter) {
              if (item.state == 1) include.add(item.value);
              if (item.state == 2) exclude.add(item.value);
            }
          }
          out[f.type!] = {
            'type': 'XCheckbox',
            'value': {'include': include, 'exclude': exclude},
          };
        } else {
          final selected = <String>[];
          for (final item in firstState) {
            if (item is CheckBoxFilter && item.state) {
              selected.add(item.value);
            }
          }
          out[f.type!] = {'type': 'Checkbox', 'value': selected};
        }
      }
    }
    return out;
  }

  @override
  Future<MManga> getDetail(String url) async {
    final rawDetail = await _extensionCallAsync(
      'parseNovel(${jsonEncode(url)})',
      <String, dynamic>{},
    );
    final detailMap = Map<String, dynamic>.from(rawDetail);
    if (detailMap['genres'] is List) {
      detailMap['genres'] = (detailMap['genres'] as List)
          .map((g) => g.toString())
          .join(', ');
    }
    final item = SourceNovel.fromJson(detailMap);
    List<ChapterItem> chapters = item.chapters ?? [];

    if ((chapters.isEmpty ||
            (item.totalPages != null && item.totalPages! > 1)) &&
        _hasPluginMethod('parsePage')) {
      final paginatedChapters = <ChapterItem>[...chapters];
      int pageNum = paginatedChapters.isEmpty ? 1 : 2;
      final maxPages = item.totalPages ?? 50;
      while (pageNum <= maxPages) {
        try {
          final raw = await _extensionCallAsync<dynamic>(
            'parsePage(${jsonEncode(item.path)}, ${jsonEncode(pageNum.toString())})',
            null,
          );
          if (raw == null || raw is! Map) break;
          final sourcePage = SourcePage.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (sourcePage.chapters.isEmpty) break;
          paginatedChapters.addAll(sourcePage.chapters);
          if (item.totalPages == null &&
              (sourcePage.chapters.length < 5 || pageNum >= 50)) {
            break;
          }
          pageNum++;
        } catch (_) {
          break;
        }
      }
      if (paginatedChapters.isNotEmpty) {
        chapters = paginatedChapters;
      }
    }

    final chaps = chapters
        .map(
          (e) => MChapter(
            name: e.name,
            url: e.path,
            scanlator: e.scanlator,
            dateUpload: e.releaseTime != null
                ? DateTime.tryParse(
                        e.releaseTime!,
                      )?.millisecondsSinceEpoch.toString() ??
                      int.tryParse(e.releaseTime!)?.toString() ??
                      DateTime.now().millisecondsSinceEpoch.toString()
                : DateTime.now().millisecondsSinceEpoch.toString(),
          ),
        )
        .toList();

    return MManga(
      name: item.name,
      imageUrl: _resolveCoverUrl(item.cover),
      link: item.path,
      artist: item.artist,
      author: item.author,
      description: item.summary,
      status: switch (item.status?.toLowerCase()) {
        'ongoing' => Status.ongoing,
        'completed' || 'publishing finished' => Status.completed,
        'on hiatus' => Status.onHiatus,
        'cancelled' => Status.canceled,
        _ => Status.unknown,
      },
      genre: item.genres
          ?.split(',')
          .map((g) => g.trim())
          .where((g) => g.isNotEmpty)
          .toList(),
      chapters: chaps.reversed.toList(),
    );
  }

  bool _hasPluginMethod(String method) {
    _init();
    try {
      final res = runtime.evaluate(
        'typeof (extension && extension.$method) === "function"',
      );
      return res.stringResult == 'true';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<PageUrl>> getPageList(String url) async => [];

  @override
  Future<List<Video>> getVideoList(String url) async => [];

  @override
  Future<String> getHtmlContent(String name, String url) async {
    _init();
    final res = await runtime.handlePromise(
      await runtime.evaluateAsync(
        'jsonStringify(() => extension.parseChapter(${jsonEncode(url)}))',
      ),
    );
    if (res.isError) {
      throw Exception(res.stringResult);
    }
    final decoded = jsonDecode(res.stringResult);
    return decoded?.toString() ?? '';
  }

  @override
  Future<String> cleanHtmlContent(String html) async => html;

  @override
  FilterList getFilterList() {
    _init();
    final List<dynamic> out = [];
    try {
      final raw = _extensionCall<dynamic>('filters', null);
      if (raw is! Map) return FilterList(out);
      raw.forEach((key, val) {
        if (val is! Map) return;
        final filterKey = key.toString();
        final type = val['type']?.toString() ?? '';
        final label = val['label']?.toString() ?? filterKey;
        final value = val['value'];
        final rawOpts = val['options'] is List ? (val['options'] as List) : [];

        switch (type) {
          case 'Text':
            out.add(
              TextFilter(
                filterKey,
                label,
                'TextFilter',
                state: value?.toString() ?? '',
              ),
            );
            break;
          case 'Picker':
            final options = rawOpts
                .whereType<Map>()
                .map(
                  (o) => SelectFilterOption(
                    o['label']?.toString() ?? '',
                    o['value']?.toString() ?? '',
                    'SelectOption',
                  ),
                )
                .toList();
            final idx = options.indexWhere(
              (o) => o.value == (value?.toString() ?? ''),
            );
            out.add(
              SelectFilter(
                filterKey,
                label,
                idx >= 0 ? idx : 0,
                options,
                'SelectFilter',
              ),
            );
            break;
          case 'Switch':
            out.add(
              CheckBoxFilter(
                filterKey,
                label,
                filterKey,
                'CheckBox',
                state: value == true,
              ),
            );
            break;
          case 'Checkbox':
            final selected = value is List
                ? value.map((e) => e.toString()).toSet()
                : <String>{};
            final children = rawOpts
                .whereType<Map>()
                .map(
                  (o) => CheckBoxFilter(
                    filterKey,
                    o['label']?.toString() ?? '',
                    o['value']?.toString() ?? '',
                    'CheckBox',
                    state: selected.contains(o['value']?.toString() ?? ''),
                  ),
                )
                .toList();
            out.add(GroupFilter(filterKey, label, children, 'GroupFilter'));
            break;
          case 'XCheckbox':
            final mapVal = value is Map ? value : const {};
            final inc = mapVal['include'] is List
                ? (mapVal['include'] as List).map((e) => e.toString()).toSet()
                : <String>{};
            final exc = mapVal['exclude'] is List
                ? (mapVal['exclude'] as List).map((e) => e.toString()).toSet()
                : <String>{};
            final children = rawOpts.whereType<Map>().map((o) {
              final optVal = o['value']?.toString() ?? '';
              final st = inc.contains(optVal)
                  ? 1
                  : (exc.contains(optVal) ? 2 : 0);
              return TriStateFilter(
                filterKey,
                o['label']?.toString() ?? '',
                optVal,
                'TriState',
                state: st,
              );
            }).toList();
            out.add(GroupFilter(filterKey, label, children, 'GroupFilter'));
            break;
        }
      });
    } catch (_) {}
    return FilterList(out);
  }

  @override
  List<SourcePreference> getSourcePreferences() {
    _init();
    try {
      final res = runtime.evaluate(
        'JSON.stringify(extension ? extension.pluginSettings : null)',
      );
      final decoded = jsonDecode(res.stringResult);
      if (decoded == null) return [];

      final list = <SourcePreference>[];

      if (decoded is Map<String, dynamic>) {
        decoded.forEach((key, val) {
          if (val is! Map) return;
          final pref = _mapPluginSettingToSourcePreference(
            key,
            Map<String, dynamic>.from(val),
          );
          if (pref != null) list.add(pref);
        });
      } else if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final key = item['key']?.toString();
            if (key != null &&
                (item['switchPreferenceCompat'] != null ||
                    item['checkBoxPreference'] != null ||
                    item['listPreference'] != null ||
                    item['multiSelectListPreference'] != null ||
                    item['editTextPreference'] != null)) {
              list.add(
                SourcePreference.fromJson(Map<String, dynamic>.from(item))
                  ..sourceId = source.id,
              );
            } else if (key != null) {
              final pref = _mapPluginSettingToSourcePreference(
                key,
                Map<String, dynamic>.from(item),
              );
              if (pref != null) list.add(pref);
            }
          }
        }
      }

      return list;
    } catch (_) {
      return [];
    }
  }

  SourcePreference? _mapPluginSettingToSourcePreference(
    String key,
    Map<String, dynamic> setting,
  ) {
    final label = setting['label']?.toString() ?? key;
    final type = setting['type']?.toString();
    final defaultValue = setting['value'];
    final savedValue = userPrefs[key];

    if (type == 'Switch' || (type == null && defaultValue is bool)) {
      final currentVal = (savedValue is bool)
          ? savedValue
          : (defaultValue is bool ? defaultValue : false);
      return SourcePreference(
        key: key,
        sourceId: source.id,
        switchPreferenceCompat: SwitchPreferenceCompat(
          title: label,
          summary: '',
          value: currentVal,
        ),
      );
    }

    if (type == 'Select') {
      final rawOptions = setting['options'];
      final options = rawOptions is List ? rawOptions : [];
      final entries = <String>[];
      final entryValues = <String>[];
      for (final opt in options) {
        if (opt is Map) {
          entries.add(opt['label']?.toString() ?? '');
          entryValues.add(opt['value']?.toString() ?? '');
        }
      }
      final curVal = savedValue?.toString() ?? (defaultValue?.toString() ?? '');
      final idx = entryValues.indexOf(curVal);
      return SourcePreference(
        key: key,
        sourceId: source.id,
        listPreference: ListPreference(
          title: label,
          summary: '',
          entries: entries,
          entryValues: entryValues,
          valueIndex: idx >= 0 && idx < entries.length ? idx : 0,
        ),
      );
    }

    if (type == 'CheckboxGroup') {
      final rawOptions = setting['options'];
      final options = rawOptions is List ? rawOptions : [];
      final entries = <String>[];
      final entryValues = <String>[];
      for (final opt in options) {
        if (opt is Map) {
          entries.add(opt['label']?.toString() ?? '');
          entryValues.add(opt['value']?.toString() ?? '');
        }
      }
      final curVals = (savedValue is List)
          ? savedValue.map((e) => e.toString()).toList()
          : (defaultValue is List
                ? defaultValue.map((e) => e.toString()).toList()
                : <String>[]);
      return SourcePreference(
        key: key,
        sourceId: source.id,
        multiSelectListPreference: MultiSelectListPreference(
          title: label,
          summary: '',
          entries: entries,
          entryValues: entryValues,
          values: curVals,
        ),
      );
    }

    final curVal = savedValue?.toString() ?? (defaultValue?.toString() ?? '');
    return SourcePreference(
      key: key,
      sourceId: source.id,
      editTextPreference: EditTextPreference(
        title: label,
        summary: '',
        value: curVal,
        dialogTitle: label,
      ),
    );
  }

  T _extensionCall<T>(String call, T def) {
    _init();
    try {
      final res = runtime.evaluate(
        'JSON.stringify(extension ? extension.$call : null)',
      );
      final decoded = jsonDecode(res.stringResult);
      if (decoded == null) return def;
      return decoded as T;
    } catch (_) {
      return def;
    }
  }

  Future<T> _extensionCallAsync<T>(String call, T def) async {
    _init();
    final promised = await runtime.handlePromise(
      await runtime.evaluateAsync('jsonStringify(() => extension.$call)'),
    );
    if (promised.isError) {
      throw Exception(promised.stringResult);
    }
    final raw = promised.stringResult.trim();
    if (raw.isEmpty || raw == 'undefined' || raw == 'null') {
      return def;
    }
    final decoded = jsonDecode(raw);
    if (decoded == null) return def;
    return decoded as T;
  }
}
