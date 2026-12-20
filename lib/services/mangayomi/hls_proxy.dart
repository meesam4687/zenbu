import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

enum HlsProxyResourceType { playlist, fmp4, transportStream, subtitle, key }

typedef HlsProxyUrlBuilder =
    String Function(Uri upstream, HlsProxyResourceType type);

/// Rewrites every URI in an HLS playlist so the player only talks to the
/// loopback proxy. This also gives disguised fMP4 segments a media extension,
/// which lets players identify them from their contents instead of rejecting
/// an upstream `.html` suffix before probing the bytes.
String rewriteHlsPlaylist(
  String body,
  Uri playlistUri,
  HlsProxyUrlBuilder buildProxyUrl,
) {
  final isMaster =
      body.contains('#EXT-X-STREAM-INF') || body.contains('#EXT-X-MEDIA:');
  final usesFmp4 = body.contains('#EXT-X-MAP:');
  final uriAttribute = RegExp(r'URI="([^"]+)"');
  final lines = const LineSplitter().convert(body);
  final rewritten = <String>[];

  for (final line in lines) {
    if (line.startsWith('#')) {
      rewritten.add(
        line.replaceAllMapped(uriAttribute, (match) {
          final reference = match.group(1)!;
          final type = switch (line) {
            String value when value.startsWith('#EXT-X-MAP:') =>
              HlsProxyResourceType.fmp4,
            String value
                when value.startsWith('#EXT-X-KEY:') ||
                    value.startsWith('#EXT-X-SESSION-KEY:') =>
              HlsProxyResourceType.key,
            String value
                when value.startsWith('#EXT-X-MEDIA:') ||
                    value.startsWith('#EXT-X-I-FRAME-STREAM-INF:') ||
                    value.startsWith('#EXT-X-RENDITION-REPORT:') =>
              HlsProxyResourceType.playlist,
            String value
                when value.startsWith('#EXT-X-PART:') ||
                    value.startsWith('#EXT-X-PRELOAD-HINT:') =>
              _mediaResourceType(reference, usesFmp4),
            _ => HlsProxyResourceType.playlist,
          };
          return 'URI="${_rewriteReference(reference, type, playlistUri, buildProxyUrl)}"';
        }),
      );
      continue;
    }

    if (line.trim().isEmpty) {
      rewritten.add(line);
      continue;
    }

    final type = isMaster
        ? HlsProxyResourceType.playlist
        : _mediaResourceType(line, usesFmp4);
    rewritten.add(
      _rewriteReference(line.trim(), type, playlistUri, buildProxyUrl),
    );
  }

  return '${rewritten.join('\n')}\n';
}

HlsProxyResourceType _mediaResourceType(String reference, bool usesFmp4) {
  if (usesFmp4) return HlsProxyResourceType.fmp4;

  final path = Uri.tryParse(reference)?.path.toLowerCase() ?? '';
  if (path.endsWith('.m3u8')) return HlsProxyResourceType.playlist;
  if (path.endsWith('.vtt')) return HlsProxyResourceType.subtitle;
  if (path.endsWith('.mp4') || path.endsWith('.m4s') || path.endsWith('.m4a')) {
    return HlsProxyResourceType.fmp4;
  }
  return HlsProxyResourceType.transportStream;
}

String _rewriteReference(
  String reference,
  HlsProxyResourceType type,
  Uri playlistUri,
  HlsProxyUrlBuilder buildProxyUrl,
) {
  try {
    return buildProxyUrl(playlistUri.resolve(reference), type);
  } on FormatException {
    return reference;
  }
}

class HlsProxyService {
  HlsProxyService._();

  static final HlsProxyService instance = HlsProxyService._();

  static const _maxSessions = 32;
  static const _sessionLifetime = Duration(hours: 4);
  static const _maxPlaylistBytes = 4 * 1024 * 1024;

  final _client = http.Client();
  final _random = Random.secure();
  final _sessions = <String, _HlsProxySession>{};
  HttpServer? _server;
  Future<HttpServer>? _startingServer;

  Future<String> createUrl(
    String upstreamUrl,
    Map<String, String> headers,
  ) async {
    final upstream = _validatedUpstream(upstreamUrl);
    final server = await _ensureServer();
    _removeExpiredSessions();

    while (_sessions.length >= _maxSessions) {
      _sessions.remove(_sessions.entries.first.key);
    }

    final token = _createToken();
    _sessions[token] = _HlsProxySession(Map.unmodifiable(headers));
    return _buildUrl(server, token, upstream, HlsProxyResourceType.playlist);
  }

