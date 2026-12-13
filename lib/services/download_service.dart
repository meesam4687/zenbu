import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:convert/convert.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';
import 'package:zenbu/services/mangayomi/eval/interface.dart';
import 'package:zenbu/services/progress_service.dart';

class DownloadItem {
  final String url;
  final String name;
  final String localPath;

  DownloadItem({
    required this.url,
    required this.name,
    required this.localPath,
  });

  Map<String, dynamic> toJson() => {
    'url': url,
    'name': name,
    'localPath': localPath,
  };

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    return DownloadItem(
      url: json['url'] ?? '',
      name: json['name'] ?? '',
      localPath: json['localPath'] ?? '',
    );
  }
}

class DownloadedMedia {
  final int mediaId;
  final int? malId;
  final String mediaTitle;
  final String coverImage;
  final int itemType;
  final bool isManga;
  final List<DownloadItem> items;

  bool get isNovel => itemType == 2;
  bool get isAnime => itemType == 1;

  DownloadedMedia({
    required this.mediaId,
    this.malId,
    required this.mediaTitle,
    required this.coverImage,
    int? itemType,
    bool? isManga,
    required this.items,
  }) : itemType = itemType ?? (isManga == true ? 0 : 1),
       isManga = isManga ?? ((itemType ?? (isManga == true ? 0 : 1)) == 0);

  Map<String, dynamic> toJson() => {
    'mediaId': mediaId,
    'malId': malId,
    'mediaTitle': mediaTitle,
    'coverImage': coverImage,
    'itemType': itemType,
    'isManga': isManga,
    'items': items.map((e) => e.toJson()).toList(),
  };

