import 'package:flutter_js/flutter_js.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_polyfills.dart';

class JsHtmlParser {
  final JavascriptRuntime runtime;
  JsHtmlParser(this.runtime);

  void init() {
    evalJsOrThrow(runtime, r'''
class Parser {
  constructor(cbs = {}, options = {}) {
    this.cbs = cbs || {};
    this.options = options || {};
    this.buffer = '';
  }

  _decodeEntities(str) {
    if (this.options.decodeEntities === false || !str || str.indexOf('&') === -1) {
      return str;
    }
    const named = {
      amp: '&',
      lt: '<',
      gt: '>',
      quot: '"',
      apos: "'",
      '#39': "'",
      nbsp: '\u00A0',
    };
    return str.replace(/&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z0-9#]+);/g, (m, code) => {
      if (named[code] !== undefined) return named[code];
      if (code.startsWith('#x') || code.startsWith('#X')) {
        const cp = parseInt(code.slice(2), 16);
        return Number.isNaN(cp) ? m : String.fromCodePoint(cp);
      }
      if (code.startsWith('#')) {
        const cp = parseInt(code.slice(1), 10);
        return Number.isNaN(cp) ? m : String.fromCodePoint(cp);
      }
      return m;
    });
  }

  _isVoidElement(name) {
    switch (name) {
      case 'area':
      case 'base':
      case 'basefont':
      case 'br':
      case 'col':
      case 'command':
      case 'embed':
      case 'frame':
      case 'hr':
      case 'img':
      case 'input':
      case 'isindex':
      case 'keygen':
      case 'link':
      case 'meta':
      case 'param':
      case 'source':
      case 'track':
      case 'wbr':
        return true;
      default:
        return false;
    }
  }

  _parseAttributes(attrStr) {
    const attrs = {};
    if (!attrStr || !attrStr.trim()) return attrs;
    const regex = /([^\s=\/>"']+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+)))?/g;
    let match;
    const lowerAttr = this.options.lowerCaseAttributeNames !== false;
    while ((match = regex.exec(attrStr)) !== null) {
      const rawKey = match[1];
      const key = lowerAttr ? rawKey.toLowerCase() : rawKey;
      const rawVal = match[2] !== undefined
        ? match[2]
        : (match[3] !== undefined ? match[3] : (match[4] !== undefined ? match[4] : ''));
      const val = this._decodeEntities(rawVal);
      attrs[key] = val;
      if (this.cbs.onattribute) {
        this.cbs.onattribute(key, val);
      }
    }
    return attrs;
  }

  write(html) {
    this.buffer += String(html ?? '');
    this._parse(false);
  }

  end(chunk) {
    if (chunk !== undefined) {
      this.buffer += String(chunk);
    }
    this._parse(true);
    if (this.cbs.onend) {
      this.cbs.onend();
    }
    this.buffer = '';
  }

  parseComplete(html) {
    this.buffer = '';
    this.end(html);
  }

  _parse(isEnd) {
    const buf = this.buffer;
    const len = buf.length;
    const lowerTags = this.options.lowerCaseTags !== false;
    let i = 0;

    while (i < len) {
      const lt = buf.indexOf('<', i);
      if (lt === -1) {
        if (isEnd && i < len && this.cbs.ontext) {
          this.cbs.ontext(this._decodeEntities(buf.slice(i)));
        }
        this.buffer = isEnd ? '' : buf.slice(i);
        return;
      }

      if (lt > i && this.cbs.ontext) {
        this.cbs.ontext(this._decodeEntities(buf.slice(i, lt)));
      }

      if (buf.startsWith('<!--', lt)) {
        const endComment = buf.indexOf('-->', lt + 4);
        if (endComment === -1) {
          this.buffer = isEnd ? '' : buf.slice(lt);
          return;
        }
        if (this.cbs.oncomment) {
          this.cbs.oncomment(buf.slice(lt + 4, endComment));
        }
        i = endComment + 3;
        continue;
      }

      if (buf.startsWith('<!', lt) || buf.startsWith('<?', lt)) {
        const gt = buf.indexOf('>', lt + 2);
        if (gt === -1) {
          this.buffer = isEnd ? '' : buf.slice(lt);
          return;
        }
        i = gt + 1;
        continue;
      }

      let gt = -1;
      let quote = null;
      for (let j = lt + 1; j < len; j++) {
        const ch = buf[j];
        if (quote) {
          if (ch === quote) quote = null;
        } else if (ch === '"' || ch === "'") {
          quote = ch;
        } else if (ch === '>') {
          gt = j;
          break;
        }
      }

      if (gt === -1) {
        this.buffer = isEnd ? '' : buf.slice(lt);
        return;
      }

      const rawTag = buf.slice(lt + 1, gt).trim();
      i = gt + 1;
      if (!rawTag) continue;

      if (rawTag.startsWith('/')) {
        const closeMatch = rawTag.slice(1).trim().match(/^([^\s/>]+)/);
        if (closeMatch) {
          const closeName = lowerTags
            ? closeMatch[1].toLowerCase()
            : closeMatch[1];
          if (this.cbs.onclosetag) {
            this.cbs.onclosetag(closeName);
          }
        }
        continue;
      }

      const selfClosing = rawTag.endsWith('/');
      const body = selfClosing ? rawTag.slice(0, -1).trim() : rawTag;
      const spaceIdx = body.search(/\s/);
      const rawName = spaceIdx === -1 ? body : body.slice(0, spaceIdx);
      const attrPart = spaceIdx === -1 ? '' : body.slice(spaceIdx + 1);
      const tagName = lowerTags ? rawName.toLowerCase() : rawName;

      if (this.cbs.onopentagname) {
        this.cbs.onopentagname(tagName);
      }
      const attrs = this._parseAttributes(attrPart);
      if (this.cbs.onopentag) {
        this.cbs.onopentag(tagName, attrs);
      }

      const lower = tagName.toLowerCase();
      if (selfClosing || this._isVoidElement(lower)) {
        if (this.cbs.onclosetag) {
          this.cbs.onclosetag(tagName);
        }
        continue;
      }

      if (lower === 'script' || lower === 'style') {
        const endRe = new RegExp('</' + lower + '\\s*>', 'i');
        const rest = buf.slice(i);
        const endMatch = endRe.exec(rest);
        if (!endMatch) {
          if (isEnd && rest && this.cbs.ontext) {
            this.cbs.ontext(rest);
          }
          this.buffer = isEnd ? '' : buf.slice(lt);
          return;
        }
        const rawContent = rest.slice(0, endMatch.index);
        if (rawContent && this.cbs.ontext) {
          this.cbs.ontext(rawContent);
        }
        if (this.cbs.onclosetag) {
          this.cbs.onclosetag(tagName);
        }
        i += endMatch.index + endMatch[0].length;
      }
    }

    this.buffer = '';
  }
}
globalThis.Parser = Parser;
''', 'htmlparser2');
  }
}
