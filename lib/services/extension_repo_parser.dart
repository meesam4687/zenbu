import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';

class ParsedRepoResult {
  final ExtRepo repo;
  final List<ExtSource> extensions;
  final Uint8List? rawBytes;

  const ParsedRepoResult({
    required this.repo,
    required this.extensions,
    this.rawBytes,
  });
}

class _RawDecodeOutput {
  final ParsedRepoResult? result;
  final String? redirectUrl;
  final String? redirectName;
  final String? redirectWebsite;
  final String? extraListUrl;
  final String? storeName;
  final String? storeWebsite;

  const _RawDecodeOutput({
    this.result,
    this.redirectUrl,
    this.redirectName,
    this.redirectWebsite,
    this.extraListUrl,
    this.storeName,
    this.storeWebsite,
  });
}

class ExtensionRepoParser {
  static const Utf8Decoder _utf8 = Utf8Decoder(allowMalformed: true);
  static const int _yieldBatchMask = 511;

  static Future<ParsedRepoResult> parseRawBytes(
    String url,
    Uint8List rawBytes, {
    String? customName,
    String? customWebsite,
    bool yieldOnLargeLists = true,
  }) async {
    final decoded = await _decodeInitialPayloadAsync(
      url,
      rawBytes,
      customName: customName,
      customWebsite: customWebsite,
      yieldOnLargeLists: yieldOnLargeLists,
    );
    if (decoded.result != null) {
      return decoded.result!;
    }
    throw Exception('Invalid cached repository index format');
  }

  static Future<ParsedRepoResult> fetchAndParse(
    String url, {
    String? customName,
    String? customWebsite,
    int depth = 0,
  }) async {
    if (depth > 3) {
      throw Exception('Too many repository redirects');
    }

    final res = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw Exception(
        'Failed to fetch repository list (HTTP ${res.statusCode})',
      );
    }

    final rawBytes = res.bodyBytes;
    final decoded = await _decodeInitialPayloadAsync(
      url,
      rawBytes,
      customName: customName,
      customWebsite: customWebsite,
    );

    if (decoded.redirectUrl != null && decoded.redirectUrl!.isNotEmpty) {
      return await fetchAndParse(
        decoded.redirectUrl!,
        customName: decoded.redirectName,
        customWebsite: decoded.redirectWebsite,
        depth: depth + 1,
      );
    }

    if (decoded.extraListUrl != null && decoded.extraListUrl!.isNotEmpty) {
      final listRes = await http
          .get(Uri.parse(decoded.extraListUrl!))
          .timeout(const Duration(seconds: 30));
      if (listRes.statusCode != 200) {
        throw Exception(
          'Failed to fetch extension list (HTTP ${listRes.statusCode})',
        );
      }
      final listBytes = listRes.bodyBytes;
      final storeName = decoded.storeName ?? customName ?? 'Mihon Repo';
      final storeWebsite = decoded.storeWebsite ?? customWebsite ?? '';
      return await _decodeExtraExtensionListAsync(
        url,
        listBytes,
        storeName: storeName,
        storeWebsite: storeWebsite,
      );
    }

    if (decoded.result != null) {
      var result = decoded.result!;
      if (customName == null &&
          result.repo.name ==
              _fallbackRepoNameFromUrl(url, result.repo.ecosystem)) {
        final baseUrl = _stripIndexFile(url);
        if (baseUrl.isNotEmpty) {
          try {
            final metaRes = await http
                .get(Uri.parse('$baseUrl/repo.json'))
                .timeout(const Duration(seconds: 15));
            if (metaRes.statusCode == 200) {
              final meta = json.decode(metaRes.body);
              if (meta is Map) {
                final metaName =
                    meta['name']?.toString() ??
                    meta['meta']?['name']?.toString();
                final metaWebsite =
                    meta['website']?.toString() ??
                    meta['meta']?['website']?.toString();
                final indexV2 = meta['index_v2']?.toString();
                if (indexV2 != null &&
                    indexV2.isNotEmpty &&
                    result.extensions.length <= 3 &&
                    result.extensions.any(
                      (e) =>
                          e.pkgName ==
                              'eu.kanade.tachiyomi.extension.all.keiyoushi' ||
                          e.pkgName ==
                              'eu.kanade.tachiyomi.extension.all.mihon',
                    )) {
                  return await fetchAndParse(
                    indexV2,
                    customName: metaName,
                    customWebsite: metaWebsite,
                    depth: depth + 1,
                  );
                }
                if (metaName != null && metaName.isNotEmpty) {
                  result = ParsedRepoResult(
                    repo: ExtRepo(
                      name: metaName,
                      website: metaWebsite ?? result.repo.website,
                      jsonUrl: result.repo.jsonUrl,
                      ecosystem: result.repo.ecosystem,
                    ),
                    extensions: result.extensions,
                    rawBytes: result.rawBytes,
                  );
                }
              }
            }
          } catch (_) {}
        }
      }
      return result;
    }