  /// Creates a local loopback master HLS playlist URL that combines a video
  /// HLS stream with one or more external HLS audio streams for ExoPlayer.
  Future<String> createMasterUrl({
    required String videoPlaylistUrl,
    required Map<String, String> headers,
    required List<({String url, String label})> audioTracks,
  }) async {
    final videoUri = _validatedUpstream(videoPlaylistUrl);
    final validatedAudios = <({Uri uri, String label})>[];
    for (final track in audioTracks) {
      if (track.url.trim().isEmpty) continue;
      validatedAudios.add((
        uri: _validatedUpstream(track.url),
        label: track.label.trim().isEmpty ? 'Audio' : track.label.trim(),
      ));
    }

    final server = await _ensureServer();
    _removeExpiredSessions();

    while (_sessions.length >= _maxSessions) {
      _sessions.remove(_sessions.entries.first.key);
    }

    final token = _createToken();
    _sessions[token] = _HlsProxySession(
      Map.unmodifiable(headers),
      masterConfig: _HlsMasterConfig(
        videoUri: videoUri,
        audios: validatedAudios,
      ),
    );
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      pathSegments: [token, 'master.m3u8'],
    ).toString();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _startingServer = null;
    _sessions.clear();
    if (server != null) {
      await server.close(force: true);
    }
  }

  Future<HttpServer> _ensureServer() {
    final existing = _server;
    if (existing != null) return Future.value(existing);
    final starting = _startingServer;
    if (starting != null) return starting;

    final future = _bindServer();
    _startingServer = future;
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_startingServer, future)) _startingServer = null;
        },
        onError: (Object _, StackTrace _) {
          if (identical(_startingServer, future)) _startingServer = null;
        },
      ),
    );
    return future;
  }

  Future<HttpServer> _bindServer() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(
      _handleRequest,
      onError: (Object _, StackTrace _) {},
      cancelOnError: false,
    );
    return server;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.isEmpty) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final token = segments.first;
    final session = _sessions[token];
    if (session == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    session.touch();

    if (segments.length >= 2 &&
        segments[1] == 'master.m3u8' &&
        session.masterConfig != null) {
      await _serveVirtualMasterPlaylist(
        request.response,
        token,
        session,
        session.masterConfig!,
      );
      return;
    }

    final encodedUrl = request.uri.queryParameters['url'];
    if (encodedUrl == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final Uri upstreamUri;
    try {
      final padded = base64Url.normalize(encodedUrl);
      upstreamUri = Uri.parse(utf8.decode(base64Url.decode(padded)));
    } catch (_) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }

    final isPlaylist =
        segments.length >= 2 &&
        segments[1] == _fileNameFor(HlsProxyResourceType.playlist);

    final upstreamRequest = http.Request('GET', upstreamUri);
    final clientHeaders = <String, String>{};
    request.headers.forEach((name, values) {
      if (values.isNotEmpty) clientHeaders[name] = values.last;
    });
    _copyRequestHeaders(clientHeaders, upstreamRequest.headers);
    _copyRequestHeaders(session.headers, upstreamRequest.headers);

    try {
      final upstreamResponse = await _client.send(upstreamRequest);
      request.response.statusCode = upstreamResponse.statusCode;
      _copyHeaders(upstreamResponse.headers, request.response.headers);

      if (isPlaylist && upstreamResponse.statusCode == HttpStatus.ok) {
        final bodyBytes = await _readLimited(
          upstreamResponse.stream,
          _maxPlaylistBytes,
        );
        final playlistText = utf8.decode(bodyBytes, allowMalformed: true);
        final effectiveUri = upstreamResponse.request?.url ?? upstreamUri;
        final rewritten = rewriteHlsPlaylist(
          playlistText,
          effectiveUri,
          (upstream, type) => _buildUrl(_server!, token, upstream, type),
        );
        final output = utf8.encode(rewritten);
        request.response.headers
          ..removeAll(HttpHeaders.contentEncodingHeader)
          ..contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
            charset: 'utf-8',
          )
          ..contentLength = output.length;
        request.response.add(output);
      } else {
        request.response.headers.contentType = _contentTypeForPath(
          segments.length >= 2 ? segments[1] : '',
        );
        if (upstreamResponse.contentLength != null) {
          request.response.contentLength = upstreamResponse.contentLength!;
        }
        await request.response.addStream(upstreamResponse.stream);
      }
      await request.response.close();
    } on FormatException {
      await _sendBadGateway(request.response);
    } on StateError {
      await _sendBadGateway(request.response);
    } on http.ClientException {
      await _sendBadGateway(request.response);
    } on SocketException {
      await _sendBadGateway(request.response);
    }
  }

  Future<void> _serveVirtualMasterPlaylist(
    HttpResponse response,
    String token,
    _HlsProxySession session,
    _HlsMasterConfig config,
  ) async {
    try {
      bool upstreamIsMaster = false;
      String? upstreamBody;
      Uri effectiveVideoUri = config.videoUri;

      final probeReq = http.Request('GET', config.videoUri);
      _copyRequestHeaders(session.headers, probeReq.headers);
      final probeRes = await _client.send(probeReq);
      if (probeRes.statusCode >= 200 && probeRes.statusCode < 300) {
        final bytes = await _readLimited(probeRes.stream, _maxPlaylistBytes);
        final text = utf8.decode(bytes, allowMalformed: true);
        effectiveVideoUri = probeRes.request?.url ?? config.videoUri;
        if (text.contains('#EXT-X-STREAM-INF')) {
          upstreamIsMaster = true;
          upstreamBody = text;
        }
      } else {
        await probeRes.stream.drain<void>();
      }

      final String masterText;
      if (upstreamIsMaster && upstreamBody != null) {
        masterText = _injectAudioIntoMaster(
          upstreamBody,
          effectiveVideoUri,
          token,
          config.audios,
        );
      } else {
        masterText = _synthesizeMasterPlaylist(
          effectiveVideoUri,
          token,
          config.audios,
        );
      }

      final output = utf8.encode(masterText);
      response.statusCode = HttpStatus.ok;
      response.headers
        ..removeAll(HttpHeaders.contentEncodingHeader)
        ..contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
          charset: 'utf-8',
        )
        ..contentLength = output.length;
      response.add(output);
      await response.close();
    } on FormatException {
      await _sendBadGateway(response);
    } on StateError {
      await _sendBadGateway(response);
    } on http.ClientException {
      await _sendBadGateway(response);
    } on SocketException {
      await _sendBadGateway(response);
    }
  }

  String _synthesizeMasterPlaylist(
    Uri videoUri,
    String token,
    List<({Uri uri, String label})> audios,
  ) {
    final buf = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:6')
      ..writeln('#EXT-X-INDEPENDENT-SEGMENTS');

    const groupId = 'zenbu_audio';
    for (int i = 0; i < audios.length; i++) {
      final aud = audios[i];
      final proxiedAudio = _buildUrl(
        _server!,
        token,
        aud.uri,
        HlsProxyResourceType.playlist,
      );
      final safeName = aud.label.replaceAll('"', "'");
      final isDefault = i == 0 ? 'YES' : 'NO';
      buf.writeln(
        '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="$groupId",NAME="$safeName",DEFAULT=$isDefault,AUTOSELECT=YES,URI="$proxiedAudio"',
      );
    }

    final proxiedVideo = _buildUrl(
      _server!,
      token,
      videoUri,
      HlsProxyResourceType.playlist,
    );
    if (audios.isNotEmpty) {
      buf.writeln('#EXT-X-STREAM-INF:BANDWIDTH=5000000,AUDIO="$groupId"');
    } else {
      buf.writeln('#EXT-X-STREAM-INF:BANDWIDTH=5000000');
    }
    buf.writeln(proxiedVideo);
    return buf.toString();
  }

  String _injectAudioIntoMaster(
    String rawMaster,
    Uri videoUri,
    String token,
    List<({Uri uri, String label})> audios,
  ) {
    final rewritten = rewriteHlsPlaylist(
      rawMaster,
      videoUri,
      (upstream, type) => _buildUrl(_server!, token, upstream, type),
    );
    if (audios.isEmpty) return rewritten;

    final existingGroupMatch = RegExp(
      r'AUDIO="([^"]+)"',
    ).firstMatch(rewritten);
    final groupId = existingGroupMatch?.group(1) ?? 'zenbu_audio';
    final hasExistingDefaultAudio =
        rewritten.contains('#EXT-X-MEDIA:') &&
        rewritten.contains('TYPE=AUDIO') &&
        rewritten.contains('DEFAULT=YES');

    final mediaLines = <String>[];
    for (int i = 0; i < audios.length; i++) {
      final aud = audios[i];
      final proxiedAudio = _buildUrl(
        _server!,
        token,
        aud.uri,
        HlsProxyResourceType.playlist,
      );
      final safeName = aud.label.replaceAll('"', "'");
      final isDefault = (!hasExistingDefaultAudio && i == 0) ? 'YES' : 'NO';
      mediaLines.add(
        '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="$groupId",NAME="$safeName",DEFAULT=$isDefault,AUTOSELECT=YES,URI="$proxiedAudio"',
      );
    }

    final lines = const LineSplitter().convert(rewritten);
    final out = <String>[];
    bool insertedMedia = false;
    for (final line in lines) {
      if (!insertedMedia && line.trim().startsWith('#EXTM3U')) {
        out.add(line);
        out.addAll(mediaLines);
        insertedMedia = true;
        continue;
      }
      if (line.startsWith('#EXT-X-STREAM-INF:') && !line.contains('AUDIO=')) {
        out.add('$line,AUDIO="$groupId"');
        continue;
      }
      out.add(line);
    }
    if (!insertedMedia) {
      return '${mediaLines.join('\n')}\n$rewritten';
    }
    return '${out.join('\n')}\n';
  }

  String _buildUrl(
    HttpServer server,
    String token,
    Uri upstream,
    HlsProxyResourceType type,
  ) {
    final encoded = base64UrlEncode(
      utf8.encode(upstream.toString()),
    ).replaceAll('=', '');
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      pathSegments: [token, _fileNameFor(type)],
      queryParameters: {'url': encoded},
    ).toString();
  }

  Uri _validatedUpstream(String value) {
    final uri = Uri.parse(value);
    if (!uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Only HTTP(S) URLs can be proxied');
    }
    return uri;
  }

  String _createToken() {
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => _random.nextInt(256)),
    );
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  void _removeExpiredSessions() {
    _sessions.removeWhere((_, session) => session.isExpired);
  }

  static void _copyHeaders(
    Map<String, String> upstream,
    HttpHeaders downstream,
  ) {
    const skipped = {
      HttpHeaders.connectionHeader,
      HttpHeaders.contentEncodingHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.contentTypeHeader,
      'keep-alive',
      HttpHeaders.setCookieHeader,
      HttpHeaders.transferEncodingHeader,
    };
    for (final entry in upstream.entries) {
      if (!skipped.contains(entry.key.toLowerCase())) {
        downstream.set(entry.key, entry.value);
      }
    }
  }

  static void _copyRequestHeaders(
    Map<String, String> source,
    Map<String, String> destination,
  ) {
    const skipped = {
      HttpHeaders.acceptEncodingHeader,
      HttpHeaders.connectionHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.hostHeader,
      'keep-alive',
      HttpHeaders.transferEncodingHeader,
    };
    for (final entry in source.entries) {
      if (!skipped.contains(entry.key.toLowerCase())) {
        destination[entry.key] = entry.value;
      }
    }
  }

  static Future<List<int>> _readLimited(
    Stream<List<int>> stream,
    int maximumBytes,
  ) async {
    final output = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (output.length + chunk.length > maximumBytes) {
        throw StateError('HLS playlist is too large');
      }
      output.add(chunk);
    }
    return output.takeBytes();
  }

  static Future<void> _sendBadGateway(HttpResponse response) async {
    try {
      response.statusCode = HttpStatus.badGateway;
      response.headers.contentType = ContentType.text;
      response.write('Unable to load the HLS resource');
    } on StateError {
      // The upstream stream can fail after headers have already been sent.
      // Closing the local response is the only safe recovery at that point.
    }
    await response.close();
  }
}

