import 'dart:convert';
import 'package:encrypt/encrypt.dart' as encrypt_pkg;
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_polyfills.dart';

class JsLibs {
  final JavascriptRuntime runtime;
  JsLibs(this.runtime);

  void init() {
    runtime.onMessage('log', (dynamic args) {
      if (kDebugMode) {
        final msg = args is List && args.isNotEmpty ? args[0] : args;
        debugPrint('[LNReader JS] $msg');
      }
      return null;
    });
    runtime.onMessage('urlencode', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      return Uri.encodeComponent(
        list.isNotEmpty ? (list[0]?.toString() ?? '') : '',
      );
    });
    runtime.onMessage('urldecode', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      return Uri.decodeComponent(
        list.isNotEmpty ? (list[0]?.toString() ?? '') : '',
      );
    });
    runtime.onMessage('ln_aes_gcm', (dynamic args) {
      final parsed = args is List ? args : jsonDecode(args.toString()) as List;
      final op = parsed[0]?.toString() ?? 'decrypt';
      final key = base64Decode(parsed[1]?.toString() ?? '');
      final nonce = base64Decode(parsed[2]?.toString() ?? '');
      final data = base64Decode(parsed[3]?.toString() ?? '');
      final aadStr = parsed.length > 4 ? parsed[4]?.toString() : null;
      final aad = (aadStr != null && aadStr.isNotEmpty)
          ? base64Decode(aadStr)
          : null;

      final cipher = encrypt_pkg.AES(
        encrypt_pkg.Key(Uint8List.fromList(key)),
        mode: encrypt_pkg.AESMode.gcm,
      );
      if (op == 'encrypt') {
        final out = cipher.encrypt(
          Uint8List.fromList(data),
          iv: encrypt_pkg.IV(Uint8List.fromList(nonce)),
          associatedData: aad != null ? Uint8List.fromList(aad) : null,
        );
        return base64Encode(out.bytes);
      }
      final out = cipher.decrypt(
        encrypt_pkg.Encrypted(Uint8List.fromList(data)),
        iv: encrypt_pkg.IV(Uint8List.fromList(nonce)),
        associatedData: aad != null ? Uint8List.fromList(aad) : null,
      );
      return base64Encode(out);
    });

    evalJsOrThrow(runtime, r'''
console.log = function () {
  const parts = Array.prototype.slice.call(arguments).map(m =>
    typeof m === 'object' ? JSON.stringify(m) : String(m ?? '')
  );
  sendMessage('log', JSON.stringify([parts.join(' ')]));
};
console.warn = console.log;
console.error = console.log;

String.prototype.substringAfter = function(pattern) {
  const startIndex = this.indexOf(pattern);
  if (startIndex === -1) return this.substring(0);
  return this.substring(startIndex + pattern.length);
};

String.prototype.substringAfterLast = function(pattern) {
  return this.split(pattern).pop();
};

String.prototype.substringBefore = function(pattern) {
  const endIndex = this.indexOf(pattern);
  if (endIndex === -1) return this.substring(0);
  return this.substring(0, endIndex);
};

String.prototype.substringBeforeLast = function(pattern) {
  const endIndex = this.lastIndexOf(pattern);
  if (endIndex === -1) return this.substring(0);
  return this.substring(0, endIndex);
};

String.prototype.substringBetween = function(left, right) {
  const index = this.indexOf(left);
  if (index === -1) return '';
  const leftIndex = index + left.length;
  const rightIndex = this.indexOf(right, leftIndex);
  if (rightIndex === -1) return '';
  return this.substring(leftIndex, rightIndex);
};

const urlencode = (str) => sendMessage('urlencode', JSON.stringify([str]));
const urldecode = (str) => sendMessage('urldecode', JSON.stringify([str]));

const isUrlAbsolute = (url) => {
  if (url) {
    if (url.indexOf('//') === 0) return true;
    if (url.indexOf('://') === -1) return false;
    if (url.indexOf('.') === -1) return false;
    if (url.indexOf('/') === -1) return false;
    if (url.indexOf(':') > url.indexOf('/')) return false;
    if (url.indexOf('://') < url.indexOf('.')) return true;
  }
  return false;
};

const NovelStatus = {
  Unknown: 'Unknown',
  Ongoing: 'Ongoing',
  Completed: 'Completed',
  Licensed: 'Licensed',
  PublishingFinished: 'Publishing Finished',
  Cancelled: 'Cancelled',
  OnHiatus: 'On Hiatus',
  STUB: 'STUB',
  Inactive: 'Inactive',
};

const FilterTypes = {
  TextInput: 'Text',
  Picker: 'Picker',
  CheckboxGroup: 'Checkbox',
  Switch: 'Switch',
  ExcludableCheckboxGroup: 'XCheckbox',
  MultiText: 'MultiText',
};

const isPickerValue = (val) => typeof val === 'string' || typeof val === 'number';
const isCheckboxValue = (val) => Array.isArray(val);
const isSwitchValue = (val) => typeof val === 'boolean';
const isTextValue = (val) => typeof val === 'string';
const isXCheckboxValue = (val) => !!val && typeof val === 'object' && !Array.isArray(val);

const PluginError = {
  Captcha: 'Captcha error, please open in webview',
  Cloudflare: 'Cloudflare is blocking requests. Try again later.',
  RateLimited: 'Too many requests (429). Please try again later.',
  NotFound: 'Content not found (404), it may have been removed from this source.',
  NovelNotFound: 'Novel not found (404), it may have been removed from this source.',
  ChapterNotFound: 'Chapter not found (404), it may have been removed from this source.',
  AuthRequired: 'Authentication required. Please log in via WebView.',
  EmptyContent: 'No readable content was found.',
  InvalidResponse: 'Invalid response from source.',
  NetworkError: 'Could not reach site, please try to open in webview.',
};

const _PLUGIN_ERROR_CODES = Object.keys(PluginError).map(k => PluginError[k]);
const _STATUS_TO_CODE = {
  401: PluginError.AuthRequired,
  403: PluginError.Cloudflare,
  404: PluginError.NotFound,
  429: PluginError.RateLimited,
  503: PluginError.Cloudflare,
};
const _CHALLENGE_TITLES = [
  'bot verification',
  'you are being redirected...',
  'un instant...',
  'one moment...',
  'just a moment...',
  'redirecting...',
  'attention required! | cloudflare',
];
const _APP_STORE_URL_REGEX = /^https?:\/\/(?:play\.google\.com|apps\.apple\.com)(?:[/?#]|$)/i;

function _isAppStoreRedirect(url) {
  return Boolean(url && _APP_STORE_URL_REGEX.test(url));
}

function _getHostnameBase(url) {
  const match = String(url || '').match(/^https?:\/\/([^/?#]+)/i);
  const host = (match ? match[1] : '').toLowerCase().replace(/^www\./, '');
  if (!host) return '';
  const parts = host.split('.');
  if (parts.length > 1) parts.pop();
  return parts.join('.');
}

function createPluginError(code, options) {
  const message = (options && options.message) || code;
  const error = new Error(message);
  error.name = 'PluginError';
  error.code = code;
  if (options && options.status !== undefined) error.status = options.status;
  if (options && options.url) error.url = options.url;
  return error;
}

function httpError(status, message, url) {
  const code = _STATUS_TO_CODE[status] || PluginError.NetworkError;
  const fallbackMessage =
    code === PluginError.NetworkError && status
      ? 'Could not reach site (' + status + '), please try to open in webview.'
      : code;
  return createPluginError(code, {
    status: status,
    message: message || fallbackMessage,
    url: url,
  });
}

function checkResponse(response, options) {
  if (response.ok || (options && options.search && response.status === 404)) {
    return response;
  }
  if (response.status === 404 && options && options.notFoundCode) {
    throw createPluginError(options.notFoundCode, {
      status: response.status,
      message: options.message,
      url: response.url || undefined,
    });
  }
  throw httpError(response.status, options && options.message, response.url || undefined);
}

function isChallengeHtml(html, requestUrl, responseUrl) {
  if (_isAppStoreRedirect(responseUrl)) return false;
  if (requestUrl && responseUrl) {
    const reqHost = _getHostnameBase(requestUrl);
    const resHost = _getHostnameBase(responseUrl);
    if (reqHost && resHost && reqHost !== resHost) return true;
  }
  const titleMatch = String(html || '').match(/<title[^>]*>([^<]*)<\/title>/i);
  const title = titleMatch ? titleMatch[1].trim().toLowerCase() : '';
  if (!title) return false;
  return _CHALLENGE_TITLES.indexOf(title) !== -1 || /\bcloudflare\b/i.test(title);
}

function assertNoChallenge(html, requestUrl, responseUrl, message) {
  if (_isAppStoreRedirect(responseUrl)) {
    throw createPluginError(PluginError.InvalidResponse, {
      message: message || 'Site redirected to an app store; content is unavailable on the web.',
      url: responseUrl,
    });
  }
  if (isChallengeHtml(html, requestUrl, responseUrl)) {
    throw createPluginError(PluginError.Captcha, {
      status: 403,
      message: message,
      url: responseUrl || requestUrl,
    });
  }
}

function isPluginError(error) {
  if (!(error instanceof Error)) return false;
  return typeof error.code === 'string' && _PLUGIN_ERROR_CODES.indexOf(error.code) !== -1;
}

const utf8ToBytes = (str) => new TextEncoder().encode(str);
const bytesToUtf8 = (bytes) => new TextDecoder('utf-8').decode(bytes);

function gcm(key, nonce, aad) {
  const keyB64 = globalThis._bytesToBase64(key);
  const nonceB64 = globalThis._bytesToBase64(nonce);
  const aadB64 = aad ? globalThis._bytesToBase64(aad) : '';
  return {
    encrypt: (plaintext) => {
      const ptB64 = globalThis._bytesToBase64(plaintext);
      const outB64 = sendMessage('ln_aes_gcm', JSON.stringify(['encrypt', keyB64, nonceB64, ptB64, aadB64]));
      return globalThis._base64ToBytes(outB64);
    },
    decrypt: (ciphertext) => {
      const ctB64 = globalThis._bytesToBase64(ciphertext);
      const outB64 = sendMessage('ln_aes_gcm', JSON.stringify(['decrypt', keyB64, nonceB64, ctB64, aadB64]));
      return globalThis._base64ToBytes(outB64);
    },
  };
}
''', 'libs');
  }
}