  factory DownloadedMedia.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List? ?? [];
    final parsedItemType = json['itemType'] is int
        ? json['itemType'] as int
        : (json['isManga'] == true ? 0 : (json['isManga'] == false ? 1 : 0));
    return DownloadedMedia(
      mediaId: json['mediaId'] ?? 0,
      malId: json['malId'] as int?,
      mediaTitle: json['mediaTitle'] ?? '',
      coverImage: json['coverImage'] ?? '',
      itemType: parsedItemType,
      isManga: parsedItemType == 0,
      items: rawItems
          .map((e) => DownloadItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class _ByteRecord {
  final DateTime time;
  final int bytes;
  _ByteRecord(this.time, this.bytes);
}

class DownloadService extends ChangeNotifier {
  static final DownloadService _instance = DownloadService._internal();
  factory DownloadService() => _instance;
  DownloadService._internal() {
    _loadRegistries();
  }

  static const MethodChannel _channel = MethodChannel('zenbu/pip');

  void _updateNotificationProgress(String url, String title, double progress) {
    try {
      final id = url.hashCode;
      final percent = (progress * 100).toInt();
      _channel.invokeMethod('showDownloadingNotification', {
        'id': id,
        'title': title,
        'progress': percent,
      });
    } catch (_) {}
  }

  void _dismissNotification(String url) {
    try {
      final id = url.hashCode;
      _channel.invokeMethod('dismissDownloadingNotification', {'id': id});
    } catch (_) {}
  }

  static const Duration _downloadTimeout = Duration(seconds: 90);

  static bool _isHtmlOrJsonPayload(
    List<int> bytes, [
    Map<String, String>? headers,
  ]) {
    if (bytes.isEmpty) return false;

    if (bytes.isNotEmpty && bytes[0] == 0x47) {
      return false;
    }

    if (bytes.length >= 8) {
      if (bytes[0] == 0x1A &&
          bytes[1] == 0x45 &&
          bytes[2] == 0xDF &&
          bytes[3] == 0xA3) {
        return false;
      }
      final brand = utf8.decode(bytes.sublist(4, 8), allowMalformed: true);
      if (brand == 'ftyp' ||
          brand == 'moov' ||
          brand == 'styp' ||
          brand == 'wide' ||
          brand == 'mdat') {
        return false;
      }
    }

    if (bytes.length >= 376) {
      final searchLimit = bytes.length < 2048 ? bytes.length - 376 : 2048 - 376;
      for (int i = 0; i <= searchLimit; i++) {
        if (bytes[i] == 0x47 && bytes[i + 188] == 0x47) {
          return false;
        }
      }
    }

    final checkLength = bytes.length < 1024 ? bytes.length : 1024;
    final snippet = utf8
        .decode(bytes.sublist(0, checkLength), allowMalformed: true)
        .trimLeft()
        .toLowerCase();

    if (snippet.startsWith('<html>') ||
        snippet.startsWith('<!doctype html') ||
        snippet.startsWith('<head') ||
        snippet.startsWith('<script') ||
        snippet.startsWith('{"error"') ||
        snippet.startsWith('{"message"') ||
        snippet.startsWith('{"success":false') ||
        snippet.contains('<html>') ||
        snippet.contains('<!doctype html>') ||
        snippet.contains('<title>error') ||
        snippet.contains('<title>403 forbidden') ||
        snippet.contains('<title>404 not found') ||
        snippet.contains('<title>just a moment')) {
      return true;
    }

    if (headers != null) {
      final contentType = headers.entries
          .firstWhere(
            (e) => e.key.toLowerCase() == 'content-type',
            orElse: () => const MapEntry('', ''),
          )
          .value
          .toLowerCase();
      if ((contentType.contains('text/html') ||
              contentType.contains('application/json')) &&
          (snippet.startsWith('{') || snippet.startsWith('<'))) {
        return true;
      }
    }

    return false;
  }

  static Uint8List stripFakeHeaders(Uint8List data, {bool allowTsScan = true}) {
    if (data.length < 188) return data;
    if (data[0] == 0x47) return data;

    if (data.length >= 8) {
      if (data[0] == 0x1A &&
          data[1] == 0x45 &&
          data[2] == 0xDF &&
          data[3] == 0xA3) {
        return data;
      }
      final brand = utf8.decode(data.sublist(4, 8), allowMalformed: true);
      if (brand == 'ftyp' ||
          brand == 'moov' ||
          brand == 'styp' ||
          brand == 'moof' ||
          brand == 'sidx' ||
          brand == 'emsg' ||
          brand == 'mdat' ||
          brand == 'free' ||
          brand == 'wide') {
        return data;
      }
    }

    if (!allowTsScan) return data;

    for (int i = 0; i <= data.length - 376; i++) {
      if (data[i] == 0x47 && data[i + 188] == 0x47) {
        return data.sublist(i);
      }
    }

    return data;
  }

  static Future<bool> _validateVideoFile(File file) async {
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length < 50 * 1024) return false;

    try {
      final handle = await file.open(mode: FileMode.read);
      final headerBytes = await handle.read(512);
      await handle.close();

      if (headerBytes.isEmpty) return false;
      if (_isHtmlOrJsonPayload(headerBytes)) return false;

      final snippetStr = utf8.decode(headerBytes, allowMalformed: true);
      final isMp4 =
          snippetStr.contains('ftyp') ||
          snippetStr.contains('moov') ||
          snippetStr.contains('mdat') ||
          snippetStr.contains('wide') ||
          snippetStr.contains('free') ||
          snippetStr.contains('skip');

      final isMkvOrWebm =
          headerBytes.length >= 4 &&
          headerBytes[0] == 0x1A &&
          headerBytes[1] == 0x45 &&
          headerBytes[2] == 0xDF &&
          headerBytes[3] == 0xA3;

      final isTs = headerBytes.isNotEmpty && headerBytes[0] == 0x47;

      if (isMp4 || isMkvOrWebm || isTs) {
        return true;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  final Map<String, double> _activeDownloads = {};
  final Map<String, StreamSubscription> _activeSubscriptions = {};
  final Map<String, Completer<void>> _activeCompleters = {};
  final Map<String, http.Client> _activeClients = {};

  final Map<String, int> _downloadedBytes = {};
  final Map<String, List<_ByteRecord>> _speedHistories = {};
  final Map<String, String> _downloadSpeeds = {};
  Timer? _speedTimer;

  final Map<String, bool> _activeTypes = {};
  final Map<String, String> _activeNames = {};
  final Map<String, String> _activeMediaTitles = {};

  final Set<String> _manuallyCancelled = {};
  final Set<String> _pausedDownloads = {};

  final Map<String, int> _activeMediaIds = {};
  final Map<String, int?> _activeMalIds = {};
  final Map<String, String> _activeCoverImages = {};
  final Map<String, String> _activeRootPaths = {};
  final Map<String, String> _activeVideoStreamUrls = {};
  final Map<String, Map<String, String>> _activeHeaders = {};
  final Map<String, List<dynamic>> _activeSubtitles = {};
  final Map<String, List<dynamic>> _activeAudios = {};
  final Map<String, List<dynamic>> _activePages = {};

  bool isPaused(String url) => _pausedDownloads.contains(url);

  List<DownloadedMedia> _animeRegistry = [];
  List<DownloadedMedia> _mangaRegistry = [];
  List<DownloadedMedia> _novelRegistry = [];

  Map<String, double> get activeDownloads => _activeDownloads;
  Map<String, bool> get activeTypes => _activeTypes;
  Map<String, String> get activeNames => _activeNames;
  Map<String, String> get activeMediaTitles => _activeMediaTitles;
  List<DownloadedMedia> get animeRegistry => _animeRegistry;
  List<DownloadedMedia> get mangaRegistry => _mangaRegistry;
  List<DownloadedMedia> get novelRegistry => _novelRegistry;

  double? getDownloadProgress(String url) => _activeDownloads[url];
  bool isDownloading(String url) => _activeDownloads.containsKey(url);
  bool wasManuallyCancelled(String url) => _manuallyCancelled.contains(url);
  void clearManualCancel(String url) => _manuallyCancelled.remove(url);
  String getDownloadSpeed(String url) => _downloadSpeeds[url] ?? '0 KB/s';

  void _startSpeedTimer() {
    if (_speedTimer != null) return;
    _speedTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_activeDownloads.isEmpty) {
        timer.cancel();
        _speedTimer = null;
        _downloadSpeeds.clear();
        _downloadedBytes.clear();
        _speedHistories.clear();
        notifyListeners();
        return;
      }
      for (final url in _activeDownloads.keys) {
        if (_pausedDownloads.contains(url)) {
          _downloadSpeeds[url] = 'Paused';
          continue;
        }
        final currentBytes = _downloadedBytes[url] ?? 0;
        final now = DateTime.now();

        final history = _speedHistories.putIfAbsent(url, () => []);
        history.add(_ByteRecord(now, currentBytes));

        if (history.length > 6) {
          history.removeAt(0);
        }

        double bytesPerSec = 0.0;
        if (history.length > 1) {
          final first = history.first;
          final last = history.last;
          final elapsedSeconds =
              last.time.difference(first.time).inMilliseconds / 1000.0;
          if (elapsedSeconds > 0.1) {
            bytesPerSec = (last.bytes - first.bytes) / elapsedSeconds;
          }
        }

        if (bytesPerSec <= 10.0) {
          _downloadSpeeds[url] = '0 KB/s';
        } else if (bytesPerSec < 1024 * 1024) {
          _downloadSpeeds[url] =
              '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
        } else {
          _downloadSpeeds[url] =
              '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
        }
      }
      notifyListeners();
    });
  }

  void setDownloadingInitialState(
    String url,
    bool isManga,
    String name,
    String mediaTitle,
  ) {
    _activeDownloads[url] = 0.0;
    _activeTypes[url] = isManga;
    _activeNames[url] = name;
    _activeMediaTitles[url] = mediaTitle;
    _downloadedBytes[url] = 0;
    _speedHistories[url] = [_ByteRecord(DateTime.now(), 0)];
    _downloadSpeeds[url] = '0 KB/s';
    _startSpeedTimer();
    _updateNotificationProgress(url, '$mediaTitle - $name', 0.0);
    notifyListeners();
  }

  Future<void> _saveRegistryState() async {
    final prefs = await SharedPreferences.getInstance();
    final Map<String, dynamic> stateMap = {};
    for (final url in _activeDownloads.keys) {
      final isManga = _activeTypes[url] ?? false;
      stateMap[url] = {
        'url': url,
        'isManga': isManga,
        'progress': _activeDownloads[url],
        'isPaused': _pausedDownloads.contains(url),
        'name': _activeNames[url],
        'mediaTitle': _activeMediaTitles[url],
        'mediaId': _activeMediaIds[url],
        'malId': _activeMalIds[url],
        'coverImage': _activeCoverImages[url],
        'rootPath': _activeRootPaths[url],
        'videoStreamUrl': _activeVideoStreamUrls[url],
        'headers': _activeHeaders[url],
        'subtitles': _activeSubtitles[url],
        'audios': _activeAudios[url],
        'pages': _activePages[url],
      };
    }
    await prefs.setString('active_downloads_state_v1', json.encode(stateMap));
  }

  void saveDownloadMetadata({
    required String url,
    required bool isManga,
    required String name,
    required String mediaTitle,
    required int mediaId,
    int? malId,
    required String coverImage,
    required String rootPath,
    String? videoStreamUrl,
    Map<String, String>? headers,
    List<dynamic>? subtitles,
    List<dynamic>? audios,
    List<dynamic>? pages,
  }) {
    _activeDownloads[url] = 0.0;
    _activeTypes[url] = isManga;
    _activeNames[url] = name;
    _activeMediaTitles[url] = mediaTitle;
    _activeMediaIds[url] = mediaId;
    _activeMalIds[url] = malId;
    _activeCoverImages[url] = coverImage;
    _activeRootPaths[url] = rootPath;
    if (videoStreamUrl != null) _activeVideoStreamUrls[url] = videoStreamUrl;
    if (headers != null) _activeHeaders[url] = headers;
    if (subtitles != null) {
      _activeSubtitles[url] = subtitles
          .map((e) => {'file': e.file, 'label': e.label})
          .toList();
    }
    if (audios != null) {
      _activeAudios[url] = audios
          .map((e) => {'file': e.file, 'label': e.label})
          .toList();
    }
    if (pages != null) _activePages[url] = pages;
    _saveRegistryState();
    notifyListeners();
  }

  void pauseDownload(String url) {
    if (!_activeDownloads.containsKey(url)) return;
    _pausedDownloads.add(url);
    _downloadSpeeds[url] = 'Paused';

    final isManga = _activeTypes[url] ?? false;
    if (!isManga) {
      final sub = _activeSubscriptions[url];
      if (sub != null) {
        sub.pause();
      }
    }
    _saveRegistryState();
    notifyListeners();
  }

  void resumeDownload(String url) {
    if (!_activeDownloads.containsKey(url)) return;
    _pausedDownloads.remove(url);

    final isManga = _activeTypes[url] ?? false;
    final isAlreadyRunning = isManga
        ? _activeClients.containsKey(url)
        : (_activeClients.containsKey(url) ||
              _activeSubscriptions.containsKey(url));

    if (!isAlreadyRunning) {
      if (isManga) {
        final pagesList =
            _activePages[url]
                ?.map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            [];
        startMangaDownload(
          mediaId: _activeMediaIds[url] ?? 0,
          mediaTitle: _activeMediaTitles[url] ?? '',
          coverImage: _activeCoverImages[url] ?? '',
          chapterUrl: url,
          chapterName: _activeNames[url] ?? '',
          pages: pagesList,
          rootPath: _activeRootPaths[url] ?? '',
        );
      } else {
        final subsList = _activeSubtitles[url]
            ?.map(
              (e) =>
                  ExtSubtitle(file: e['file'] ?? '', label: e['label'] ?? ''),
            )
            .toList();
        final audiosList = _activeAudios[url]
            ?.map(
              (e) => ExtAudio(
                file: e['file']?.toString() ?? '',
                label: e['label']?.toString() ?? 'Audio',
              ),
            )
            .where((a) => a.file.isNotEmpty)
            .toList();
        startAnimeDownload(
          mediaId: _activeMediaIds[url] ?? 0,
          malId: _activeMalIds[url],
          mediaTitle: _activeMediaTitles[url] ?? '',
          coverImage: _activeCoverImages[url] ?? '',
          episodeUrl: url,
          episodeName: _activeNames[url] ?? '',
          videoStreamUrl: _activeVideoStreamUrls[url] ?? '',
          headers: _activeHeaders[url] ?? {},
          rootPath: _activeRootPaths[url] ?? '',
          subtitles: subsList,
          audios: audiosList,
        );
      }
    } else {
      if (!isManga) {
        final sub = _activeSubscriptions[url];
        if (sub != null) {
          sub.resume();
        }
      }
    }
    _saveRegistryState();
    notifyListeners();
  }

  void cancelDownload(dynamic typeOrIsManga, String url) {
    final bool isManga = typeOrIsManga == true || typeOrIsManga == 0;
    _manuallyCancelled.add(url);

    _activeDownloads.remove(url);
    _activeTypes.remove(url);
    _activeNames.remove(url);
    _activeMediaTitles.remove(url);
    _activeMediaIds.remove(url);
    _activeCoverImages.remove(url);
    _activeRootPaths.remove(url);
    _activeVideoStreamUrls.remove(url);
    _activeHeaders.remove(url);
    _activeSubtitles.remove(url);
    _activeAudios.remove(url);
    _activePages.remove(url);
    _pausedDownloads.remove(url);
    _dismissNotification(url);

    final client = _activeClients.remove(url);
    if (client != null) {
      client.close();
    }

    if (!isManga) {
      final sub = _activeSubscriptions[url];
      if (sub != null) {
        sub.cancel();
        _activeSubscriptions.remove(url);
      }

      final completer = _activeCompleters[url];
      if (completer != null && !completer.isCompleted) {
        completer.completeError(Exception('Cancelled by user.'));
        _activeCompleters.remove(url);
      }
    }
    _saveRegistryState();
    notifyListeners();
  }

  bool isDownloaded(dynamic typeOrIsManga, String url) {
    List<DownloadedMedia> registry;
    if (typeOrIsManga is int) {
      registry = typeOrIsManga == 2
          ? _novelRegistry
          : (typeOrIsManga == 0 ? _mangaRegistry : _animeRegistry);
    } else {
      final bool isManga = typeOrIsManga == true;
      registry = isManga ? _mangaRegistry : _animeRegistry;
    }
    for (final media in registry) {
      if (media.items.any((item) => item.url == url)) {
        return true;
      }
    }
    return false;
  }

  String sanitizeFilename(String name) {
    return name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  }

  Future<void> _loadRegistries() async {
    final prefs = await SharedPreferences.getInstance();

    final animeRaw = prefs.getString('download_anime_registry_v2');
    if (animeRaw != null) {
      try {
        final List parsed = json.decode(animeRaw);
        _animeRegistry = parsed
            .map((e) => DownloadedMedia.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {}
    }

    final mangaRaw = prefs.getString('download_manga_registry_v2');
    if (mangaRaw != null) {
      try {
        final List parsed = json.decode(mangaRaw);
        _mangaRegistry = parsed
            .map((e) => DownloadedMedia.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {}
    }

    final novelRaw = prefs.getString('download_novel_registry_v1');
    if (novelRaw != null) {
      try {
        final List parsed = json.decode(novelRaw);
        _novelRegistry = parsed
            .map((e) => DownloadedMedia.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {}
    }

    final stateRaw = prefs.getString('active_downloads_state_v1');
    if (stateRaw != null) {
      try {
        final Map<String, dynamic> stateMap = json.decode(stateRaw);
        stateMap.forEach((url, data) {
          _activeDownloads[url] = data['progress'] ?? 0.0;
          _activeTypes[url] = data['isManga'] ?? false;
          _activeNames[url] = data['name'] ?? '';
          _activeMediaTitles[url] = data['mediaTitle'] ?? '';
          _activeMediaIds[url] = data['mediaId'] ?? 0;
          _activeMalIds[url] = data['malId'];
          _activeCoverImages[url] = data['coverImage'] ?? '';
          _activeRootPaths[url] = data['rootPath'] ?? '';
          if (data['videoStreamUrl'] != null) {
            _activeVideoStreamUrls[url] = data['videoStreamUrl'];
          }
          if (data['headers'] != null) {
            _activeHeaders[url] = Map<String, String>.from(data['headers']);
          }
          if (data['subtitles'] != null) {
            _activeSubtitles[url] = data['subtitles'];
          }
          if (data['audios'] != null) {
            _activeAudios[url] = data['audios'];
          }
          if (data['pages'] != null) {
            _activePages[url] = data['pages'];
          }
        });
      } catch (_) {}
    }
  }

  Future<void> _saveRegistries() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'download_anime_registry_v2',
      json.encode(_animeRegistry.map((e) => e.toJson()).toList()),
    );
    await prefs.setString(
      'download_manga_registry_v2',
      json.encode(_mangaRegistry.map((e) => e.toJson()).toList()),
    );
    await prefs.setString(
      'download_novel_registry_v1',
      json.encode(_novelRegistry.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<String?> getOrPromptLocalDirectory() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString('local_directory_path');
    if (path != null && path.isNotEmpty) {
      return path;
    }
    return null;
  }

  Future<String> getDownloadsDirectory() async {
    final prefs = await SharedPreferences.getInstance();
    final customPath = prefs.getString('downloads_directory_path');
    if (customPath != null && customPath.isNotEmpty) {
      final dir = Directory(customPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return customPath;
    }
    final appDocDir = await getApplicationDocumentsDirectory();
    final defaultPath =
        '${appDocDir.path}${Platform.isWindows ? '\\' : '/'}Zenbu${Platform.isWindows ? '\\' : '/'}downloads';
    final dir = Directory(defaultPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return defaultPath;
  }

  Future<http.StreamedResponse> streamWithRedirects(
    String url,
    Map<String, String> headers, {
    http.Client? client,
  }) async {
    var currentUrl = url;
    var redirectCount = 0;
    const maxRedirects = 5;

    final requestHeaders = Map<String, String>.from(headers);
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      requestHeaders['User-Agent'] =
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'accept')) {
      requestHeaders['Accept'] = '*/*';
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'accept-language')) {
      requestHeaders['Accept-Language'] = 'en-US,en;q=0.9';
    }

    while (redirectCount < maxRedirects) {
      final activeClient = client ?? http.Client();
      final request = http.Request('GET', Uri.parse(currentUrl));
      request.followRedirects = false;
      requestHeaders.forEach((key, val) {
        request.headers[key] = val;
      });

      final response = await activeClient
          .send(request)
          .timeout(_downloadTimeout);

      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.headers['location'];
        if (location == null || location.isEmpty) {
          return response;
        }

        final resolvedUri = Uri.parse(currentUrl).resolve(location);
        currentUrl = resolvedUri.toString();
        redirectCount++;
        if (client == null) {
          activeClient.close();
        }
      } else {
        return response;
      }
    }

    throw Exception('Too many redirects.');
  }

  Future<http.Response> sendWithRedirects(
    String url,
    Map<String, String> headers, {
    http.Client? client,
  }) async {
    var currentUrl = url;
    var redirectCount = 0;
    const maxRedirects = 5;

    final requestHeaders = Map<String, String>.from(headers);
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      requestHeaders['User-Agent'] =
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'accept')) {
      requestHeaders['Accept'] = '*/*';
    }
    if (!requestHeaders.keys.any((k) => k.toLowerCase() == 'accept-language')) {
      requestHeaders['Accept-Language'] = 'en-US,en;q=0.9';
    }

    while (redirectCount < maxRedirects) {
      final activeClient = client ?? http.Client();
      final request = http.Request('GET', Uri.parse(currentUrl));
      request.followRedirects = false;
      requestHeaders.forEach((key, val) {
        request.headers[key] = val;
      });

      final response = await activeClient
          .send(request)
          .timeout(_downloadTimeout);
      final bodyBytes = await response.stream.toBytes().timeout(
        _downloadTimeout,
      );

      final httpResponse = http.Response.bytes(
        bodyBytes,
        response.statusCode,
        headers: response.headers,
        persistentConnection: response.persistentConnection,
        isRedirect: response.isRedirect,
        reasonPhrase: response.reasonPhrase,
        request: response.request,
      );

      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.headers['location'];
        if (location == null || location.isEmpty) {
          if (client == null) {
            activeClient.close();
          }
          return httpResponse;
        }

        final resolvedUri = Uri.parse(currentUrl).resolve(location);
        currentUrl = resolvedUri.toString();
        redirectCount++;
        if (client == null) {
          activeClient.close();
        }
      } else {
        if (client == null) {
          activeClient.close();
        }
        return httpResponse;
      }
    }

    throw Exception('Too many redirects.');
  }

  Future<void> startAnimeDownload({
    required int mediaId,
    int? malId,
    required String mediaTitle,
    required String coverImage,
    required String episodeUrl,
    required String episodeName,
    required String videoStreamUrl,
    required Map<String, String> headers,
    String? rootPath,
    List<ExtSubtitle>? subtitles,
    List<ExtAudio>? audios,
    double? episodeNumber,
  }) async {
    final effectiveRootPath = (rootPath != null && rootPath.isNotEmpty)
        ? rootPath
        : await getDownloadsDirectory();

    saveDownloadMetadata(
      url: episodeUrl,
      isManga: false,
      name: episodeName,
      mediaTitle: mediaTitle,
      mediaId: mediaId,
      malId: malId,
      coverImage: coverImage,
      rootPath: effectiveRootPath,
      videoStreamUrl: videoStreamUrl,
      headers: headers,
      subtitles: subtitles,
      audios: audios,
    );

    String fileDest = '';
    final client = http.Client();
    _activeClients[episodeUrl] = client;

    try {
      final sanitizedTitle = sanitizeFilename(mediaTitle);
      final sanitizedEpName = sanitizeFilename(episodeName);

      final animeRootPath =
          '$effectiveRootPath${Platform.isWindows ? '\\' : '/'}anime';
      final animeRootDir = Directory(animeRootPath);
      if (!await animeRootDir.exists()) {
        await animeRootDir.create(recursive: true);
      }

      final showPath =
          '$animeRootPath${Platform.isWindows ? '\\' : '/'}$sanitizedTitle';
      final showDir = Directory(showPath);
      if (!await showDir.exists()) {
        await showDir.create(recursive: true);
      }

      String ext = '.mp4';
      if (videoStreamUrl.contains('.mkv')) ext = '.mkv';
      if (videoStreamUrl.contains('.webm')) ext = '.webm';

      fileDest =
          '$showPath${Platform.isWindows ? '\\' : '/'}$sanitizedEpName$ext';

      final videoNameWithoutExt = fileDest.substring(
        0,
        fileDest.lastIndexOf('.'),
      );

      if (malId != null) {
        try {
          final epNum =
              episodeNumber ??
              ProgressService.parseEpisodeNumber(episodeUrl, episodeName);
          if (epNum != null) {
            final skipApiUrl =
                'https://api.aniskip.com/v2/skip-times/$malId/$epNum?types[]=op&types[]=ed&types[]=mixed-op&types[]=mixed-ed&types[]=recap&episodeLength=0';
            final skipRes = await http.get(Uri.parse(skipApiUrl));
            if (skipRes.statusCode == 200) {
              final skipData = jsonDecode(skipRes.body);
              if (skipData is Map &&
                  skipData['found'] == true &&
                  skipData['results'] is List) {
                final List<Map<String, dynamic>> parsedSkips = [];
                for (final item in skipData['results']) {
                  final interval = item['interval'];
                  if (interval is Map) {
                    final startTime =
                        double.tryParse(interval['startTime'].toString()) ??
                        0.0;
                    final endTime =
                        double.tryParse(interval['endTime'].toString()) ?? 0.0;
                    final skipType = item['skipType']?.toString() ?? 'op';
                    parsedSkips.add({
                      'startTime': startTime,
                      'endTime': endTime,
                      'skipType': skipType,
                    });
                  }
                }
                if (parsedSkips.isNotEmpty) {
                  final jsonDest = '$videoNameWithoutExt.json';
                  await File(jsonDest).writeAsString(jsonEncode(parsedSkips));
                }
              }
            }
          }
        } catch (e) {
          debugPrint(
            '[DOWNLOAD SKIP STAMPS ERROR] Failed to fetch skip times: $e',
          );
        }
      }

      if (subtitles != null && subtitles.isNotEmpty) {
        for (final subtitle in subtitles) {
          if (!_activeDownloads.containsKey(episodeUrl)) {
            break;
          }
          if (subtitle.file.isEmpty) continue;
          try {
            final sanitizedLabel = sanitizeFilename(subtitle.label);
            String subExt = '.vtt';

            final isRawText =
                subtitle.file.contains('\n') ||
                subtitle.file.contains('\r') ||
                subtitle.file.contains('-->');
            if (isRawText) {
              final trimmed = subtitle.file.trim();
              if (trimmed.startsWith('WEBVTT')) {
                subExt = '.vtt';
              } else if (trimmed.startsWith('[Script Info]')) {
                subExt = '.ass';
              } else {
                subExt = '.srt';
              }
              final subFileDest = '$videoNameWithoutExt.$sanitizedLabel$subExt';
              final subFile = File(subFileDest);
              await subFile.writeAsString(subtitle.file);
              continue;
            }

            final fileUri = Uri.tryParse(subtitle.file);
            if (fileUri != null) {
              final path = fileUri.path.toLowerCase();
              if (path.contains('.srt')) {
                subExt = '.srt';
              } else if (path.contains('.ass')) {
                subExt = '.ass';
              } else if (path.contains('.ssa')) {
                subExt = '.ssa';
              }
            }
            final subFileDest = '$videoNameWithoutExt.$sanitizedLabel$subExt';
            final subResponse = await sendWithRedirects(
              subtitle.file,
              headers,
              client: client,
            );
            if (subResponse.statusCode == 200) {
              final subFile = File(subFileDest);
              await subFile.writeAsBytes(subResponse.bodyBytes);
            }
          } catch (e) {
            debugPrint(
              '[DOWNLOAD SUBS ERROR] Failed to download subtitle (${subtitle.label}): $e',
            );
          }
        }
      }

      final List<ExtAudio> audioTracksToDownload = List<ExtAudio>.from(
        audios ?? const [],
      );
      final response = await streamWithRedirects(
        videoStreamUrl,
        headers,
        client: client,
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Server returned status code ${response.statusCode}');
      }

      final peek = await _peekResponseHead(response, videoStreamUrl);
      if (_isHtmlOrJsonPayload(peek.headBytes, response.headers)) {
        throw Exception(
          'Failed to download video stream: Server returned HTML error page instead of video payload.',
        );
      }

      if (peek.isHls) {
        final playlistText = utf8.decode(peek.headBytes, allowMalformed: true);
        final hlsResult = await _downloadHlsToFile(
          episodeUrl: episodeUrl,
          mediaTitle: mediaTitle,
          episodeName: episodeName,
          playlistUrl: videoStreamUrl,
          initialPlaylistText: playlistText,
          headers: headers,
          client: client,
          baseOutputPathWithoutExt: videoNameWithoutExt,
          tempDirPath: '$showPath/temp_$sanitizedEpName',
          reportProgress: true,
        );
        fileDest = hlsResult.outputPath;
        if (audioTracksToDownload.isEmpty &&
            hlsResult.masterAudioTracks.isNotEmpty) {
          audioTracksToDownload.addAll(hlsResult.masterAudioTracks);
        }
      } else {
        final file = File(fileDest);
        var downloadedBytes = 0;
        var mode = FileMode.write;
        final requestHeaders = Map<String, String>.from(headers);

        if (await file.exists()) {
          downloadedBytes = await file.length();
          if (downloadedBytes > 0) {
            requestHeaders['Range'] = 'bytes=$downloadedBytes-';
            mode = FileMode.append;
          }
        }

        final http.StreamedResponse? resumedResponse = downloadedBytes > 0
            ? await streamWithRedirects(
                videoStreamUrl,
                requestHeaders,
                client: client,
              )
            : null;

        if (downloadedBytes > 0 && resumedResponse != null) {
          if (resumedResponse.statusCode == 200) {
            downloadedBytes = 0;
            mode = FileMode.write;
          } else if (resumedResponse.statusCode != 206) {
            throw Exception(
              'Server returned status code ${resumedResponse.statusCode}',
            );
          }
        }

        final activeContentLength =
            resumedResponse?.contentLength ?? response.contentLength ?? 0;
        final contentLength = activeContentLength + downloadedBytes;
        final bool usingInitialResponse = resumedResponse == null;
        if (!usingInitialResponse && peek.remainingStream != null) {
          unawaited(peek.remainingStream!.listen((_) {}).cancel());
        }
        final sink = file.openWrite(mode: mode);

        if (usingInitialResponse && peek.headBytes.isNotEmpty) {
          sink.add(peek.headBytes);
          downloadedBytes += peek.headBytes.length;
          _downloadedBytes[episodeUrl] = downloadedBytes;
        }

        final Stream<List<int>> bodyStream = resumedResponse != null
            ? resumedResponse.stream
            : (peek.remainingStream ?? const Stream<List<int>>.empty());

        final Completer<void> completer = Completer<void>();
        late StreamSubscription subscription;

        subscription = bodyStream.listen(
          (chunk) {
            if (!_activeDownloads.containsKey(episodeUrl)) {
              return;
            }
            sink.add(chunk);
            downloadedBytes += chunk.length;
            _downloadedBytes[episodeUrl] = downloadedBytes;
            if (contentLength > 0) {
              final progress = (downloadedBytes / contentLength).clamp(
                0.0,
                1.0,
              );
              _activeDownloads[episodeUrl] = progress;
              _updateNotificationProgress(
                episodeUrl,
                '$mediaTitle - $episodeName',
                progress,
              );
              notifyListeners();
            }
          },
          onError: (err) {
            completer.completeError(err);
          },
          onDone: () {
            completer.complete();
          },
          cancelOnError: true,
        );

        _activeSubscriptions[episodeUrl] = subscription;

        if (_pausedDownloads.contains(episodeUrl)) {
          subscription.pause();
        }

        try {
          await completer.future;
        } finally {
          _activeSubscriptions.remove(episodeUrl);
          _activeCompleters.remove(episodeUrl);
          await sink.close();
        }
      }

      final isVideoValid = await _validateVideoFile(File(fileDest));
      if (!isVideoValid) {
        try {
          final f = File(fileDest);
          if (await f.exists()) await f.delete();
        } catch (_) {}
        throw Exception(
          'Downloaded video file is corrupt or invalid (received HTML error page instead of video).',
        );
      }

      if (audioTracksToDownload.isNotEmpty) {
        await _downloadExternalAudioTracks(
          episodeUrl: episodeUrl,
          audioTracks: audioTracksToDownload,
          headers: headers,
          client: client,
          videoNameWithoutExt: videoNameWithoutExt,
          tempBaseDirPath: showPath,
          sanitizedEpName: sanitizedEpName,
        );
      }

      final item = DownloadItem(
        url: episodeUrl,
        name: episodeName,
        localPath: fileDest,
      );

      final mediaIndex = _animeRegistry.indexWhere((e) => e.mediaId == mediaId);
      if (mediaIndex != -1) {
        _animeRegistry[mediaIndex].items.removeWhere(
          (e) => e.url == episodeUrl,
        );
        _animeRegistry[mediaIndex].items.add(item);
      } else {
        _animeRegistry.add(
          DownloadedMedia(
            mediaId: mediaId,
            malId: malId,
            mediaTitle: mediaTitle,
            coverImage: coverImage,
            isManga: false,
            items: [item],
          ),
        );
      }

      await _saveRegistries();
    } catch (e) {
      final wasCancelled =
          e.toString().contains('Cancelled by user.') ||
          !_activeDownloads.containsKey(episodeUrl);
      if (wasCancelled) {
        try {
          final file = File(fileDest);
          if (await file.exists()) {
            await file.delete();
          }
          if (fileDest.isNotEmpty) {
            await _deleteEpisodeSidecars(fileDest);
          }
        } catch (_) {}
      }
      rethrow;
    } finally {
      _activeDownloads.remove(episodeUrl);
      _activeTypes.remove(episodeUrl);
      _activeNames.remove(episodeUrl);
      _activeMediaTitles.remove(episodeUrl);
      _activeClients.remove(episodeUrl);
      _activeMediaIds.remove(episodeUrl);
      _activeMalIds.remove(episodeUrl);
      _activeCoverImages.remove(episodeUrl);
      _activeRootPaths.remove(episodeUrl);
      _activeVideoStreamUrls.remove(episodeUrl);
      _activeHeaders.remove(episodeUrl);
      _activeSubtitles.remove(episodeUrl);
      _activeAudios.remove(episodeUrl);
      _pausedDownloads.remove(episodeUrl);
      _dismissNotification(episodeUrl);
      _saveRegistryState();
      notifyListeners();
      client.close();
    }
  }

  Future<
    ({List<int> headBytes, Stream<List<int>>? remainingStream, bool isHls})
  >
  _peekResponseHead(http.StreamedResponse response, String url) async {
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    final urlLower = url.toLowerCase();
    final definitelyHls =
        urlLower.contains('.m3u8') ||
        contentType.contains('mpegurl') ||
        contentType.contains('application/x-mpegurl');
    if (definitelyHls) {
      final allBytes = await response.stream.toBytes().timeout(
        _downloadTimeout,
      );
      return (headBytes: allBytes, remainingStream: null, isHls: true);
    }

    final iterator = StreamIterator<List<int>>(response.stream);
    final head = <int>[];
    bool hasMore = true;
    while (head.length < 512) {
      final moved = await iterator.moveNext().timeout(_downloadTimeout);
      if (!moved) {
        hasMore = false;
        break;
      }
      head.addAll(iterator.current);
    }

    final headSnippet = utf8.decode(
      head.length > 512 ? head.sublist(0, 512) : head,
      allowMalformed: true,
    );
    if (headSnippet.contains('#EXTM3U')) {
      while (hasMore && await iterator.moveNext().timeout(_downloadTimeout)) {
        head.addAll(iterator.current);
      }
      return (headBytes: head, remainingStream: null, isHls: true);
    }

    Stream<List<int>>? remainingStream;
    if (hasMore) {
      remainingStream = (() async* {
        try {
          while (await iterator.moveNext()) {
            yield iterator.current;
          }
        } finally {
          await iterator.cancel();
        }
      })();
    }
    return (headBytes: head, remainingStream: remainingStream, isHls: false);
  }

  Future<({String outputPath, List<ExtAudio> masterAudioTracks})>
  _downloadHlsToFile({
    required String episodeUrl,
    required String mediaTitle,
    required String episodeName,
    required String playlistUrl,
    required String initialPlaylistText,
    required Map<String, String> headers,
    required http.Client client,
    required String baseOutputPathWithoutExt,
    required String tempDirPath,
    required bool reportProgress,
    bool isAudioOnly = false,
  }) async {
    var playlistContent = initialPlaylistText;
    var mediaPlaylistUrl = playlistUrl;
    var lines = const LineSplitter().convert(playlistContent);
    final masterAudioTracks = <ExtAudio>[];

    final isMaster = lines.any(
      (line) => line.trim().startsWith('#EXT-X-STREAM-INF'),
    );
    if (isMaster) {
      String? bestSubUrl;
      String? selectedAudioGroup;
      int maxResolution = -1;
      int maxBandwidth = -1;
      for (int i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('#EXT-X-STREAM-INF')) {
          var resWidth = 0;
          final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
          if (resMatch != null) {
            resWidth = int.tryParse(resMatch.group(1) ?? '0') ?? 0;
          }
          final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
          final bw = int.tryParse(bwMatch?.group(1) ?? '0') ?? 0;
          final audioMatch = RegExp(r'AUDIO="([^"]+)"').firstMatch(line);
          var urlLine = '';
          for (int j = i + 1; j < lines.length; j++) {
            final l = lines[j].trim();
            if (l.isNotEmpty && !l.startsWith('#')) {
              urlLine = l;
              break;
            }
          }
          if (urlLine.isNotEmpty) {
            final absUrl = Uri.parse(
              mediaPlaylistUrl,
            ).resolve(urlLine).toString();
            if (resWidth > maxResolution ||
                (resWidth == maxResolution && bw > maxBandwidth)) {
              maxResolution = resWidth;
              maxBandwidth = bw;
              bestSubUrl = absUrl;
              selectedAudioGroup = audioMatch?.group(1);
            }
          }
        }
      }

      if (!isAudioOnly) {
        final attrReg = RegExp(r'([A-Z0-9\-]+)=(?:"([^"]*)"|([^,]+))');
        final allAudioMedia = <Map<String, String>>[];
        for (final rawLine in lines) {
          final trimmed = rawLine.trim();
          if (trimmed.startsWith('#EXT-X-MEDIA:')) {
            final attrs = <String, String>{};
            for (final m in attrReg.allMatches(
              trimmed.substring(trimmed.indexOf(':') + 1),
            )) {
              attrs[m.group(1)!.toUpperCase()] = m.group(2) ?? m.group(3) ?? '';
            }
            if (attrs['TYPE']?.toUpperCase() == 'AUDIO' &&
                (attrs['URI']?.isNotEmpty ?? false)) {
              allAudioMedia.add(attrs);
            }
          }
        }
        final matching = selectedAudioGroup != null
            ? allAudioMedia
                  .where((a) => a['GROUP-ID'] == selectedAudioGroup)
                  .toList()
            : allAudioMedia;
        for (final a in (matching.isNotEmpty ? matching : allAudioMedia)) {
          final resolved = Uri.parse(
            mediaPlaylistUrl,
          ).resolve(a['URI']!).toString();
          final label = a['NAME'] ?? a['LANGUAGE'] ?? 'Audio';
          if (!masterAudioTracks.any((t) => t.file == resolved)) {
            masterAudioTracks.add(ExtAudio(file: resolved, label: label));
          }
        }
      }

      if (bestSubUrl != null) {
        mediaPlaylistUrl = bestSubUrl;
        final subResponse = await sendWithRedirects(
          mediaPlaylistUrl,
          headers,
          client: client,
        );
        if (subResponse.statusCode != 200) {
          throw Exception(
            'Failed to fetch HLS sub-playlist: HTTP ${subResponse.statusCode}',
          );
        }
        if (_isHtmlOrJsonPayload(subResponse.bodyBytes, subResponse.headers)) {
          throw Exception(
            'Failed to fetch HLS sub-playlist: Server returned HTML error page.',
          );
        }
        playlistContent = subResponse.body;
        lines = const LineSplitter().convert(playlistContent);
      }
    }

    int mediaSequence = 1;
    Uint8List? aesKeyBytes;
    Uint8List? aesIvBytes;
    String? initMapUrl;

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        final seqMatch = RegExp(
          r'#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
        ).firstMatch(trimmed);
        if (seqMatch != null) {
          mediaSequence = int.tryParse(seqMatch.group(1) ?? '1') ?? 1;
        }
      } else if (trimmed.startsWith('#EXT-X-MAP:')) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(trimmed);
        if (uriMatch != null && uriMatch.group(1)!.isNotEmpty) {
          initMapUrl = Uri.parse(
            mediaPlaylistUrl,
          ).resolve(uriMatch.group(1)!).toString();
        }
      } else if (trimmed.startsWith('#EXT-X-KEY')) {
        final body = trimmed.substring(trimmed.indexOf(':') + 1);
        final keyAttrs = <String, String>{};
        final attrRegExp = RegExp(
          r'([A-Z0-9\-]+)=(?:"([^"]*)"|([^,]+))',
          caseSensitive: false,
        );
        for (final match in attrRegExp.allMatches(body)) {
          keyAttrs[match.group(1)!.toUpperCase()] =
              match.group(2) ?? match.group(3) ?? '';
        }
        if (keyAttrs['METHOD']?.toUpperCase() == 'AES-128') {
          final keyUriStr = keyAttrs['URI'];
          final ivStr = keyAttrs['IV'];
          if (keyUriStr != null && keyUriStr.isNotEmpty) {
            final resolvedKeyUrl = Uri.parse(
              mediaPlaylistUrl,
            ).resolve(keyUriStr).toString();
            try {
              final keyResponse = await sendWithRedirects(
                resolvedKeyUrl,
                Map<String, String>.from(headers),
                client: client,
              );
              if (keyResponse.statusCode == 200) {
                aesKeyBytes = keyResponse.bodyBytes;
              }
            } catch (e) {
              debugPrint('[DOWNLOAD HLS KEY ERROR] Failed to fetch key: $e');
            }
          }
          if (ivStr != null && ivStr.isNotEmpty) {
            try {
              final cleanHex = ivStr.replaceAll('0x', '').replaceAll('0X', '');
              aesIvBytes = Uint8List.fromList(hex.decode(cleanHex));
            } catch (e) {
              debugPrint('[DOWNLOAD HLS IV PARSE ERROR] $e');
            }
          }
        }
      }
    }