class _HlsMasterConfig {
  const _HlsMasterConfig({required this.videoUri, required this.audios});

  final Uri videoUri;
  final List<({Uri uri, String label})> audios;
}

class _HlsProxySession {
  _HlsProxySession(this.headers, {this.masterConfig})
    : _lastUsed = DateTime.now();

  final Map<String, String> headers;
  final _HlsMasterConfig? masterConfig;
  DateTime _lastUsed;

  bool get isExpired =>
      DateTime.now().difference(_lastUsed) > HlsProxyService._sessionLifetime;

  void touch() => _lastUsed = DateTime.now();
}

String _fileNameFor(HlsProxyResourceType type) => switch (type) {
  HlsProxyResourceType.playlist => 'playlist.m3u8',
  HlsProxyResourceType.fmp4 => 'segment.mp4',
  HlsProxyResourceType.transportStream => 'segment.ts',
  HlsProxyResourceType.subtitle => 'subtitle.vtt',
  HlsProxyResourceType.key => 'key.bin',
};

ContentType _contentTypeForPath(String path) {
  if (path.endsWith('.m3u8')) {
    return ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
  }
  if (path.endsWith('.mp4')) return ContentType('video', 'mp4');
  if (path.endsWith('.ts')) return ContentType('video', 'mp2t');
  if (path.endsWith('.vtt')) {
    return ContentType('text', 'vtt', charset: 'utf-8');
  }
  return ContentType.binary;
}
