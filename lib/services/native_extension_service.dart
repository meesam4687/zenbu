import 'package:flutter/services.dart';
import 'package:zenbu/services/mangayomi/eval/interface.dart';
import 'package:zenbu/services/mangayomi/eval/model/filter.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_manga.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_pages.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_source.dart';
import 'package:zenbu/services/mangayomi/eval/model/m_video.dart';
import 'package:zenbu/services/mangayomi/eval/model/source_preference.dart';

class NativeExtensionService implements ExtensionService {
  static const MethodChannel _channel = MethodChannel('zenbu/extensions');

  @override
  late Source source;

  final String pkgName;
  final String ecosystem;
  final String? sourceId;
  final Map<String, dynamic> userPrefs;

  String _baseUrl = '';
  bool _supportsLatest = true;
  Map<String, String> _headers = const {};
  int? _lastStatusCode;
  String? _lastRequestUrl;

  NativeExtensionService(
    this.source, {
    required this.pkgName,
    required this.ecosystem,
    this.sourceId,
    this.userPrefs = const {},
  }) {
    _baseUrl = source.baseUrl ?? '';
  }

  static Future<Map<String, dynamic>> installApk({
    required String pkgName,
    required String filePath,
  }) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('installApk', {
      'pkgName': pkgName,
      'filePath': filePath,
    });
    return Map<String, dynamic>.from(res ?? const {});
  }

  static Future<void> uninstallApk(String pkgName) async {
    if (pkgName.isEmpty) return;
    await _channel.invokeMethod('uninstallApk', {'pkgName': pkgName});
  }

  Map<String, dynamic> _baseArgs([Map<String, dynamic>? extra]) => {
    'pkgName': pkgName,
    'ecosystem': ecosystem,
    'sourceId': sourceId ?? '',
    'prefs': userPrefs,
    ...?extra,
  };

  Future<void> warmUp() async {
    final meta = await _channel.invokeMapMethod<String, dynamic>(
      'getMeta',
      _baseArgs(),
    );
    if (meta != null) {
      final b = meta['baseUrl']?.toString();
      if (b != null && b.isNotEmpty) _baseUrl = b;
      _supportsLatest = meta['supportsLatest'] as bool? ?? true;
      final hdrs = meta['headers'];
      if (hdrs is Map) {
        _headers = hdrs.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    }
  }

  @override
  int? get lastStatusCode => _lastStatusCode;

  @override
  String? get lastRequestUrl => _lastRequestUrl;

  @override
  String get sourceBaseUrl => _baseUrl;

  @override
  bool get supportsLatest => _supportsLatest;

  @override
  Map<String, String> getHeaders() => _headers;

  @override
  Future<MPages> getPopular(int page) async {
    _lastRequestUrl = _baseUrl;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getPopular',
        _baseArgs({'page': page}),
      );
      _lastStatusCode = 200;
      return _parseMPages(res);
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  @override
  Future<MPages> getLatestUpdates(int page) async {
    _lastRequestUrl = _baseUrl;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getLatestUpdates',
        _baseArgs({'page': page}),
      );
      _lastStatusCode = 200;
      return _parseMPages(res);
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  @override
  Future<MPages> search(String query, int page, List<dynamic> filters) async {
    _lastRequestUrl = _baseUrl;
    final rawFilters = filters
        .map((f) {
          if (f is Map) return Map<String, dynamic>.from(f);
          try {
            return (f as dynamic).toJson() as Map<String, dynamic>;
          } catch (_) {
            return null;
          }
        })
        .whereType<Map<String, dynamic>>()
        .toList();

    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'search',
        _baseArgs({'query': query, 'page': page, 'filters': rawFilters}),
      );
      _lastStatusCode = 200;
      return _parseMPages(res);
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  @override
  Future<MManga> getDetail(String url) async {
    _lastRequestUrl = url;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getDetail',
        _baseArgs({'url': url}),
      );
      _lastStatusCode = 200;
      return MManga.fromJson(_deepConvertMap(res ?? const {}));
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  @override
  Future<List<PageUrl>> getPageList(String url) async {
    _lastRequestUrl = url;
    try {
      final res = await _channel.invokeListMethod<dynamic>(
        'getPageList',
        _baseArgs({'url': url}),
      );
      _lastStatusCode = 200;
      return (res ?? const []).map((item) {
        final map = _deepConvertMap(item as Map);
        final hdrs = map['headers'] is Map
            ? (map['headers'] as Map).map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              )
            : null;
        return PageUrl(map['url']?.toString() ?? '', headers: hdrs);
      }).toList();
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  @override
  Future<List<Video>> getVideoList(String url) async {
    _lastRequestUrl = url;
    try {
      final res = await _channel.invokeListMethod<dynamic>(
        'getVideoList',
        _baseArgs({'url': url}),
      );
      _lastStatusCode = 200;
      return (res ?? const [])
          .map((item) => Video.fromJson(_deepConvertMap(item as Map)))
          .toList();
    } on PlatformException catch (e) {
      _captureStatusCode(e);
      rethrow;
    }
  }

  void _captureStatusCode(PlatformException e) {
    final msg = '${e.message ?? ''} ${e.details ?? ''}';
    final match = RegExp(r'HTTP error (\d{3})').firstMatch(msg);
    if (match != null) {
      _lastStatusCode = int.tryParse(match.group(1)!);
    }
  }

  @override
  Future<String> getHtmlContent(String name, String url) async => '';

  @override
  Future<String> cleanHtmlContent(String html) async => html;

  @override
  FilterList getFilterList() => FilterList([]);

  Future<FilterList> getFilterListAsync() async {
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'getFilterList',
      _baseArgs(),
    );
    return FilterList.fromJson(_deepConvertMap(res ?? const {'filters': []}));
  }

  @override
  List<SourcePreference> getSourcePreferences() => [];

  Future<List<SourcePreference>> getSourcePreferencesAsync() async {
    final res = await _channel.invokeListMethod<dynamic>(
      'getSourcePreferences',
      _baseArgs(),
    );
    return (res ?? const [])
        .whereType<Map>()
        .map((e) => SourcePreference.fromJson(_deepConvertMap(e)))
        .toList();
  }

  @override
  void dispose() {}

  MPages _parseMPages(Map<String, dynamic>? raw) {
    final converted = _deepConvertMap(
      raw ?? const {'list': [], 'hasNextPage': false},
    );
    return MPages.fromJson(converted);
  }

  Map<String, dynamic> _deepConvertMap(Map<dynamic, dynamic> raw) {
    final result = <String, dynamic>{};
    raw.forEach((key, value) {
      result[key.toString()] = _deepConvertValue(value);
    });
    return result;
  }

  dynamic _deepConvertValue(dynamic value) {
    if (value is Map) return _deepConvertMap(value);
    if (value is List) return value.map(_deepConvertValue).toList();
    return value;
  }
}