    final segmentUrls = <String>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        segmentUrls.add(
          Uri.parse(mediaPlaylistUrl).resolve(trimmed).toString(),
        );
      }
    }

    final totalSegments = segmentUrls.length;
    if (totalSegments == 0) {
      throw Exception('No HLS segments found in playlist.');
    }

    final bool usesFmp4 =
        initMapUrl != null ||
        segmentUrls.any((u) {
          final p = Uri.tryParse(u)?.path.toLowerCase() ?? '';
          return p.endsWith('.m4s') || p.endsWith('.mp4') || p.endsWith('.m4a');
        });
    final String outExt = usesFmp4
        ? (isAudioOnly ? '.m4a' : '.mp4')
        : (isAudioOnly ? '.audio.ts' : '.ts');
    final String outputPath = '$baseOutputPathWithoutExt$outExt';

    final tempDir = Directory(tempDirPath);
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }

    try {
      Uint8List? initBytes;
      if (initMapUrl != null) {
        final initHeaders = Map<String, String>.from(headers);
        if (!initHeaders.containsKey('Referer') &&
            !initHeaders.containsKey('referer')) {
          initHeaders['Referer'] = mediaPlaylistUrl;
        }
        final initRes = await sendWithRedirects(
          initMapUrl,
          initHeaders,
          client: client,
        );
        if (initRes.statusCode >= 200 && initRes.statusCode < 300) {
          initBytes = initRes.bodyBytes;
        }
      }

      for (int i = 0; i < totalSegments; i++) {
        while (_pausedDownloads.contains(episodeUrl)) {
          await Future.delayed(const Duration(milliseconds: 500));
          if (!_activeDownloads.containsKey(episodeUrl)) {
            throw Exception('Cancelled by user.');
          }
        }
        if (!_activeDownloads.containsKey(episodeUrl)) {
          throw Exception('Cancelled by user.');
        }

        final segmentUrl = segmentUrls[i];
        final segmentFile = File('$tempDirPath/TS_$i.part');
        if (!await segmentFile.exists()) {
          final segmentHeaders = Map<String, String>.from(headers);
          if (!segmentHeaders.containsKey('Referer') &&
              !segmentHeaders.containsKey('referer')) {
            segmentHeaders['Referer'] = mediaPlaylistUrl;
          }

          http.Response? segResponse;
          int segAttempts = 0;
          dynamic lastSegErr;
          while (segAttempts < 3) {
            try {
              segAttempts++;
              segResponse = await sendWithRedirects(
                segmentUrl,
                segmentHeaders,
                client: client,
              );
              if (segResponse.statusCode >= 200 &&
                  segResponse.statusCode < 300) {
                break;
              }
              lastSegErr = 'HTTP ${segResponse.statusCode}';
            } catch (e) {
              lastSegErr = e;
              if (segAttempts >= 3) rethrow;
            }
          }

          if (segResponse == null ||
              segResponse.statusCode < 200 ||
              segResponse.statusCode >= 300) {
            throw Exception(
              'Failed to download segment $i after 3 attempts: $lastSegErr',
            );
          }

          if (_isHtmlOrJsonPayload(
            segResponse.bodyBytes,
            segResponse.headers,
          )) {
            throw Exception(
              'Failed to download segment $i: Server returned HTML error page instead of media segment.',
            );
          }

          Uint8List finalSegmentData = segResponse.bodyBytes;
          if (aesKeyBytes != null) {
            try {
              Uint8List iv = Uint8List(16);
              if (aesIvBytes != null && aesIvBytes.length == 16) {
                iv = Uint8List.fromList(aesIvBytes);
              } else {
                final seqNum = mediaSequence + i;
                ByteData.view(iv.buffer).setUint32(12, seqNum, Endian.big);
              }
              final encrypter = encrypt.Encrypter(
                encrypt.AES(
                  encrypt.Key(aesKeyBytes),
                  mode: encrypt.AESMode.cbc,
                  padding: null,
                ),
              );
              finalSegmentData = Uint8List.fromList(
                encrypter.decryptBytes(
                  encrypt.Encrypted(segResponse.bodyBytes),
                  iv: encrypt.IV(iv),
                ),
              );
            } catch (e) {
              throw Exception('Failed to decrypt segment $i: $e');
            }
          }

          finalSegmentData = stripFakeHeaders(
            finalSegmentData,
            allowTsScan: !usesFmp4,
          );
          await segmentFile.writeAsBytes(finalSegmentData);
          _downloadedBytes[episodeUrl] =
              (_downloadedBytes[episodeUrl] ?? 0) + finalSegmentData.length;
        }

        if (!_activeDownloads.containsKey(episodeUrl)) {
          throw Exception('Cancelled by user.');
        }

        if (reportProgress) {
          final progress = (i + 1) / totalSegments;
          _activeDownloads[episodeUrl] = progress;
          _updateNotificationProgress(
            episodeUrl,
            '$mediaTitle - $episodeName',
            progress,
          );
          notifyListeners();
        }
      }

      final outFile = File(outputPath);
      final outSink = outFile.openWrite();
      try {
        if (initBytes != null && initBytes.isNotEmpty) {
          outSink.add(initBytes);
        }
        for (int i = 0; i < totalSegments; i++) {
          final segmentFile = File('$tempDirPath/TS_$i.part');
          if (await segmentFile.exists()) {
            await outSink.addStream(segmentFile.openRead());
          }
        }
      } finally {
        await outSink.close();
      }

      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }

      return (outputPath: outputPath, masterAudioTracks: masterAudioTracks);
    } catch (e) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
        final outFile = File(outputPath);
        if (await outFile.exists()) {
          await outFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _downloadExternalAudioTracks({
    required String episodeUrl,
    required List<ExtAudio> audioTracks,
    required Map<String, String> headers,
    required http.Client client,
    required String videoNameWithoutExt,
    required String tempBaseDirPath,
    required String sanitizedEpName,
  }) async {
    final savedEntries = <Map<String, String>>[];
    for (int idx = 0; idx < audioTracks.length; idx++) {
      if (!_activeDownloads.containsKey(episodeUrl)) break;
      final track = audioTracks[idx];
      if (track.file.isEmpty) continue;

      try {
        final sanitizedLabel = sanitizeFilename(track.label);
        final audioBaseNoExt =
            '$videoNameWithoutExt.audio_${idx}_$sanitizedLabel';
        final response = await streamWithRedirects(
          track.file,
          headers,
          client: client,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          continue;
        }
        final peek = await _peekResponseHead(response, track.file);
        if (_isHtmlOrJsonPayload(peek.headBytes, response.headers)) {
          continue;
        }

        String savedPath;
        if (peek.isHls) {
          final res = await _downloadHlsToFile(
            episodeUrl: episodeUrl,
            mediaTitle: '',
            episodeName: track.label,
            playlistUrl: track.file,
            initialPlaylistText: utf8.decode(
              peek.headBytes,
              allowMalformed: true,
            ),
            headers: headers,
            client: client,
            baseOutputPathWithoutExt: audioBaseNoExt,
            tempDirPath: '$tempBaseDirPath/temp_${sanitizedEpName}_aud_$idx',
            reportProgress: false,
            isAudioOnly: true,
          );
          savedPath = res.outputPath;
        } else {
          String ext = '.m4a';
          final path = Uri.tryParse(track.file)?.path.toLowerCase() ?? '';
          for (final candidate in [
            '.aac',
            '.mp3',
            '.opus',
            '.ogg',
            '.flac',
            '.weba',
            '.mp4',
            '.m4a',
          ]) {
            if (path.endsWith(candidate)) {
              ext = candidate;
              break;
            }
          }
          savedPath = '$audioBaseNoExt$ext';
          final audioFile = File(savedPath);
          final sink = audioFile.openWrite();
          try {
            if (peek.headBytes.isNotEmpty) sink.add(peek.headBytes);
            if (peek.remainingStream != null) {
              await for (final chunk in peek.remainingStream!) {
                if (!_activeDownloads.containsKey(episodeUrl)) {
                  throw Exception('Cancelled by user.');
                }
                sink.add(chunk);
              }
            }
          } finally {
            await sink.close();
          }
        }

        savedEntries.add({'file': savedPath, 'label': track.label});
      } catch (e) {
        if (e.toString().contains('Cancelled by user.')) rethrow;
        debugPrint(
          '[DOWNLOAD AUDIO ERROR] Failed to download audio (${track.label}): $e',
        );
      }
    }

    if (savedEntries.isNotEmpty) {
      final manifestFile = File('$videoNameWithoutExt.audios.json');
      await manifestFile.writeAsString(jsonEncode(savedEntries));
    }
  }

  Future<void> _deleteEpisodeSidecars(String videoFilePath) async {
    final dotIdx = videoFilePath.lastIndexOf('.');
    if (dotIdx == -1) return;
    final videoNameWithoutExt = videoFilePath.substring(0, dotIdx);

    for (final metaPath in [
      '$videoNameWithoutExt.json',
      '$videoNameWithoutExt.audios.json',
    ]) {
      final metaFile = File(metaPath);
      if (await metaFile.exists()) {
        await metaFile.delete();
      }
    }

    final parentDir = File(videoFilePath).parent;
    if (!await parentDir.exists()) return;

    final baseLower = videoNameWithoutExt.toLowerCase();
    const subsExtensions = ['.srt', '.vtt', '.ass', '.ssa'];
    const audioExtensions = [
      '.m4a',
      '.aac',
      '.mp3',
      '.opus',
      '.ogg',
      '.flac',
      '.weba',
      '.mp4',
      '.ts',
    ];

    for (final entity in parentDir.listSync()) {
      if (entity is! File) continue;
      final pathLower = entity.path.toLowerCase();
      if (pathLower == videoFilePath.toLowerCase()) continue;

      final isAudioSidecar =
          pathLower.startsWith('$baseLower.audio') &&
          audioExtensions.any((ext) => pathLower.endsWith(ext));
      if (isAudioSidecar) {
        await entity.delete();
        continue;
      }

      if (subsExtensions.any((ext) => pathLower.endsWith(ext))) {
        final subDotIdx = entity.path.lastIndexOf('.');
        if (subDotIdx != -1) {
          final subNameWithoutExt = entity.path
              .substring(0, subDotIdx)
              .toLowerCase();
          if (subNameWithoutExt.startsWith(baseLower)) {
            await entity.delete();
          }
        }
      }
    }
  }

  Future<void> startMangaDownload({
    required int mediaId,
    required String mediaTitle,
    required String coverImage,
    required String chapterUrl,
    required String chapterName,
    required List<Map<String, dynamic>> pages,
    String? rootPath,
  }) async {
    final effectiveRootPath = (rootPath != null && rootPath.isNotEmpty)
        ? rootPath
        : await getDownloadsDirectory();

    saveDownloadMetadata(
      url: chapterUrl,
      isManga: true,
      name: chapterName,
      mediaTitle: mediaTitle,
      mediaId: mediaId,
      coverImage: coverImage,
      rootPath: effectiveRootPath,
      pages: pages,
    );

    final client = http.Client();
    _activeClients[chapterUrl] = client;
    try {
      try {
        final sanitizedTitle = sanitizeFilename(mediaTitle);
        final sanitizedChapName = sanitizeFilename(chapterName);

        final mangaRootPath =
            '$effectiveRootPath${Platform.isWindows ? '\\' : '/'}manga';
        final showPath =
            '$mangaRootPath${Platform.isWindows ? '\\' : '/'}$sanitizedTitle';
        final chapterPath =
            '$showPath${Platform.isWindows ? '\\' : '/'}$sanitizedChapName';
        final chapterDir = Directory(chapterPath);
        if (!await chapterDir.exists()) {
          await chapterDir.create(recursive: true);
        }

        int completedPages = 0;
        final totalPages = pages.length;

        for (int i = 0; i < totalPages; i++) {
          while (_pausedDownloads.contains(chapterUrl)) {
            await Future.delayed(const Duration(milliseconds: 500));
            if (!_activeDownloads.containsKey(chapterUrl)) {
              throw Exception('Cancelled by user.');
            }
          }
          if (!_activeDownloads.containsKey(chapterUrl)) {
            throw Exception('Cancelled by user.');
          }

          final page = pages[i];
          final pageUrl = page['url'] as String? ?? '';
          final pageHeaders = Map<String, String>.from(page['headers'] ?? {});

          final pageNumStr = (i + 1).toString().padLeft(3, '0');

          String ext = '.png';
          if (pageUrl.contains('.jpg') || pageUrl.contains('.jpeg')) {
            ext = '.jpg';
          }
          if (pageUrl.contains('.webp')) {
            ext = '.webp';
          }

          final pageFileDest =
              '$chapterPath${Platform.isWindows ? '\\' : '/'}$pageNumStr$ext';

          if (await File(pageFileDest).exists()) {
            completedPages++;
            if (!_activeDownloads.containsKey(chapterUrl)) {
              throw Exception('Cancelled by user.');
            }
            final progress = completedPages / totalPages;
            _activeDownloads[chapterUrl] = progress;
            _updateNotificationProgress(
              chapterUrl,
              '$mediaTitle - $chapterName',
              progress,
            );
            notifyListeners();
            continue;
          }

          final response = await sendWithRedirects(
            pageUrl,
            pageHeaders,
            client: client,
          );
          if (response.statusCode == 200) {
            if (_isHtmlOrJsonPayload(response.bodyBytes, response.headers)) {
              throw Exception(
                'Failed to download page ${i + 1}: Server returned HTML/error payload.',
              );
            }
            await File(pageFileDest).writeAsBytes(response.bodyBytes);
            _downloadedBytes[chapterUrl] =
                (_downloadedBytes[chapterUrl] ?? 0) + response.bodyBytes.length;
          } else {
            throw Exception(
              'Failed to download page ${i + 1}: HTTP ${response.statusCode}',
            );
          }

          completedPages++;
          if (!_activeDownloads.containsKey(chapterUrl)) {
            throw Exception('Cancelled by user.');
          }
          final progress = completedPages / totalPages;
          _activeDownloads[chapterUrl] = progress;
          _updateNotificationProgress(
            chapterUrl,
            '$mediaTitle - $chapterName',
            progress,
          );
          notifyListeners();
        }

        final item = DownloadItem(
          url: chapterUrl,
          name: chapterName,
          localPath: chapterPath,
        );

        final mediaIndex = _mangaRegistry.indexWhere(
          (e) => e.mediaId == mediaId,
        );
        if (mediaIndex != -1) {
          _mangaRegistry[mediaIndex].items.removeWhere(
            (e) => e.url == chapterUrl,
          );
          _mangaRegistry[mediaIndex].items.add(item);
        } else {
          _mangaRegistry.add(
            DownloadedMedia(
              mediaId: mediaId,
              mediaTitle: mediaTitle,
              coverImage: coverImage,
              isManga: true,
              items: [item],
            ),
          );
        }

        await _saveRegistries();
      } finally {
        _activeClients.remove(chapterUrl);
        client.close();
      }
    } catch (e) {
      if (e.toString().contains('Cancelled by user.')) {
        try {
          final sanitizedTitle = sanitizeFilename(mediaTitle);
          final sanitizedChapName = sanitizeFilename(chapterName);
          final mangaRootPath =
              '$rootPath${Platform.isWindows ? '\\' : '/'}manga';
          final showPath =
              '$mangaRootPath${Platform.isWindows ? '\\' : '/'}$sanitizedTitle';
          final chapterPath =
              '$showPath${Platform.isWindows ? '\\' : '/'}$sanitizedChapName';
          final chapterDir = Directory(chapterPath);
          if (await chapterDir.exists()) {
            await chapterDir.delete(recursive: true);
          }
        } catch (_) {}
      }
      rethrow;
    } finally {
      _activeDownloads.remove(chapterUrl);
      _activeTypes.remove(chapterUrl);
      _activeNames.remove(chapterUrl);
      _activeMediaTitles.remove(chapterUrl);
      _activeClients.remove(chapterUrl);
      _activeMediaIds.remove(chapterUrl);
      _activeCoverImages.remove(chapterUrl);
      _activeRootPaths.remove(chapterUrl);
      _activePages.remove(chapterUrl);
      _pausedDownloads.remove(chapterUrl);
      _dismissNotification(chapterUrl);
      _saveRegistryState();
      notifyListeners();
    }
  }

  Future<void> deleteDownloadedItem(dynamic typeOrIsManga, String url) async {
    List<DownloadedMedia> registry;
    final bool isManga = typeOrIsManga == true || typeOrIsManga == 0;
    if (typeOrIsManga is int) {
      registry = typeOrIsManga == 2
          ? _novelRegistry
          : (typeOrIsManga == 0 ? _mangaRegistry : _animeRegistry);
    } else {
      registry = isManga ? _mangaRegistry : _animeRegistry;
    }
    DownloadItem? targetItem;
    DownloadedMedia? targetMedia;

    for (final media in registry) {
      final index = media.items.indexWhere((e) => e.url == url);
      if (index != -1) {
        targetMedia = media;
        targetItem = media.items[index];
        media.items.removeAt(index);
        break;
      }
    }

    if (targetItem != null && targetMedia != null) {
      try {
        final fileOrDir = File(targetItem.localPath);
        if (await fileOrDir.exists()) {
          if (!isManga) {
            try {
              await _deleteEpisodeSidecars(targetItem.localPath);
            } catch (_) {}
          }
          await fileOrDir.delete();
        } else {
          final dir = Directory(targetItem.localPath);
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      } catch (_) {}

      if (targetMedia.items.isEmpty) {
        registry.removeWhere((e) => e.mediaId == targetMedia!.mediaId);
      }
      await _saveRegistries();
    }
  }

  Future<void> downloadNovelChapter({
    required int mediaId,
    int? malId,
    required String mediaTitle,
    required String coverImage,
    required ExtEpisode chapter,
    required ExtensionService engine,
  }) async {
    final keyUrl = chapter.url;
    if (_activeDownloads.containsKey(keyUrl)) return;

    setDownloadingInitialState(keyUrl, false, chapter.name, mediaTitle);

    try {
      _updateNotificationProgress(keyUrl, '$mediaTitle - ${chapter.name}', 0.1);

      String content = await engine.getHtmlContent(chapter.name, chapter.url);
      if (content.isEmpty) {
        content = await engine.cleanHtmlContent(content);
      }

      final downloadsDir = await getDownloadsDirectory();
      final novelDir = Directory(
        '$downloadsDir${Platform.isWindows ? '\\' : '/'}novels${Platform.isWindows ? '\\' : '/'}$mediaId',
      );
      if (!await novelDir.exists()) {
        await novelDir.create(recursive: true);
      }

      final safeFileName = chapter.name.replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '_',
      );
      final localFile = File(
        '${novelDir.path}${Platform.isWindows ? '\\' : '/'}${safeFileName}_${chapter.url.hashCode}.html',
      );
      await localFile.writeAsString(content);

      final item = DownloadItem(
        url: chapter.url,
        name: chapter.name,
        localPath: localFile.path,
      );

      var media = _novelRegistry.firstWhere(
        (m) => m.mediaId == mediaId,
        orElse: () {
          final newMedia = DownloadedMedia(
            mediaId: mediaId,
            malId: malId,
            mediaTitle: mediaTitle,
            coverImage: coverImage,
            itemType: 2,
            items: [],
          );
          _novelRegistry.add(newMedia);
          return newMedia;
        },
      );

      media.items.removeWhere((i) => i.url == chapter.url);
      media.items.add(item);

      await _saveRegistries();

      _activeDownloads[keyUrl] = 1.0;
      _updateNotificationProgress(keyUrl, '$mediaTitle - ${chapter.name}', 1.0);
    } catch (e) {
      debugPrint('[NOVEL DOWNLOAD ERROR] $e');
    } finally {
      _activeDownloads.remove(keyUrl);
      _activeNames.remove(keyUrl);
      _activeMediaTitles.remove(keyUrl);
      _dismissNotification(keyUrl);
      notifyListeners();
    }
  }
}
