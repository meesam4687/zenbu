import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';
import 'package:flutter/services.dart';

class UpdateInfo {
  final String remoteVersion;
  final String changelog;
  final String downloadUrl;

  UpdateInfo({
    required this.remoteVersion,
    required this.changelog,
    required this.downloadUrl,
  });
}

class UpdateService {
  static const _pipChannel = MethodChannel('zenbu/pip');
  static http.Client? _activeClient;

  static void cancelDownload() {
    _activeClient?.close();
    _activeClient = null;
  }

  static const Set<String> _splitReleaseAbis = {
    'arm64-v8a',
    'armeabi-v7a',
    'x86_64',
  };

  static Future<List<String>> _getSupportedAbis() async {
    if (Platform.isAndroid) {
      try {
        final abis = await _pipChannel.invokeListMethod<String>(
          'getSupportedAbis',
        );
        if (abis != null && abis.isNotEmpty) {
          return abis
              .map((abi) => abi.trim().toLowerCase())
              .where((abi) => abi.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }

    final version = Platform.version.toLowerCase();
    if (version.contains('arm64') || version.contains('aarch64')) {
      return const ['arm64-v8a'];
    }
    if (version.contains('arm')) {
      return const ['armeabi-v7a'];
    }
    if (version.contains('x64') || version.contains('x86_64')) {
      return const ['x86_64'];
    }
    return const [];
  }

  static String? _selectApkAssetUrl(
    List<dynamic> assets,
    List<String> supportedAbis,
  ) {
    final Map<String, String> apkAssets = {};
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = (asset['name'] as String?)?.trim().toLowerCase();
      final url = (asset['browser_download_url'] as String?)?.trim();
      if (name != null &&
          name.endsWith('.apk') &&
          url != null &&
          url.isNotEmpty) {
        apkAssets[name] = url;
      }
    }
    if (apkAssets.isEmpty) return null;

    if (supportedAbis.isNotEmpty) {
      final primaryUrl = apkAssets['app-${supportedAbis.first}-release.apk'];
      if (primaryUrl != null) return primaryUrl;
    }

    final universalUrl = apkAssets['app-release.apk'];
    if (universalUrl != null) return universalUrl;

    for (final abi in supportedAbis.skip(1)) {
      final secondaryUrl = apkAssets['app-$abi-release.apk'];
      if (secondaryUrl != null) return secondaryUrl;
    }

    return apkAssets.values.first;
  }

  static Future<String> _resolveFallbackApkUrl(
    String tagName,
    List<String> supportedAbis,
  ) async {
    final baseUrl =
        'https://github.com/meesam4687/zenbu/releases/download/$tagName';
    if (supportedAbis.isNotEmpty &&
        _splitReleaseAbis.contains(supportedAbis.first)) {
      final archUrl = '$baseUrl/app-${supportedAbis.first}-release.apk';
      try {
        final headResponse = await http
            .head(Uri.parse(archUrl))
            .timeout(const Duration(seconds: 5));
        if (headResponse.statusCode == 200) {
          return archUrl;
        }
      } catch (_) {}
    }
    return '$baseUrl/app-release.apk';
  }

  static Future<UpdateInfo?> checkUpdate({bool force = false}) async {
    try {
      final response = await http.get(
        Uri.parse(
          'https://raw.githubusercontent.com/meesam4687/zenbu/refs/heads/main/pubspec.yaml',
        ),
      );
      if (response.statusCode != 200) return null;

      final doc = loadYaml(response.body);
      final remoteVersionStr = doc['version'] as String?;
      if (remoteVersionStr == null) return null;

      final packageInfo = await PackageInfo.fromPlatform();
      final localVersionName = packageInfo.version;
      final localVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;

      final remoteParts = remoteVersionStr.split('+');
      final remoteVersionName = remoteParts[0];
      final remoteVersionCode = remoteParts.length > 1
          ? int.tryParse(remoteParts[1]) ?? 0
          : 0;

      final bool hasNameChange = remoteVersionName != localVersionName;
      final bool hasCodeIncrement = remoteVersionCode > localVersionCode;
      final bool isUpdateAvailable = hasNameChange || hasCodeIncrement;

      if (!isUpdateAvailable) return null;

      final prefs = await SharedPreferences.getInstance();
      final ignoredVersion = prefs.getString('update_later_version');
      if (!force && ignoredVersion == remoteVersionStr) {
        return null;
      }

      final supportedAbis = await _getSupportedAbis();

      final releaseResponse = await http.get(
        Uri.parse(
          'https://api.github.com/repos/meesam4687/zenbu/releases/latest',
        ),
      );
      if (releaseResponse.statusCode != 200) {
        final fallbackDownloadUrl = await _resolveFallbackApkUrl(
          'v$remoteVersionStr',
          supportedAbis,
        );
        return UpdateInfo(
          remoteVersion: remoteVersionStr,
          changelog: 'No release notes available.',
          downloadUrl: fallbackDownloadUrl,
        );
      }

      final releaseJson =
          json.decode(releaseResponse.body) as Map<String, dynamic>;
      final changelog =
          releaseJson['body'] as String? ?? 'No release notes available.';
      final tagName =
          releaseJson['tag_name'] as String? ?? 'v$remoteVersionStr';

      String? downloadUrl;
      final assets = releaseJson['assets'] as List<dynamic>?;
      if (assets != null) {
        downloadUrl = _selectApkAssetUrl(assets, supportedAbis);
      }

      downloadUrl ??= await _resolveFallbackApkUrl(tagName, supportedAbis);

      return UpdateInfo(
        remoteVersion: remoteVersionStr,
        changelog: changelog,
        downloadUrl: downloadUrl,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> downloadAndInstallApk({
    required String downloadUrl,
    required Function(double progress) onProgress,
  }) async {
    final client = http.Client();
    _activeClient = client;
    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(downloadUrl));
      final response = await client.send(request);

      if (response.statusCode != 200) {
        throw Exception('Failed to download update: ${response.statusCode}');
      }

      final contentLength = response.contentLength ?? 0;
      int downloadedBytes = 0;

      final cacheDir = await getTemporaryDirectory();
      final apkFile = File('${cacheDir.path}/app-release.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }

      sink = apkFile.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (contentLength > 0) {
          onProgress(downloadedBytes / contentLength);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      await _pipChannel.invokeMethod('installApk', {'path': apkFile.path});
    } catch (e) {
      if (sink != null) {
        await sink.close();
      }
      rethrow;
    } finally {
      client.close();
      if (_activeClient == client) {
        _activeClient = null;
      }
    }
  }

  static Future<void> installCachedApk() async {
    final cacheDir = await getTemporaryDirectory();
    final apkFile = File('${cacheDir.path}/app-release.apk');
    if (await apkFile.exists()) {
      await _pipChannel.invokeMethod('installApk', {'path': apkFile.path});
    }
  }

  static Future<void> clearUpdateCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_update_version');
      await prefs.remove('cached_update_changelog');
      await prefs.remove('cached_update_url');
      await prefs.remove('downloaded_apk_version');

      final tempDir = await getTemporaryDirectory();
      final apkFile = File('${tempDir.path}/app-release.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }
    } catch (_) {}
  }

  static Future<void> markAsIgnore(String versionStr) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('update_later_version', versionStr);
  }
}
