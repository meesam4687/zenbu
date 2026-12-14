import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_polyfills.dart';

class JsHttpClient {
  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  final JavascriptRuntime runtime;
  final void Function(String? url, int? statusCode)? onResponseMeta;
  final String Function()? siteProvider;

  JsHttpClient(this.runtime, {this.onResponseMeta, this.siteProvider});

  void init() {
    for (final method in const [
      'HEAD',
      'GET',
      'POST',
      'PUT',
      'DELETE',
      'PATCH',
    ]) {
      runtime.onMessage('http_${method.toLowerCase()}', (dynamic args) async {
        return await _performRequest(method, args);
      });
    }

    runtime.onMessage('ln_fetch_webview', (dynamic args) async {
      return await _performWebviewFetch(args);
    });

    evalJsOrThrow(runtime, '''
const _LN_DEFAULT_HEADERS = {
  'Connection': 'keep-alive',
  'Accept': '*/*',
  'Accept-Language': '*',
  'Sec-Fetch-Mode': 'cors',
  'Accept-Encoding': 'gzip, deflate',
  'Cache-Control': 'max-age=0',
  'User-Agent': ${jsonEncode(defaultUserAgent)},
};

function _lnMakeInit(init) {
  const out = init ? Object.assign({}, init) : {};
  if (out.headers instanceof Headers) {
    for (const k of Object.keys(_LN_DEFAULT_HEADERS)) {
      if (!out.headers.has(k)) {
        out.headers.set(k, _LN_DEFAULT_HEADERS[k]);
      }
    }
  } else {
    out.headers = Object.assign({}, _LN_DEFAULT_HEADERS, out.headers || {});
  }
  return out;
}

function _lnSerializeHeaders(headers) {
  if (!headers) return {};
  if (headers instanceof Headers) return headers.toJSON();
  const out = {};
  for (const k of Object.keys(headers)) {
    if (headers[k] !== undefined && headers[k] !== null) {
      out[k] = String(headers[k]);
    }
  }
  return out;
}

class Response {
  constructor(url, result) {
    const res = typeof result === 'string' ? JSON.parse(result) : (result || {});
    this._raw = res;
    this.url = res.url || url;
    this.status = res.statusCode || 200;
    this.statusText = res.reasonPhrase || 'OK';
    this.ok = this.status >= 200 && this.status <= 299;
    this.redirected = !!res.isRedirect;
    this.headers = new Headers(res.headers || {});
    this._bodyBytesB64 = res.bodyBytesBase64 || '';
    this._bodyText = res.body;
  }
  text() {
    const val = this._bodyText !== undefined && this._bodyText !== null
      ? String(this._bodyText)
      : new TextDecoder('utf-8').decode(globalThis._base64ToBytes(this._bodyBytesB64));
    return Promise.resolve(val);
  }
  json() {
    return this.text().then(t => JSON.parse(t));
  }
  arrayBuffer() {
    return Promise.resolve(globalThis._base64ToBytes(this._bodyBytesB64).buffer);
  }
  blob() {
    const bytes = globalThis._base64ToBytes(this._bodyBytesB64);
    return Promise.resolve({
      size: bytes.length,
      type: this.headers.get('content-type') || '',
      arrayBuffer: () => Promise.resolve(bytes.buffer),
      text: () => Promise.resolve(new TextDecoder('utf-8').decode(bytes)),
    });
  }
}

globalThis.fetchApi = async function(url, init) {
  const prepared = _lnMakeInit(init);
  const method = prepared.method ? String(prepared.method).toLowerCase() : 'get';
  const headersObj = _lnSerializeHeaders(prepared.headers);

  let bodyPayload = null;
  let bodyEncoding = 'text';
  const rawBody = prepared.body;
  if (rawBody instanceof FormData) {
    bodyPayload = { _parts: rawBody.entries() };
    bodyEncoding = 'formData';
  } else if (rawBody instanceof URLSearchParams) {
    bodyPayload = rawBody.toString();
    bodyEncoding = 'urlEncoded';
  } else if (rawBody instanceof Uint8Array) {
    bodyPayload = globalThis._bytesToBase64(rawBody);
    bodyEncoding = 'base64';
  } else if (rawBody !== undefined && rawBody !== null) {
    bodyPayload = typeof rawBody === 'string' ? rawBody : JSON.stringify(rawBody);
  }

  const result = await sendMessage(
    'http_' + method,
    JSON.stringify([String(url), headersObj, bodyPayload, bodyEncoding])
  );
  return new Response(String(url), result);
};

globalThis.fetchText = async function(url, init, encoding) {
  try {
    const res = await globalThis.fetchApi(url, init);
    if (!res.ok) return '';
    if (!encoding && res._bodyText !== undefined && res._bodyText !== null) {
      return String(res._bodyText);
    }
    const buf = await res.arrayBuffer();
    return new TextDecoder(encoding || 'utf-8').decode(new Uint8Array(buf));
  } catch (_) {
    return '';
  }
};

globalThis.fetchFile = async function(url, init) {
  try {
    const res = await globalThis.fetchApi(url, init);
    if (!res.ok) return '';
    return res._bodyBytesB64 || '';
  } catch (_) {
    return '';
  }
};

globalThis.fetchViaWebview = async function(url, options) {
  const site = typeof extension !== 'undefined' && extension ? extension.site : '';
  const res = await sendMessage(
    'ln_fetch_webview',
    JSON.stringify([String(url), site || '', options || {}])
  );
  return typeof res === 'string' ? JSON.parse(res) : res;
};

globalThis.fetchProto = async function(protoInit, url, init) {
  const prepared = _lnMakeInit(init);
  const reqBytes = new TextEncoder().encode(JSON.stringify(protoInit.requestData || {}));
  const len = reqBytes.length;
  const frame = new Uint8Array(5 + len);
  frame[0] = 0;
  frame[1] = (len >>> 24) & 0xff;
  frame[2] = (len >>> 16) & 0xff;
  frame[3] = (len >>> 8) & 0xff;
  frame[4] = len & 0xff;
  frame.set(reqBytes, 5);
  prepared.method = 'POST';
  prepared.body = frame;
  const res = await globalThis.fetchApi(url, prepared);
  const buf = await res.arrayBuffer();
  const payload = new Uint8Array(buf);
  if (payload.length > 5) {
    const msgLen = (payload[1] << 24) | (payload[2] << 16) | (payload[3] << 8) | payload[4];
    const sliceEnd = Math.min(payload.length, 5 + msgLen);
    const decodedText = new TextDecoder('utf-8').decode(payload.slice(5, sliceEnd));
    try { return JSON.parse(decodedText); } catch (_) { return {}; }
  }
  return {};
};
''', 'http');
  }

