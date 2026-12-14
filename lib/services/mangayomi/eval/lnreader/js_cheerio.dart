import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:zenbu/services/mangayomi/eval/lnreader/js_polyfills.dart';
import 'package:zenbu/services/mangayomi/utils/extensions/dom_extensions.dart';

class JsCheerio {
  final JavascriptRuntime runtime;
  final Map<int, Element?> _elements = {};
  int _elementKey = 0;

  JsCheerio(this.runtime);

  int _registerElement(Element? el) {
    if (el == null) return 0;
    if (_elements.length > 5000) {
      _elements.clear();
      _elementKey = 0;
    }
    _elementKey++;
    _elements[_elementKey] = el;
    return _elementKey;
  }

  List<Element> _selectElements(Element el, String selector) {
    if (selector.trim().isEmpty) return const [];
    try {
      return el.select(selector) ?? const [];
    } catch (_) {
      try {
        return el.querySelectorAll(selector);
      } catch (_) {
        return const [];
      }
    }
  }

  void init() {
    runtime.onMessage('load', (dynamic args) {
      final list = args is List ? args : jsonDecode(args.toString()) as List;
      final html = list.isNotEmpty ? (list[0]?.toString() ?? '') : '';
      final doc = parse(html);
      return _registerElement(doc.body);
    });

    runtime.onMessage('elements_text', (dynamic args) {
      final keys = (args is List ? args : jsonDecode(args.toString()) as List)
          .map((e) => int.parse(e.toString()))
          .toList();
      final buffer = StringBuffer();
      for (var i = 0; i < keys.length; i++) {
        final el = _elements[keys[i]];
        if (el != null) {
          if (buffer.isNotEmpty) buffer.write('\n');
          buffer.write(el.text);
        }
      }
      return buffer.toString();
    });

    runtime.onMessage('elements_find', (dynamic args) {
      final List parsed = args is List ? args : jsonDecode(args.toString());
      final keys = (parsed[0] as List)
          .map((e) => int.parse(e.toString()))
          .toList();
      final selector = parsed[1]?.toString() ?? '';
      final List<int> resultKeys = [];
      for (final key in keys) {
        final el = _elements[key];
        if (el != null) {
          for (final match in _selectElements(el, selector)) {
            resultKeys.add(_registerElement(match));
          }
        }
      }
      return jsonEncode(resultKeys);
    });

    runtime.onMessage('elements_children', (dynamic args) {
      final keys = (args is List ? args : jsonDecode(args.toString()) as List)
          .map((e) => int.parse(e.toString()))
          .toList();
      final List<int> resultKeys = [];
      for (final key in keys) {
        final el = _elements[key];
        if (el != null) {
          for (final child in el.children) {
            resultKeys.add(_registerElement(child));
          }
        }
      }
      return jsonEncode(resultKeys);
    });

    runtime.onMessage('element_call', (dynamic args) {
      final parsed = args is List ? args : jsonDecode(args.toString()) as List;
      final method = parsed[0] as String;
      final key = parsed[1] is int
          ? parsed[1] as int
          : int.tryParse(parsed[1].toString()) ?? 0;
      final element = _elements[key];

      if (element == null) return null;

      final methodArgs = parsed.length > 2 ? parsed[2] : const [];
      dynamic result;

      switch (method) {
        case 'text':
          result = element.text;
          break;
        case 'setText':
          element.text = methodArgs[0]?.toString() ?? '';
          break;
        case 'html':
        case 'innerHtml':
          result = element.innerHtml;
          break;
        case 'setHtml':
          element.innerHtml = methodArgs[0]?.toString() ?? '';
          break;
        case 'outerHtml':
          result = element.outerHtml;
          break;
        case 'addClass':
          element.classes.add(methodArgs[0].toString());
          break;
        case 'removeClass':
          element.classes.remove(methodArgs[0].toString());
          break;
        case 'hasClass':
          result = element.classes.contains(methodArgs[0].toString());
          break;
        case 'attr':
          result = element.attributes[methodArgs[0].toString()] ?? '';
          break;
        case 'setAttr':
          element.attributes[methodArgs[0].toString()] =
              methodArgs[1]?.toString() ?? '';
          break;
        case 'removeAttr':
          element.attributes.remove(methodArgs[0].toString());
          break;
        case 'val':
          result = element.attributes['value'] ?? '';
          break;
        case 'setVal':
          element.attributes['value'] = methodArgs[0]?.toString() ?? '';
          break;
        case 'children':
          result = jsonEncode([
            for (final child in element.children) _registerElement(child),
          ]);
          break;
        case 'parent':
          final parent = element.parent;
          if (parent != null) result = _registerElement(parent);
          break;
        case 'closest':
          final selector = methodArgs[0]?.toString() ?? '';
          Element? cur = element;
          while (cur != null) {
            final parent = cur.parent;
            if (parent != null &&
                _selectElements(parent, selector).contains(cur)) {
              result = _registerElement(cur);
              break;
            }
            cur = parent;
          }
          break;
        case 'siblings':
          final selector = methodArgs.isNotEmpty
              ? (methodArgs[0]?.toString() ?? '')
              : '';
          final parent = element.parent;
          final list = <int>[];
          if (parent != null) {
            final allowed = selector.isNotEmpty
                ? _selectElements(parent, selector).toSet()
                : null;
            for (final child in parent.children) {
              if (!identical(child, element) &&
                  (allowed == null || allowed.contains(child))) {
                list.add(_registerElement(child));
              }
            }
          }
          result = jsonEncode(list);
          break;
        case 'isSelector':
          final selector = methodArgs[0]?.toString() ?? '';
          final parent = element.parent;
          result =
              parent != null &&
              _selectElements(parent, selector).contains(element);
          break;
        case 'find':
          final selector = methodArgs[0]?.toString() ?? '';
          result = jsonEncode([
            for (final el in _selectElements(element, selector))
              _registerElement(el),
          ]);
          break;
        case 'first':
          if (element.children.isNotEmpty) {
            result = _registerElement(element.children.first);
          }
          break;
        case 'last':
          if (element.children.isNotEmpty) {
            result = _registerElement(element.children.last);
          }
          break;
        case 'next':
          final next = element.nextElementSibling;
          if (next != null) result = _registerElement(next);
          break;
        case 'prev':
          final prev = element.previousElementSibling;
          if (prev != null) result = _registerElement(prev);
          break;
        case 'append':
          final htmlToAppend = methodArgs[0]?.toString() ?? '';
          final newNodes = parse(htmlToAppend).body?.children ?? [];
          for (final node in newNodes) {
            element.append(node);
          }
          break;
        case 'prepend':
          final htmlToPrepend = methodArgs[0]?.toString() ?? '';
          final newNodes = parse(htmlToPrepend).body?.children ?? [];
          for (final node in newNodes.reversed) {
            element.insertBefore(node, element.firstChild);
          }
          break;
        case 'clone':
          result = _registerElement(element.clone(true));
          break;
        case 'empty':
          element.children.clear();
          element.text = '';
          break;
        case 'remove':
          element.remove();
          break;
        case 'tagName':
          result = element.localName ?? '';
          break;
        case 'attribs':
          result = jsonEncode(
            element.attributes.map((k, v) => MapEntry(k.toString(), v)),
          );
          break;
      }

      return result;
    });

    evalJsOrThrow(runtime, r'''
class Element {
  constructor(key) {
    this._key = key;
  }

  _call(method, args = []) {
    return sendMessage("element_call", JSON.stringify([method, this._key, args]));
  }

  get type() { return "tag"; }
  get tagName() { return this._call("tagName") || ""; }
  get name() { return this.tagName; }
  get attribs() { return JSON.parse(this._call("attribs") || "{}"); }

  text(value) {
    if (value !== undefined) { this._call("setText", [value]); return this; }
    return this._call("text") || "";
  }
  html(value) {
    if (value !== undefined) { this._call("setHtml", [value]); return this; }
    return this._call("html") || "";
  }
  outerHtml() { return this._call("outerHtml") || ""; }
  val(value) {
    if (value !== undefined) { this._call("setVal", [value]); return this; }
    return this._call("val") || "";
  }
  attr(name, value) {
    if (value !== undefined) { this._call("setAttr", [name, value]); return this; }
    return this._call("attr", [name]);
  }
  prop(name) { return this.attr(name); }
  data(name) {
    if (name === undefined) return {};
    return this.attr("data-" + name);
  }
  hasClass(cls) { return !!this._call("hasClass", [cls]); }
  is(selector) { return !!this._call("isSelector", [selector]); }

  addClass(cls) { this._call("addClass", [cls]); return this; }
  removeClass(cls) { this._call("removeClass", [cls]); return this; }
  setAttr(name, value) { this._call("setAttr", [name, value]); return this; }
  removeAttr(name) { this._call("removeAttr", [name]); return this; }
  setVal(value) { this._call("setVal", [value]); return this; }

  append(html) { this._call("append", [html]); return this; }
  prepend(html) { this._call("prepend", [html]); return this; }
  clone() {
    const k = this._call("clone");
    return k ? new Element(k) : new Stub();
  }
  empty() { this._call("empty"); return this; }
  remove() { this._call("remove"); return this; }

  children() {
    const keys = JSON.parse(this._call("children") || "[]");
    return new ElementCollection(keys.map(k => new Element(k)));
  }

  find(selector) {
    const keys = JSON.parse(this._call("find", [selector]) || "[]");
    return new ElementCollection(keys.map(k => new Element(k)));
  }

  closest(selector) {
    const k = this._call("closest", [selector]);
    return new ElementCollection(k ? [new Element(k)] : []);
  }

  siblings(selector) {
    const keys = JSON.parse(this._call("siblings", selector ? [selector] : []) || "[]");
    return new ElementCollection(keys.map(k => new Element(k)));
  }

  parent() {
    const res = this._call("parent");
    return res ? new ElementCollection([new Element(res)]) : new ElementCollection([]);
  }

  next() {
    const res = this._call("next");
    return res ? new ElementCollection([new Element(res)]) : new ElementCollection([]);
  }

  prev() {
    const res = this._call("prev");
    return res ? new ElementCollection([new Element(res)]) : new ElementCollection([]);
  }

  first() {
    const res = this._call("first");
    return res ? new ElementCollection([new Element(res)]) : new ElementCollection([]);
  }

  last() {
    const res = this._call("last");
    return res ? new ElementCollection([new Element(res)]) : new ElementCollection([]);
  }
}

class ElementCollection {
  constructor(elements) {
    this.elements = elements || [];
  }

  get length() {
    return this.elements.length;
  }

  text(value) {
    if (value !== undefined) {
      this.elements.forEach(el => { if (el && el.text) el.text(value); });
      return this;
    }
    if (this.elements.length === 0) return "";
    if (this.elements.length === 1) return this.elements[0].text();
    const keys = this.elements.filter(el => el && el._key).map(el => el._key);
    return sendMessage("elements_text", JSON.stringify(keys)) ?? "";
  }

  html(value) {
    if (value !== undefined) {
      this.elements.forEach(el => { if (el && el.html) el.html(value); });
      return this;
    }
    return this.elements[0] ? this.elements[0].html() : "";
  }

  outerHtml() {
    return this.elements[0] ? this.elements[0].outerHtml() : "";
  }

  attr(name, value) {
    if (value !== undefined) {
      this.elements.forEach(el => { if (el && el.setAttr) el.setAttr(name, value); });
      return this;
    }
    return this.elements[0] ? this.elements[0].attr(name) : "";
  }

  prop(name) { return this.attr(name); }
  data(name) { return this.elements[0] ? this.elements[0].data(name) : ""; }
  val(value) {
    if (value !== undefined) {
      this.elements.forEach(el => { if (el && el.setVal) el.setVal(value); });
      return this;
    }
    return this.elements[0] ? this.elements[0].val() : "";
  }

  hasClass(cls) {
    return this.elements.some(el => el && el.hasClass && el.hasClass(cls));
  }

  is(selector) {
    if (typeof selector === "function") {
      return this.elements.some((el, i) => selector.call(el, i, el));
    }
    return this.elements.some(el => el && el.is && el.is(selector));
  }

  each(fn) {
    for (let i = 0; i < this.elements.length; i++) {
      if (fn.call(this.elements[i], i, this.elements[i]) === false) break;
    }
    return this;
  }

  eq(index) {
    const idx = index < 0 ? this.elements.length + index : index;
    const el = this.elements[idx];
    return new ElementCollection(el ? [el] : []);
  }

  slice(start, end) {
    return new ElementCollection(this.elements.slice(start, end));
  }

  map(fn) {
    const out = [];
    for (let i = 0; i < this.elements.length; i++) {
      const val = fn.call(this.elements[i], i, this.elements[i]);
      if (val !== undefined && val !== null) out.push(val);
    }
    return new ElementCollection(out);
  }

  filter(selectorOrFn) {
    if (typeof selectorOrFn === "string") {
      return new ElementCollection(this.elements.filter(el => el && el.is && el.is(selectorOrFn)));
    }
    return new ElementCollection(this.elements.filter(function (el, i) {
      try {
        return selectorOrFn.call(el, i, el);
      } catch (_) {
        return false;
      }
    }));
  }

  not(selectorOrFn) {
    if (typeof selectorOrFn === "string") {
      return new ElementCollection(this.elements.filter(el => !(el && el.is && el.is(selectorOrFn))));
    }
    if (typeof selectorOrFn === "function") {
      return new ElementCollection(this.elements.filter((el, i) => !selectorOrFn.call(el, i, el)));
    }
    return this;
  }

  addClass(cls) { this.elements.forEach(el => el.addClass(cls)); return this; }
  removeClass(cls) { this.elements.forEach(el => el.removeClass(cls)); return this; }
  setAttr(name, value) { this.elements.forEach(el => el.setAttr(name, value)); return this; }
  removeAttr(name) { this.elements.forEach(el => el.removeAttr(name)); return this; }
  setVal(value) { this.elements.forEach(el => el.setVal(value)); return this; }

  append(html) { this.elements.forEach(el => el.append(html)); return this; }
  prepend(html) { this.elements.forEach(el => el.prepend(html)); return this; }
  clone() {
    return new ElementCollection(this.elements.map(el => (el && el.clone) ? el.clone() : el));
  }
  empty() { this.elements.forEach(el => el.empty()); return this; }
  remove() { this.elements.forEach(el => el.remove()); return this; }

  find(selector) {
    if (this.elements.length === 0) return new ElementCollection([]);
    if (this.elements.length === 1) return this.elements[0].find(selector);
    const keys = this.elements.filter(el => el && el._key).map(el => el._key);
    const resultKeys = JSON.parse(sendMessage("elements_find", JSON.stringify([keys, selector])) || "[]");
    return new ElementCollection(resultKeys.map(k => new Element(k)));
  }

  children() {
    if (this.elements.length === 0) return new ElementCollection([]);
    if (this.elements.length === 1) return this.elements[0].children();
    const keys = this.elements.filter(el => el && el._key).map(el => el._key);
    const resultKeys = JSON.parse(sendMessage("elements_children", JSON.stringify(keys)) || "[]");
    return new ElementCollection(resultKeys.map(k => new Element(k)));
  }

  contents() {
    return this.children();
  }

  closest(selector) {
    const out = [];
    for (const el of this.elements) {
      if (el && el.closest) {
        const res = el.closest(selector);
        if (res && res.elements.length) out.push(res.elements[0]);
      }
    }
    return new ElementCollection(out);
  }

  siblings(selector) {
    const out = [];
    for (const el of this.elements) {
      if (el && el.siblings) {
        out.push(...el.siblings(selector).elements);
      }
    }
    return new ElementCollection(out);
  }

  parent() {
    const parents = [];
    for (const el of this.elements) {
      const k = el._call("parent");
      if (k) parents.push(new Element(k));
    }
    return new ElementCollection(parents);
  }

  next() {
    const nextEls = [];
    for (const el of this.elements) {
      const k = el._call("next");
      if (k) nextEls.push(new Element(k));
    }
    return new ElementCollection(nextEls);
  }

  prev() {
    const prevEls = [];
    for (const el of this.elements) {
      const k = el._call("prev");
      if (k) prevEls.push(new Element(k));
    }
    return new ElementCollection(prevEls);
  }

  first() { return this.eq(0); }
  last() { return this.eq(-1); }

  get(index) {
    if (index === undefined) return this.elements;
    const idx = index < 0 ? this.elements.length + index : index;
    return this.elements[idx] || new Stub();
  }

  toArray() {
    return this.elements;
  }

  [Symbol.iterator]() {
    return this.elements[Symbol.iterator]();
  }
}

class Stub {
  get length() { return 0; }
  text() { return ""; }
  html() { return ""; }
  outerHtml() { return ""; }
  val() { return ""; }
  attr() { return ""; }
  hasClass() { return false; }
}

function load(html) {
  const rootKey = sendMessage("load", JSON.stringify([html]));
  const root = new Element(rootKey);

  const $ = function(input, context) {
    if (context !== undefined) {
      return $(context).find(input);
    }
    if (input instanceof ElementCollection) {
      return input;
    } else if (input instanceof Element) {
      return new ElementCollection([input]);
    } else if (typeof input === "string") {
      const trimmed = input.trim();
      if (trimmed.startsWith("<")) {
        const fragKey = sendMessage("load", JSON.stringify([input]));
        return new Element(fragKey).children();
      }
      return root.find(input);
    } else if (input && input._key) {
      return new ElementCollection([new Element(input._key)]);
    } else {
      return new ElementCollection([]);
    }
  };

  $.html = function(target) {
    if (target !== undefined) return $(target).outerHtml();
    return root.html();
  };
  $.text = function(target) {
    return target !== undefined ? $(target).text() : root.text();
  };
  $.root = function() { return new ElementCollection([root]); };
  $.Element = Element;
  $.Collection = ElementCollection;

  return $;
}
''', 'cheerio');
  }

  void dispose() {
    if (_elements.isEmpty) return;
    _elements.clear();
    _elementKey = 0;
  }
}