    throw Exception('Invalid repository index format');
  }

  static Future<_RawDecodeOutput> _decodeInitialPayloadAsync(
    String url,
    Uint8List rawBytes, {
    String? customName,
    String? customWebsite,
    bool yieldOnLargeLists = true,
  }) async {
    Uint8List bytes = rawBytes;
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      final decodedGzip = gzip.decode(bytes);
      bytes = decodedGzip is Uint8List
          ? decodedGzip
          : Uint8List.fromList(decodedGzip);
    }

    final firstNonWs = _firstNonWhitespaceByte(bytes);
    if (firstNonWs == 0x7b) {
      final decoded = json.decode(_utf8.convert(bytes));
      if (decoded is! Map) {
        throw Exception('Invalid repository object format');
      }
      final map = Map<String, dynamic>.from(decoded);
      final indexV2 = map['index_v2']?.toString();
      if (indexV2 != null && indexV2.isNotEmpty) {
        final meta = map['meta'] is Map
            ? Map<String, dynamic>.from(map['meta'])
            : const <String, dynamic>{};
        return _RawDecodeOutput(
          redirectUrl: indexV2,
          redirectName: customName ?? meta['name']?.toString(),
          redirectWebsite: customWebsite ?? meta['website']?.toString(),
        );
      }

      if (map.containsKey('extensions') && map['extensions'] is List) {
        final extensions = await _mapMihonJsonExtensionsAsync(
          map['extensions'] as List,
          yieldOnLargeLists: yieldOnLargeLists,
        );
        return _RawDecodeOutput(
          result: ParsedRepoResult(
            repo: ExtRepo(
              name: customName ?? 'Mihon Repo',
              website: customWebsite ?? '',
              jsonUrl: url,
              ecosystem: 'mihon',
            ),
            extensions: extensions,
            rawBytes: rawBytes,
          ),
        );
      }

      if (map.containsKey('extensionList') ||
          map.containsKey('extensionListUrl')) {
        final name = customName ?? map['name']?.toString() ?? 'Mihon Repo';
        final contact = map['contact'] is Map
            ? Map<String, dynamic>.from(map['contact'])
            : const <String, dynamic>{};
        final website = customWebsite ?? contact['website']?.toString() ?? '';
        final listUrl = map['extensionListUrl']?.toString();

        if (map['extensionList'] is Map &&
            map['extensionList']['extensions'] is List) {
          final extensions = await _mapMihonJsonExtensionsAsync(
            map['extensionList']['extensions'] as List,
            yieldOnLargeLists: yieldOnLargeLists,
          );
          return _RawDecodeOutput(
            result: ParsedRepoResult(
              repo: ExtRepo(
                name: name,
                website: website,
                jsonUrl: url,
                ecosystem: 'mihon',
              ),
              extensions: extensions,
              rawBytes: rawBytes,
            ),
          );
        }
        if (listUrl != null && listUrl.isNotEmpty) {
          return _RawDecodeOutput(
            extraListUrl: listUrl,
            storeName: name,
            storeWebsite: website,
          );
        }
        throw Exception('Empty Mihon extension list');
      }
      throw Exception('Unsupported JSON repository format');
    }

    if (firstNonWs == 0x5b) {
      final decoded = json.decode(_utf8.convert(bytes));
      if (decoded is! List || decoded.isEmpty) {
        throw Exception('Invalid repository index format');
      }

      final baseUrl = _stripIndexFile(url);
      final extensions = <ExtSource>[];
      for (int i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is Map) {
          extensions.add(
            ExtSource.fromJson(
              Map<String, dynamic>.from(item),
              repoBaseUrl: baseUrl,
            ),
          );
        }
        if (yieldOnLargeLists && (i & _yieldBatchMask) == _yieldBatchMask) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      final ecosystem = _inferRepoEcosystem(extensions);
      final repoName = customName ?? _fallbackRepoNameFromUrl(url, ecosystem);

      if (extensions.length <= 3 &&
          url.endsWith('/index.min.json') &&
          extensions.any(
            (e) =>
                e.pkgName == 'eu.kanade.tachiyomi.extension.all.keiyoushi' ||
                e.pkgName == 'eu.kanade.tachiyomi.extension.all.mihon',
          )) {
        return _RawDecodeOutput(
          result: ParsedRepoResult(
            repo: ExtRepo(
              name: _fallbackRepoNameFromUrl(url, ecosystem),
              website: customWebsite ?? '',
              jsonUrl: url,
              ecosystem: ecosystem,
            ),
            extensions: extensions,
            rawBytes: rawBytes,
          ),
        );
      }

      return _RawDecodeOutput(
        result: ParsedRepoResult(
          repo: ExtRepo(
            name: repoName,
            website: customWebsite ?? '',
            jsonUrl: url,
            ecosystem: ecosystem,
          ),
          extensions: extensions,
          rawBytes: rawBytes,
        ),
      );
    }

    String repoName = customName ?? 'Mihon Repo';
    String website = customWebsite ?? '';
    String? extensionListUrl;
    List<ExtSource> extensions = [];

    int offset = 0;
    final end = bytes.length;
    while (offset < end) {
      final (tag, nextOffset) = _readVarintAt(bytes, offset, end);
      offset = nextOffset;
      final fieldNum = tag >> 3;
      final wireType = tag & 0x07;
      if (wireType == 2) {
        final (len, valStart) = _readVarintAt(bytes, offset, end);
        final valEnd = valStart + len;
        if (valEnd > end) break;
        offset = valEnd;
        switch (fieldNum) {
          case 1:
            if (customName == null) {
              repoName = _utf8.convert(bytes, valStart, valEnd);
            }
            break;
          case 4:
            if (customWebsite == null) {
              int cOff = valStart;
              while (cOff < valEnd) {
                final (cTag, cNext) = _readVarintAt(bytes, cOff, valEnd);
                cOff = cNext;
                final cf = cTag >> 3;
                final cwt = cTag & 0x07;
                if (cwt == 2) {
                  final (cLen, cStart) = _readVarintAt(bytes, cOff, valEnd);
                  final cEnd = cStart + cLen;
                  if (cEnd > valEnd) break;
                  cOff = cEnd;
                  if (cf == 1) {
                    website = _utf8.convert(bytes, cStart, cEnd);
                  }
                } else {
                  cOff = _skipProtoField(bytes, cOff, valEnd, cwt);
                }
              }
            }
            break;
          case 101:
            extensions = await _decodeProtoExtensionListAsync(
              bytes,
              valStart,
              valEnd,
              yieldOnLargeLists: yieldOnLargeLists,
            );
            break;
          case 102:
            extensionListUrl = _utf8.convert(bytes, valStart, valEnd);
            break;
        }
      } else {
        offset = _skipProtoField(bytes, offset, end, wireType);
      }
    }

    if (extensions.isEmpty &&
        extensionListUrl != null &&
        extensionListUrl.isNotEmpty) {
      return _RawDecodeOutput(
        extraListUrl: extensionListUrl,
        storeName: repoName,
        storeWebsite: website,
      );
    }

    if (extensions.isEmpty) {
      extensions = await _decodeProtoExtensionListAsync(
        bytes,
        0,
        bytes.length,
        yieldOnLargeLists: yieldOnLargeLists,
      );
    }

    if (extensions.isEmpty) {
      throw Exception('Invalid or empty Mihon protobuf repository');
    }

    return _RawDecodeOutput(
      result: ParsedRepoResult(
        repo: ExtRepo(
          name: repoName,
          website: website,
          jsonUrl: url,
          ecosystem: _inferRepoEcosystem(extensions),
        ),
        extensions: extensions,
        rawBytes: rawBytes,
      ),
    );
  }

  static Future<ParsedRepoResult> _decodeExtraExtensionListAsync(
    String url,
    Uint8List rawBytes, {
    required String storeName,
    required String storeWebsite,
  }) async {
    Uint8List bytes = rawBytes;
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      final decodedGzip = gzip.decode(bytes);
      bytes = decodedGzip is Uint8List
          ? decodedGzip
          : Uint8List.fromList(decodedGzip);
    }
    final List<ExtSource> extensions;
    if (_firstNonWhitespaceByte(bytes) == 0x7b) {
      final decoded = json.decode(_utf8.convert(bytes)) as Map;
      extensions = await _mapMihonJsonExtensionsAsync(
        (decoded['extensions'] as List?) ?? const [],
      );
    } else {
      extensions = await _decodeProtoExtensionListAsync(bytes, 0, bytes.length);
    }
    if (extensions.isEmpty) {
      throw Exception('Empty Mihon extension list');
    }
    return ParsedRepoResult(
      repo: ExtRepo(
        name: storeName,
        website: storeWebsite,
        jsonUrl: url,
        ecosystem: 'mihon',
      ),
      extensions: extensions,
      rawBytes: rawBytes,
    );
  }

  static Future<List<ExtSource>> _mapMihonJsonExtensionsAsync(
    List<dynamic> rawExts, {
    bool yieldOnLargeLists = true,
  }) async {
    final result = <ExtSource>[];
    for (int i = 0; i < rawExts.length; i++) {
      final raw = rawExts[i];
      if (raw is! Map) continue;
      final e = Map<String, dynamic>.from(raw);
      final resources = e['resources'] is Map
          ? Map<String, dynamic>.from(e['resources'])
          : const <String, dynamic>{};
      final rawSources = (e['sources'] as List?) ?? const [];
      final sources = rawSources
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .toList();
      final pkg = e['packageName']?.toString() ?? e['pkg']?.toString() ?? '';
      final cw = e['contentWarning']?.toString() ?? '';
      final isNsfw = cw == '3' || cw.contains('NSFW');
      final langs = sources
          .map((s) => (s['language'] ?? s['lang'] ?? '').toString())
          .where((l) => l.isNotEmpty)
          .map((l) => l == 'mul' ? 'all' : (l == 'und' ? 'other' : l))
          .toSet();
      final lang = langs.length == 1 ? langs.first : 'all';
      final firstSrc = sources.isNotEmpty ? sources.first : null;
      result.add(
        ExtSource(
          name: ExtSource.cleanExtensionName(e['name']?.toString() ?? pkg),
          id: ExtSource.stablePackageId(pkg),
          baseUrl:
              firstSrc?['homeUrl']?.toString() ??
              firstSrc?['baseUrl']?.toString() ??
              '',
          lang: lang,
          version:
              e['versionName']?.toString() ?? e['version']?.toString() ?? '',
          sourceCodeUrl: resources['apkUrl']?.toString() ?? '',
          iconUrl: resources['iconUrl']?.toString() ?? '',
          itemType: 0,
          isManga: true,
          isNsfw: isNsfw,
          sourceCodeLanguage: 2,
          pkgName: pkg,
          sourceId: firstSrc?['id']?.toString() ?? '',
          ecosystem: 'mihon',
          subSources: sources
              .map(
                (s) => {
                  'id': s['id']?.toString() ?? '',
                  'name': s['name']?.toString() ?? '',
                  'lang': (s['language'] ?? s['lang'] ?? '').toString(),
                  'baseUrl': (s['homeUrl'] ?? s['baseUrl'] ?? '').toString(),
                },
              )
              .toList(),
        ),
      );
      if (yieldOnLargeLists && (i & _yieldBatchMask) == _yieldBatchMask) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return result;
  }

  static int _firstNonWhitespaceByte(Uint8List bytes) {
    for (final b in bytes) {
      if (b != 0x20 && b != 0x09 && b != 0x0a && b != 0x0d) {
        return b;
      }
    }
    return -1;
  }

  static String _stripIndexFile(String url) {
    final idx = url.lastIndexOf('/');
    if (idx <= 8) return '';
    return url.substring(0, idx);
  }

  static String _inferRepoEcosystem(List<ExtSource> extensions) {
    if (extensions.isEmpty) return 'mangayomi';
    if (extensions.any((e) => e.ecosystem == 'aniyomi')) return 'aniyomi';
    if (extensions.any((e) => e.ecosystem == 'mihon')) return 'mihon';
    if (extensions.any((e) => e.ecosystem == 'lnreader')) return 'lnreader';
    return 'mangayomi';
  }

  static String _fallbackRepoNameFromUrl(String url, String ecosystem) {
    try {
      final uri = Uri.parse(url);
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (uri.host.contains('githubusercontent.com') && segs.length >= 2) {
        return '${segs[0]}/${segs[1]}';
      }
      if (segs.length >= 2) {
        return '${uri.host}/${segs.first}';
      }
      if (uri.host.isNotEmpty) return uri.host;
    } catch (_) {}
    return switch (ecosystem) {
      'mihon' => 'Mihon Repo',
      'aniyomi' => 'Aniyomi Repo',
      'lnreader' => 'LNReader Repo',
      _ => 'Community Repo',
    };
  }

  static Future<List<ExtSource>> _decodeProtoExtensionListAsync(
    Uint8List bytes,
    int start,
    int end, {
    bool yieldOnLargeLists = true,
  }) async {
    final out = <ExtSource>[];
    int offset = start;
    int count = 0;
    while (offset < end) {
      final (tag, nextOffset) = _readVarintAt(bytes, offset, end);
      offset = nextOffset;
      final fn = tag >> 3;
      final wt = tag & 0x07;
      if (wt == 2) {
        final (len, valStart) = _readVarintAt(bytes, offset, end);
        final valEnd = valStart + len;
        if (valEnd > end) break;
        offset = valEnd;
        if (fn == 1) {
          final ext = _decodeProtoExtensionAt(bytes, valStart, valEnd);
          if (ext != null) {
            out.add(ext);
            count++;
            if (yieldOnLargeLists &&
                (count & _yieldBatchMask) == _yieldBatchMask) {
              await Future<void>.delayed(Duration.zero);
            }
          }
        }
      } else {
        offset = _skipProtoField(bytes, offset, end, wt);
      }
    }
    return out;
  }

  static ExtSource? _decodeProtoExtensionAt(
    Uint8List bytes,
    int start,
    int end,
  ) {
    String name = '';
    String pkg = '';
    String apkUrl = '';
    String iconUrl = '';
    String versionName = '';
    int contentWarning = 1;

    String firstSourceId = '';
    String firstBaseUrl = '';
    bool seenFirstSource = false;
    String singleLang = '';
    bool hasMultipleLangs = false;

    int offset = start;
    while (offset < end) {
      final (tag, nextOffset) = _readVarintAt(bytes, offset, end);
      offset = nextOffset;
      final fn = tag >> 3;
      final wt = tag & 0x07;

      if (wt == 0) {
        final (v, no) = _readVarintAt(bytes, offset, end);
        offset = no;
        if (fn == 7) contentWarning = v;
      } else if (wt == 2) {
        final (len, valStart) = _readVarintAt(bytes, offset, end);
        final valEnd = valStart + len;
        if (valEnd > end) break;
        offset = valEnd;

        switch (fn) {
          case 1:
            name = _utf8.convert(bytes, valStart, valEnd);
            break;
          case 2:
            pkg = _utf8.convert(bytes, valStart, valEnd);
            break;
          case 3:
            int rOff = valStart;
            while (rOff < valEnd) {
              final (rTag, rNext) = _readVarintAt(bytes, rOff, valEnd);
              rOff = rNext;
              final rf = rTag >> 3;
              final rwt = rTag & 0x07;
              if (rwt == 2) {
                final (rLen, rStart) = _readVarintAt(bytes, rOff, valEnd);
                final rEnd = rStart + rLen;
                if (rEnd > valEnd) break;
                rOff = rEnd;
                if (rf == 1) {
                  apkUrl = _utf8.convert(bytes, rStart, rEnd);
                } else if (rf == 2) {
                  iconUrl = _utf8.convert(bytes, rStart, rEnd);
                }
              } else {
                rOff = _skipProtoField(bytes, rOff, valEnd, rwt);
              }
            }
            break;
          case 6:
            versionName = _utf8.convert(bytes, valStart, valEnd);
            break;
          case 8:
            String srcId = '';
            String srcLang = '';
            String homeUrl = '';
            int sOff = valStart;
            while (sOff < valEnd) {
              final (sTag, sNext) = _readVarintAt(bytes, sOff, valEnd);
              sOff = sNext;
              final sf = sTag >> 3;
              final swt = sTag & 0x07;
              if (swt == 0) {
                final (sv, sNo) = _readVarintAt(bytes, sOff, valEnd);
                sOff = sNo;
                if (sf == 1) srcId = sv.toString();
              } else if (swt == 2) {
                final (sLen, sStart) = _readVarintAt(bytes, sOff, valEnd);
                final sEnd = sStart + sLen;
                if (sEnd > valEnd) break;
                sOff = sEnd;
                if (sf == 3) {
                  final rawLang = _utf8.convert(bytes, sStart, sEnd);
                  srcLang = rawLang == 'mul'
                      ? 'all'
                      : (rawLang == 'und' ? 'other' : rawLang);
                } else if (sf == 4) {
                  homeUrl = _utf8.convert(bytes, sStart, sEnd);
                }
              } else {
                sOff = _skipProtoField(bytes, sOff, valEnd, swt);
              }
            }
            if (!seenFirstSource) {
              firstSourceId = srcId;
              firstBaseUrl = homeUrl;
              seenFirstSource = true;
            } else {
              if (firstSourceId.isEmpty && srcId.isNotEmpty) {
                firstSourceId = srcId;
              }
              if (firstBaseUrl.isEmpty && homeUrl.isNotEmpty) {
                firstBaseUrl = homeUrl;
              }
            }
            if (srcLang.isNotEmpty && !hasMultipleLangs) {
              if (singleLang.isEmpty) {
                singleLang = srcLang;
              } else if (singleLang != srcLang) {
                hasMultipleLangs = true;
              }
            }
            break;
        }
      } else {
        offset = _skipProtoField(bytes, offset, end, wt);
      }
    }

    if (pkg.isEmpty || apkUrl.isEmpty) return null;

    final lang = (!hasMultipleLangs && singleLang.isNotEmpty)
        ? singleLang
        : 'all';

    final isAniyomiPkg =
        pkg.startsWith('eu.kanade.tachiyomi.animeextension') ||
        apkUrl.contains('aniyomi-') ||
        name.startsWith('Aniyomi:');

    return ExtSource(
      name: ExtSource.cleanExtensionName(name.isEmpty ? pkg : name),
      id: ExtSource.stablePackageId(pkg),
      baseUrl: firstBaseUrl,
      lang: lang,
      version: versionName,
      sourceCodeUrl: apkUrl,
      iconUrl: iconUrl,
      itemType: isAniyomiPkg ? 1 : 0,
      isManga: !isAniyomiPkg,
      isNsfw: contentWarning == 3,
      sourceCodeLanguage: isAniyomiPkg ? 4 : 2,
      pkgName: pkg,
      sourceId: firstSourceId,
      ecosystem: isAniyomiPkg ? 'aniyomi' : 'mihon',
    );
  }

  static int _skipProtoField(
    Uint8List bytes,
    int offset,
    int end,
    int wireType,
  ) {
    if (wireType == 0) {
      while (offset < end && (bytes[offset++] & 0x80) != 0) {}
      return offset;
    }
    if (wireType == 1) {
      return offset + 8 <= end ? offset + 8 : end;
    }
    if (wireType == 2) {
      final (len, valStart) = _readVarintAt(bytes, offset, end);
      return valStart + len <= end ? valStart + len : end;
    }
    if (wireType == 5) {
      return offset + 4 <= end ? offset + 4 : end;
    }
    return end;
  }

  static (int, int) _readVarintAt(Uint8List bytes, int offset, int end) {
    int shift = 0;
    int result = 0;
    while (offset < end) {
      final b = bytes[offset++];
      result |= (b & 0x7f) << shift;
      if ((b & 0x80) == 0) return (result, offset);
      shift += 7;
    }
    return (result, offset);
  }
}