  Future<String> _performRequest(String method, dynamic args) async {
    final List parsedArgs = args is List ? args : jsonDecode(args.toString());
    final rawUrl = parsedArgs[0]?.toString() ?? '';
    final headersRaw = parsedArgs.length > 1 && parsedArgs[1] is Map
        ? Map<String, dynamic>.from(parsedArgs[1] as Map)
        : <String, dynamic>{};
    final body = parsedArgs.length > 2 ? parsedArgs[2] : null;
    final bodyEncoding = parsedArgs.length > 3
        ? (parsedArgs[3]?.toString() ?? 'text')
        : 'text';

    final Map<String, String> headers = {};
    headersRaw.forEach((k, v) {
      headers[k.toString()] = v.toString();
    });

    Uri uri = Uri.parse(rawUrl);
    onResponseMeta?.call(rawUrl, null);

    List<int>? bodyBytes;
    if (bodyEncoding == 'formData' && body is Map && body['_parts'] is List) {
      final parts = body['_parts'] as List;
      final explicitCt = _findHeaderIgnoreCase(headers, 'content-type');
      if (explicitCt != null &&
          explicitCt.toLowerCase().contains(
            'application/x-www-form-urlencoded',
          )) {
        final encoded = parts
            .whereType<List>()
            .where((p) => p.length >= 2)
            .map(
              (p) =>
                  '${Uri.encodeQueryComponent(p[0].toString())}=${Uri.encodeQueryComponent(p[1].toString())}',
            )
            .join('&');
        bodyBytes = utf8.encode(encoded);
      } else {
        final boundary =
            '----ZenbuBoundary${Random().nextInt(0x7fffffff).toRadixString(16)}';
        final buffer = BytesBuilder();
        for (final p in parts) {
          if (p is! List || p.length < 2) continue;
          buffer.add(utf8.encode('--$boundary\r\n'));
          buffer.add(
            utf8.encode(
              'Content-Disposition: form-data; name="${p[0]}"\r\n\r\n${p[1]}\r\n',
            ),
          );
        }
        buffer.add(utf8.encode('--$boundary--\r\n'));
        bodyBytes = buffer.takeBytes();
        _removeHeaderIgnoreCase(headers, 'content-type');
        headers['Content-Type'] = 'multipart/form-data; boundary=$boundary';
      }
    } else if (bodyEncoding == 'urlEncoded' && body is String) {
      _removeHeaderIgnoreCase(headers, 'content-type');
      headers['Content-Type'] =
          'application/x-www-form-urlencoded; charset=UTF-8';
      bodyBytes = utf8.encode(body);
    } else if (bodyEncoding == 'base64' && body is String) {
      bodyBytes = base64Decode(body);
    } else if (body != null) {
      bodyBytes = utf8.encode(body is String ? body : jsonEncode(body));
    }

    if (!_hasHeaderIgnoreCase(headers, 'cookie')) {
      try {
        final cookies = await CookieManager.instance().getCookies(
          url: WebUri(rawUrl),
        );
        if (cookies.isNotEmpty) {
          headers['Cookie'] = cookies
              .map((c) => '${c.name}=${c.value}')
              .join('; ');
        }
      } catch (_) {}
    }

    final httpClient = HttpClient();
    httpClient.connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await httpClient.openUrl(method, uri);
      request.followRedirects = true;
      request.maxRedirects = 10;

      headers.forEach((k, v) {
        if (k.toLowerCase() == 'content-length') return;
        request.headers.set(k, v);
      });

      if (bodyBytes != null && method != 'HEAD' && method != 'GET') {
        request.contentLength = bodyBytes.length;
        request.add(bodyBytes);
      }

      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );

      final builder = BytesBuilder();
      await for (final chunk in response) {
        builder.add(chunk);
      }
      final rawBytes = builder.takeBytes();

      Uri finalUri = uri;
      for (final redir in response.redirects) {
        finalUri = finalUri.resolveUri(redir.location);
      }
      final finalUrl = finalUri.toString();

      onResponseMeta?.call(finalUrl, response.statusCode);

      final Map<String, String> resHeaders = {};
      response.headers.forEach((name, values) {
        resHeaders[name] = values.join(', ');
      });

      final charset = _extractCharset(response.headers.contentType?.charset);
      final bodyText = decodeBytesWithEncoding(rawBytes, charset);

      return jsonEncode({
        'url': finalUrl,
        'body': bodyText,
        'bodyBytesBase64': base64Encode(rawBytes),
        'headers': resHeaders,
        'isRedirect': response.redirects.isNotEmpty,
        'reasonPhrase': response.reasonPhrase,
        'statusCode': response.statusCode,
      });
    } finally {
      httpClient.close(force: true);
    }
  }

  Future<String> _performWebviewFetch(dynamic args) async {
    final parsed = args is List ? args : jsonDecode(args.toString()) as List;
    final url = parsed.isNotEmpty ? (parsed[0]?.toString() ?? '') : '';
    final argSite = parsed.length > 1 ? (parsed[1]?.toString() ?? '') : '';
    final options = parsed.length > 2 && parsed[2] is Map
        ? Map<String, dynamic>.from(parsed[2] as Map)
        : const <String, dynamic>{};

    final site = argSite.isNotEmpty ? argSite : (siteProvider?.call() ?? '');
    final validatedUrl = _validateSameOriginUrl(url, site);

    final waitForSelector = options['waitForSelector']?.toString();
    final timeoutMs = (options['timeoutMs'] as num?)?.toInt() ?? 15000;
    final settleMs = (options['settleMs'] as num?)?.toInt() ?? 500;
    final userAgent = options['userAgent']?.toString() ?? defaultUserAgent;

    final completer = Completer<Map<String, dynamic>>();
    HeadlessInAppWebView? webView;
    String lastUrl = validatedUrl;
    int? lastHttpErrorStatus;

    webView = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(validatedUrl)),
      initialSettings: InAppWebViewSettings(
        userAgent: userAgent,
        javaScriptEnabled: true,
      ),
      onReceivedHttpError: (controller, request, errorResponse) {
        if (request.isForMainFrame == true) {
          lastHttpErrorStatus = errorResponse.statusCode;
        }
      },
      onLoadStop: (controller, loadedUrl) async {
        if (loadedUrl != null) {
          lastUrl = loadedUrl.toString();
        }
        try {
          if (waitForSelector != null && waitForSelector.isNotEmpty) {
            final deadline = DateTime.now().add(
              Duration(milliseconds: timeoutMs),
            );
            while (DateTime.now().isBefore(deadline)) {
              final found = await controller.evaluateJavascript(
                source:
                    'Boolean(document.querySelector(${jsonEncode(waitForSelector)}))',
              );
              if (found == true || found == 'true') break;
              await Future.delayed(const Duration(milliseconds: 200));
            }
          }
          if (settleMs > 0) {
            await Future.delayed(Duration(milliseconds: settleMs));
          }
          final html =
              (await controller.evaluateJavascript(
                source:
                    'document.documentElement ? document.documentElement.outerHTML : ""',
              ))?.toString() ??
              '';
          final title =
              (await controller.evaluateJavascript(
                source: 'document.title || ""',
              ))?.toString() ??
              '';
          final currentUrl =
              (await controller.evaluateJavascript(
                source: 'window.location.href || ""',
              ))?.toString() ??
              lastUrl;
          onResponseMeta?.call(currentUrl, lastHttpErrorStatus ?? 200);
          if (!completer.isCompleted) {
            completer.complete({
              'ok': html.isNotEmpty,
              'url': currentUrl,
              'html': html,
              'title': title,
            });
          }
        } catch (e) {
          if (!completer.isCompleted) {
            completer.complete({
              'ok': false,
              'url': lastUrl,
              'html': '',
              'title': '',
              'error': e.toString(),
            });
          }
        }
      },
    );

    try {
      await webView.run();
      final result = await completer.future.timeout(
        Duration(milliseconds: timeoutMs + settleMs + 2000),
        onTimeout: () => {'ok': false, 'url': lastUrl, 'html': '', 'title': ''},
      );
      return jsonEncode(result);
    } finally {
      try {
        await webView.dispose();
      } catch (_) {}
    }
  }

  String _validateSameOriginUrl(String url, String site) {
    if (site.isEmpty) {
      throw Exception('fetchViaWebview: plugin site is not configured');
    }
    final targetUri = Uri.tryParse(url);
    final siteUri = Uri.tryParse(site);
    if (targetUri == null || siteUri == null || !targetUri.hasScheme) {
      throw Exception('fetchViaWebview: invalid URL');
    }
    if (targetUri.scheme != 'http' && targetUri.scheme != 'https') {
      throw Exception('fetchViaWebview: unsupported protocol');
    }
    if (targetUri.origin != siteUri.origin) {
      throw Exception(
        'fetchViaWebview: cross-origin URL (${targetUri.origin}) is not allowed for ${siteUri.origin}',
      );
    }
    return targetUri.toString();
  }

  String? _findHeaderIgnoreCase(Map<String, String> headers, String target) {
    final lower = target.toLowerCase();
    String? found;
    headers.forEach((k, v) {
      if (k.toLowerCase() == lower) found = v;
    });
    return found;
  }

  bool _hasHeaderIgnoreCase(Map<String, String> headers, String target) {
    final lower = target.toLowerCase();
    return headers.keys.any((k) => k.toLowerCase() == lower);
  }

  void _removeHeaderIgnoreCase(Map<String, String> headers, String target) {
    final lower = target.toLowerCase();
    headers.removeWhere((k, _) => k.toLowerCase() == lower);
  }

  String? _extractCharset(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return raw.replaceAll('"', '').trim();
  }
}
