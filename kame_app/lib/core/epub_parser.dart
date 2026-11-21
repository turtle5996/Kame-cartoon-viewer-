import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'navigation.dart';
import 'text_decoder.dart';

const int maxEpubEntries = 50000;
const int maxEpubItemBytes = 100 * 1024 * 1024;
const int maxEpubXmlBytes = 16 * 1024 * 1024;

class EpubParsedPage {
  final String name;
  final String kind;
  final String zipPath;
  final int? textSegmentIndex;

  const EpubParsedPage({
    required this.name,
    required this.kind,
    required this.zipPath,
    this.textSegmentIndex,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind,
        'zip': zipPath,
        if (textSegmentIndex != null) 'seg': textSegmentIndex,
      };
}

bool _isSupportedImageExt(String path) {
  final ext = p.extension(path).toLowerCase();
  return const {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'}
      .contains(ext);
}

bool _isHtmlPathOrMime(String path, String mediaType) {
  final mt = mediaType.toLowerCase();
  if (mt.contains('html') ||
      mt == 'application/xml' ||
      mt == 'text/xml') {
    return true;
  }
  final ext = p.extension(path).toLowerCase();
  return const {'.xhtml', '.html', '.htm', '.xml'}.contains(ext);
}

String _normalizeZipPath(String raw) {
  final clean = raw.replaceAll('\\', '/');
  final parts = <String>[];
  for (final seg in clean.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

int? _hexVal(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30;
  if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10;
  if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10;
  return null;
}

String _percentDecode(String input) {
  final bytes = utf8.encode(input);
  final out = <int>[];
  var i = 0;
  while (i < bytes.length) {
    if (bytes[i] == 0x25 && i + 2 < bytes.length) {
      final hi = _hexVal(bytes[i + 1]);
      final lo = _hexVal(bytes[i + 2]);
      if (hi != null && lo != null) {
        out.add((hi << 4) | lo);
        i += 3;
        continue;
      }
    }
    out.add(bytes[i]);
    i += 1;
  }
  return utf8.decode(out, allowMalformed: true);
}

String _resolveHref(String baseDir, String href) {
  final withoutFrag = href.split('#').first;
  final withoutQuery = withoutFrag.split('?').first;
  final decoded = _percentDecode(withoutQuery.trim());
  if (decoded.startsWith('/') || baseDir.isEmpty) {
    return _normalizeZipPath(decoded);
  }
  return _normalizeZipPath('$baseDir/$decoded');
}

String _parentDir(String path) {
  final idx = path.lastIndexOf('/');
  return idx < 0 ? '' : path.substring(0, idx);
}

String _fileStemLabel(String path) {
  final clean = path.replaceAll('\\', '/');
  final base = clean.contains('/') ? clean.substring(clean.lastIndexOf('/') + 1) : clean;
  final dot = base.lastIndexOf('.');
  return dot > 0 ? base.substring(0, dot) : base;
}

String _decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  final out = StringBuffer();
  var i = 0;
  while (i < input.length) {
    final amp = input.indexOf('&', i);
    if (amp < 0) {
      out.write(input.substring(i));
      break;
    }
    out.write(input.substring(i, amp));
    final semi = input.indexOf(';', amp + 1);
    if (semi > amp + 1 && semi - amp <= 16) {
      final entity = input.substring(amp + 1, semi);
      final decoded = _resolveEntity(entity);
      if (decoded != null) {
        out.write(decoded);
        i = semi + 1;
        continue;
      }
    }
    out.write('&');
    i = amp + 1;
  }
  return out.toString();
}

String? _resolveEntity(String entity) {
  if (entity.startsWith('#')) {
    final num = entity.substring(1);
    int? code;
    if (num.startsWith('x') || num.startsWith('X')) {
      code = int.tryParse(num.substring(1), radix: 16);
    } else {
      code = int.tryParse(num);
    }
    if (code != null && code > 0 && code <= 0x10FFFF) {
      if (code >= 0xD800 && code <= 0xDFFF) return null;
      return String.fromCharCode(code);
    }
    return null;
  }
  return switch (entity) {
    'amp' => '&',
    'lt' => '<',
    'gt' => '>',
    'quot' => '"',
    'apos' => "'",
    'nbsp' || 'ensp' || 'emsp' || 'thinsp' => ' ',
    'mdash' => '—',
    'ndash' => '–',
    'hellip' => '…',
    'lsquo' => '‘',
    'rsquo' => '’',
    'ldquo' => '“',
    'rdquo' => '”',
    'middot' => '·',
    'bull' => '•',
    'copy' => '©',
    'times' => '×',
    _ => null,
  };
}

class _TagToken {
  final String name;
  final bool closing;
  final bool selfClosing;
  final Map<String, String> attrs;

  const _TagToken({
    required this.name,
    required this.closing,
    required this.selfClosing,
    required this.attrs,
  });
}

String _stripNamespace(String name) {
  final idx = name.lastIndexOf(':');
  return idx < 0 ? name : name.substring(idx + 1);
}

_TagToken? _parseTag(String raw) {
  var trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('!') ||
      trimmed.startsWith('?')) {
    return null;
  }
  var closing = false;
  if (trimmed.startsWith('/')) {
    closing = true;
    trimmed = trimmed.substring(1).trimLeft();
  }
  var selfClosing = false;
  if (!closing && trimmed.endsWith('/')) {
    selfClosing = true;
    trimmed = trimmed.substring(0, trimmed.length - 1).trimRight();
  }
  if (trimmed.isEmpty) return null;
  var nameEnd = 0;
  while (nameEnd < trimmed.length) {
    final c = trimmed.codeUnitAt(nameEnd);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2F) break;
    nameEnd++;
  }
  final rawName = trimmed.substring(0, nameEnd);
  if (rawName.isEmpty) return null;
  final name = _stripNamespace(rawName).toLowerCase();
  final attrs = <String, String>{};
  if (!closing && nameEnd < trimmed.length) {
    var i = nameEnd;
    final len = trimmed.length;
    while (i < len) {
      while (i < len && _isSpace(trimmed.codeUnitAt(i))) {
        i++;
      }
      if (i >= len) break;
      final keyStart = i;
      while (i < len &&
          !_isSpace(trimmed.codeUnitAt(i)) &&
          trimmed.codeUnitAt(i) != 0x3D) {
        i++;
      }
      final rawKey = trimmed.substring(keyStart, i).toLowerCase();
      if (rawKey.isEmpty) {
        i++;
        continue;
      }
      while (i < len && _isSpace(trimmed.codeUnitAt(i))) {
        i++;
      }
      var val = '';
      if (i < len && trimmed.codeUnitAt(i) == 0x3D) {
        i++;
        while (i < len && _isSpace(trimmed.codeUnitAt(i))) {
          i++;
        }
        if (i < len) {
          final q = trimmed.codeUnitAt(i);
          if (q == 0x22 || q == 0x27) {
            i++;
            final valStart = i;
            while (i < len && trimmed.codeUnitAt(i) != q) {
              i++;
            }
            val = _decodeHtmlEntities(trimmed.substring(valStart, i));
            if (i < len) i++;
          } else {
            final valStart = i;
            while (i < len && !_isSpace(trimmed.codeUnitAt(i))) {
              i++;
            }
            val = _decodeHtmlEntities(trimmed.substring(valStart, i));
          }
        }
      }
      attrs[rawKey] = val;
      final localKey = _stripNamespace(rawKey);
      if (localKey != rawKey && !attrs.containsKey(localKey)) {
        attrs[localKey] = val;
      }
    }
  }
  return _TagToken(
    name: name,
    closing: closing,
    selfClosing: selfClosing,
    attrs: attrs,
  );
}

bool _isSpace(int codeUnit) =>
    codeUnit == 0x20 || codeUnit == 0x09 || codeUnit == 0x0A || codeUnit == 0x0D;

class _XmlPiece {
  final bool isTag;
  final String text;
  const _XmlPiece(this.isTag, this.text);
}

List<_XmlPiece> _tokenizeXml(String input) {
  final out = <_XmlPiece>[];
  final len = input.length;
  var i = 0;
  var textStart = 0;
  while (i < len) {
    if (input.codeUnitAt(i) == 0x3C) {
      if (i > textStart) {
        out.add(_XmlPiece(false, input.substring(textStart, i)));
      }
      if (input.startsWith('<!--', i)) {
        final end = input.indexOf('-->', i + 4);
        i = end >= 0 ? end + 3 : len;
        textStart = i;
        continue;
      }
      if (input.startsWith('<![CDATA[', i)) {
        final end = input.indexOf(']]>', i + 9);
        if (end >= 0) {
          out.add(_XmlPiece(false, input.substring(i + 9, end)));
          i = end + 3;
        } else {
          out.add(_XmlPiece(false, input.substring(i + 9)));
          i = len;
        }
        textStart = i;
        continue;
      }
      var j = i + 1;
      int? quote;
      while (j < len) {
        final c = input.codeUnitAt(j);
        if (quote != null) {
          if (c == quote) quote = null;
        } else if (c == 0x22 || c == 0x27) {
          quote = c;
        } else if (c == 0x3E) {
          break;
        }
        j++;
      }
      if (j < len) {
        out.add(_XmlPiece(true, input.substring(i + 1, j)));
        i = j + 1;
        textStart = i;
      } else {
        break;
      }
    } else {
      i++;
    }
  }
  if (textStart < len) {
    out.add(_XmlPiece(false, input.substring(textStart)));
  }
  return out;
}

class _ZipIndex {
  final Map<String, ArchiveFile> exact;
  final Map<String, String> lower;
  final List<String> allNames;

  const _ZipIndex({
    required this.exact,
    required this.lower,
    required this.allNames,
  });

  factory _ZipIndex.fromArchive(Archive archive) {
    if (archive.length > maxEpubEntries) {
      throw StateError('EPUB 파일의 항목이 너무 많습니다');
    }
    final exact = <String, ArchiveFile>{};
    final lower = <String, String>{};
    final allNames = <String>[];
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = file.name;
      final norm = _normalizeZipPath(name);
      exact[name] = file;
      lower.putIfAbsent(norm.toLowerCase(), () => name);
      allNames.add(name);
    }
    return _ZipIndex(exact: exact, lower: lower, allNames: allNames);
  }

  String? resolve(String path) {
    if (exact.containsKey(path)) return path;
    final norm = _normalizeZipPath(path);
    if (exact.containsKey(norm)) return norm;
    return lower[norm.toLowerCase()];
  }

  String readText(String name) {
    final file = exact[name];
    if (file == null) throw StateError('EPUB 항목을 찾을 수 없습니다: $name');
    if (file.size > maxEpubXmlBytes) {
      throw StateError('EPUB 내부 문서 크기가 너무 큽니다');
    }
    final bytes = Uint8List.fromList(file.content);
    if (bytes.length > maxEpubXmlBytes) {
      throw StateError('EPUB 내부 문서 크기 제한 초과');
    }
    return decodeBookText(bytes);
  }
}

bool _hasContentDrm(String xml) {
  var inEncryptedData = false;
  var sawMethod = false;
  var currentObfuscation = false;
  for (final piece in _tokenizeXml(xml)) {
    if (!piece.isTag) continue;
    final tag = _parseTag(piece.text);
    if (tag == null) continue;
    if (tag.name == 'encrypteddata') {
      if (!tag.closing && !tag.selfClosing) {
        inEncryptedData = true;
        sawMethod = false;
        currentObfuscation = false;
      } else if (tag.closing && inEncryptedData) {
        if (!sawMethod || !currentObfuscation) return true;
        inEncryptedData = false;
      }
    } else if (tag.name == 'encryptionmethod' && inEncryptedData && !tag.closing) {
      sawMethod = true;
      final alg = (tag.attrs['algorithm'] ?? '').toLowerCase();
      if (alg == 'http://www.idpf.org/2008/embedding' ||
          alg == 'http://ns.adobe.com/pdf/enc#rc') {
        currentObfuscation = true;
      } else {
        return true;
      }
    }
  }
  return false;
}

String? _findOpfPath(_ZipIndex idx) {
  final container = idx.resolve('META-INF/container.xml');
  if (container != null) {
    try {
      final xml = idx.readText(container);
      for (final piece in _tokenizeXml(xml)) {
        if (!piece.isTag) continue;
        final tag = _parseTag(piece.text);
        if (tag != null && !tag.closing && tag.name == 'rootfile') {
          final fp = tag.attrs['full-path'];
          if (fp != null && fp.isNotEmpty) {
            final resolved = idx.resolve(_percentDecode(fp.trim()));
            if (resolved != null) return resolved;
          }
        }
      }
    } catch (_) {}
  }
  for (final name in idx.allNames) {
    if (name.toLowerCase().endsWith('.opf')) return name;
  }
  return null;
}

class _ManifestItem {
  final String zipPath;
  final String mediaType;
  final String properties;
  const _ManifestItem({
    required this.zipPath,
    required this.mediaType,
    required this.properties,
  });
}

class _OpfData {
  final Map<String, _ManifestItem> manifest;
  final List<String> spine;
  final String? spineToc;
  final String? metaCoverId;
  final String? guideCoverPath;
  const _OpfData({
    required this.manifest,
    required this.spine,
    this.spineToc,
    this.metaCoverId,
    this.guideCoverPath,
  });
}

_OpfData _parseOpf(String xml, String opfDir, _ZipIndex idx) {
  final manifest = <String, _ManifestItem>{};
  final spine = <String>[];
  String? spineToc;
  String? metaCoverId;
  String? guideCoverPath;

  for (final piece in _tokenizeXml(xml)) {
    if (!piece.isTag) continue;
    final tag = _parseTag(piece.text);
    if (tag == null || tag.closing) continue;
    switch (tag.name) {
      case 'item':
        final id = tag.attrs['id'];
        final href = tag.attrs['href'];
        if (id != null && href != null) {
          final resolved = _resolveHref(opfDir, href);
          final zp = idx.resolve(resolved) ?? resolved;
          manifest[id] = _ManifestItem(
            zipPath: zp,
            mediaType: tag.attrs['media-type'] ?? '',
            properties: tag.attrs['properties'] ?? '',
          );
        }
      case 'spine':
        final toc = tag.attrs['toc'];
        if (toc != null && toc.isNotEmpty) spineToc = toc;
      case 'itemref':
        final linear = (tag.attrs['linear'] ?? '').toLowerCase();
        if (linear != 'no') {
          final idref = tag.attrs['idref'];
          if (idref != null && idref.isNotEmpty) spine.add(idref);
        }
      case 'meta':
        final name = tag.attrs['name'];
        final content = tag.attrs['content'];
        if (name != null &&
            name.toLowerCase() == 'cover' &&
            content != null &&
            content.isNotEmpty) {
          metaCoverId ??= content;
        }
      case 'reference':
        final type = tag.attrs['type'];
        final href = tag.attrs['href'];
        if (type != null && type.toLowerCase() == 'cover' && href != null) {
          final resolved = _resolveHref(opfDir, href);
          guideCoverPath ??= idx.resolve(resolved) ?? resolved;
        }
    }
  }
  return _OpfData(
    manifest: manifest,
    spine: spine,
    spineToc: spineToc,
    metaCoverId: metaCoverId,
    guideCoverPath: guideCoverPath,
  );
}

String _cleanInlineText(String input) =>
    input.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');

Map<String, String> _parseNcxLabels(
    String xml, String ncxDir, _ZipIndex idx) {
  final labels = <String, String>{};
  var inNavLabel = false;
  var inText = false;
  final currentLabel = StringBuffer();
  String? pendingLabel;

  for (final piece in _tokenizeXml(xml)) {
    if (piece.isTag) {
      final tag = _parseTag(piece.text);
      if (tag == null) continue;
      switch (tag.name) {
        case 'navlabel':
          if (!tag.closing && !tag.selfClosing) {
            inNavLabel = true;
            currentLabel.clear();
          } else if (tag.closing) {
            inNavLabel = false;
            inText = false;
            final cleaned = _cleanInlineText(currentLabel.toString());
            if (cleaned.isNotEmpty) pendingLabel = cleaned;
          }
        case 'text':
          if (inNavLabel) {
            if (!tag.closing && !tag.selfClosing) {
              inText = true;
            } else if (tag.closing) {
              inText = false;
            }
          }
        case 'content':
          if (!tag.closing) {
            final src = tag.attrs['src'];
            if (pendingLabel != null && src != null) {
              final resolved = _resolveHref(ncxDir, src);
              final zp = idx.resolve(resolved) ?? resolved;
              labels.putIfAbsent(zp, () => pendingLabel!);
              pendingLabel = null;
            }
          }
      }
    } else if (inText) {
      currentLabel.write(_decodeHtmlEntities(piece.text));
    }
  }
  return labels;
}

Map<String, String> _parseNavLabels(
    String xml, String navDir, _ZipIndex idx) {
  final labels = <String, String>{};
  var inNav = false;
  var navDepth = 0;
  String? currentHref;
  final currentLabel = StringBuffer();

  for (final piece in _tokenizeXml(xml)) {
    if (piece.isTag) {
      final tag = _parseTag(piece.text);
      if (tag == null) continue;
      switch (tag.name) {
        case 'nav':
          if (!tag.closing && !tag.selfClosing) {
            if (!inNav) {
              final type = tag.attrs['type'] ?? tag.attrs['epub:type'];
              if (type == null || type.toLowerCase().contains('toc')) {
                inNav = true;
                navDepth = 1;
              }
            } else {
              navDepth++;
            }
          } else if (tag.closing && inNav) {
            navDepth = navDepth > 0 ? navDepth - 1 : 0;
            if (navDepth == 0) inNav = false;
          }
        case 'a':
          if (inNav && !tag.closing && !tag.selfClosing) {
            final href = tag.attrs['href'];
            if (href != null) {
              currentHref = href;
              currentLabel.clear();
            }
          } else if (tag.closing && currentHref != null) {
            final cleaned = _cleanInlineText(currentLabel.toString());
            if (cleaned.isNotEmpty) {
              final resolved = _resolveHref(navDir, currentHref);
              final zp = idx.resolve(resolved) ?? resolved;
              labels.putIfAbsent(zp, () => cleaned);
            }
            currentHref = null;
          }
      }
    } else if (inNav && currentHref != null) {
      currentLabel.write(_decodeHtmlEntities(piece.text));
    }
  }
  return labels;
}

String _normalizeParagraphText(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final outLines = <String>[];
  var blankRun = 0;
  for (final line in normalized.split('\n')) {
    final buf = StringBuffer();
    var prevSpace = false;
    for (final rune in line.runes) {
      if (rune == 0x20 ||
          rune == 0x09 ||
          rune == 0x00A0 ||
          rune == 0x3000) {
        if (!prevSpace) {
          buf.write(' ');
          prevSpace = true;
        }
      } else {
        buf.writeCharCode(rune);
        prevSpace = false;
      }
    }
    final trimmed = buf.toString().trim();
    if (trimmed.isEmpty) {
      if (outLines.isNotEmpty && blankRun == 0) {
        outLines.add('');
        blankRun = 1;
      }
    } else {
      outLines.add(trimmed);
      blankRun = 0;
    }
  }
  while (outLines.isNotEmpty && outLines.last.isEmpty) {
    outLines.removeLast();
  }
  return outLines.join('\n');
}

class _HtmlSegment {
  final bool isImage;
  final String value;
  const _HtmlSegment.text(this.value) : isImage = false;
  const _HtmlSegment.image(this.value) : isImage = true;
}

const _skipTags = {'head', 'script', 'style', 'rt', 'rp', 'noscript'};
const _blockTags = {
  'p',
  'div',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'blockquote',
  'section',
  'article',
  'header',
  'footer',
  'pre',
  'dt',
  'dd',
};

(String?, List<_HtmlSegment>) _extractXhtmlSegments(
  String xml,
  String xhtmlDir,
  _ZipIndex idx,
) {
  final pieces = _tokenizeXml(xml);
  final hasBody = pieces.any((p) {
    if (!p.isTag) return false;
    final tag = _parseTag(p.text);
    return tag != null && !tag.closing && tag.name == 'body';
  });
  final titleBuf = StringBuffer();
  var inTitle = false;
  var inBody = !hasBody;
  var skipDepth = 0;
  final textBuf = StringBuffer();
  final segments = <_HtmlSegment>[];

  void flushText() {
    final cleaned = _normalizeParagraphText(textBuf.toString());
    textBuf.clear();
    if (cleaned.isNotEmpty) {
      segments.add(_HtmlSegment.text(cleaned));
    }
  }

  for (final piece in pieces) {
    if (piece.isTag) {
      final tag = _parseTag(piece.text);
      if (tag == null) continue;
      if (tag.name == 'title') {
        if (!tag.closing && !tag.selfClosing) {
          inTitle = true;
          titleBuf.clear();
        } else if (tag.closing) {
          inTitle = false;
        }
        continue;
      }
      if (hasBody && tag.name == 'body') {
        if (!tag.closing && !tag.selfClosing) {
          inBody = true;
        } else if (tag.closing) {
          inBody = false;
        }
        continue;
      }
      if (!inBody) continue;
      if (_skipTags.contains(tag.name)) {
        if (!tag.closing && !tag.selfClosing) {
          skipDepth++;
        } else if (tag.closing && skipDepth > 0) {
          skipDepth--;
        }
        continue;
      }
      if (skipDepth > 0) continue;
      if ((tag.name == 'img' || tag.name == 'image') && !tag.closing) {
        final rawSrc =
            tag.attrs['src'] ?? tag.attrs['xlink:href'] ?? tag.attrs['href'];
        if (rawSrc != null) {
          final resolved = _resolveHref(xhtmlDir, rawSrc);
          final zp = idx.resolve(resolved);
          if (zp != null && _isSupportedImageExt(zp)) {
            flushText();
            segments.add(_HtmlSegment.image(zp));
          }
        }
      } else if (tag.name == 'br' && !tag.closing) {
        textBuf.write('\n');
      } else if (tag.name == 'hr' && !tag.closing) {
        textBuf.write('\n\n');
      } else if (_blockTags.contains(tag.name)) {
        textBuf.write('\n\n');
      } else if (tag.name == 'li' || tag.name == 'tr') {
        textBuf.write('\n');
      }
    } else {
      if (inTitle) {
        titleBuf.write(_decodeHtmlEntities(piece.text));
      } else if (inBody && skipDepth == 0) {
        textBuf.write(_decodeHtmlEntities(piece.text));
      }
    }
  }
  flushText();
  final cleanTitle = _cleanInlineText(titleBuf.toString());
  return (cleanTitle.isEmpty ? null : cleanTitle, segments);
}

List<EpubParsedPage> parseEpubArchive(Archive archive) {
  final idx = _ZipIndex.fromArchive(archive);

  final encName = idx.resolve('META-INF/encryption.xml');
  if (encName != null) {
    try {
      final encXml = idx.readText(encName);
      if (_hasContentDrm(encXml)) {
        throw StateError('DRM으로 보호된 EPUB 파일은 지원하지 않습니다');
      }
    } catch (e) {
      if (e is StateError && e.message.contains('DRM')) rethrow;
    }
  }

  final pages = <EpubParsedPage>[];
  String? emittedCover;

  final opfPath = _findOpfPath(idx);
  if (opfPath != null) {
    final opfDir = _parentDir(opfPath);
    final opfXml = idx.readText(opfPath);
    final opf = _parseOpf(opfXml, opfDir, idx);

    var tocLabels = <String, String>{};
    for (final item in opf.manifest.values) {
      final props = item.properties.split(RegExp(r'\s+'));
      if (props.any((p) => p.toLowerCase() == 'nav')) {
        try {
          final navXml = idx.readText(item.zipPath);
          tocLabels = _parseNavLabels(navXml, _parentDir(item.zipPath), idx);
        } catch (_) {}
        break;
      }
    }
    if (tocLabels.isEmpty) {
      _ManifestItem? ncx;
      if (opf.spineToc != null) {
        ncx = opf.manifest[opf.spineToc!];
      }
      ncx ??= opf.manifest.values.cast<_ManifestItem?>().firstWhere(
            (item) =>
                item != null &&
                (item.mediaType.toLowerCase() == 'application/x-dtbncx+xml' ||
                    item.zipPath.toLowerCase().endsWith('.ncx')),
            orElse: () => null,
          );
      if (ncx != null) {
        try {
          final ncxXml = idx.readText(ncx.zipPath);
          tocLabels = _parseNcxLabels(ncxXml, _parentDir(ncx.zipPath), idx);
        } catch (_) {}
      }
    }

    String? coverCandidate;
    for (final item in opf.manifest.values) {
      final props = item.properties.split(RegExp(r'\s+'));
      if (props.any((p) => p.toLowerCase() == 'cover-image') &&
          _isSupportedImageExt(item.zipPath)) {
        coverCandidate = item.zipPath;
        break;
      }
    }
    if (coverCandidate == null && opf.metaCoverId != null) {
      final item = opf.manifest[opf.metaCoverId!];
      if (item != null && _isSupportedImageExt(item.zipPath)) {
        coverCandidate = item.zipPath;
      }
    }
    if (coverCandidate == null &&
        opf.guideCoverPath != null &&
        _isSupportedImageExt(opf.guideCoverPath!)) {
      coverCandidate = opf.guideCoverPath;
    }

    if (coverCandidate != null) {
      final coverZip = idx.resolve(coverCandidate);
      if (coverZip != null) {
        emittedCover = coverZip;
        pages.add(EpubParsedPage(
          name: '표지',
          kind: 'image',
          zipPath: coverZip,
        ));
      }
    }

    for (var spineIdx = 0; spineIdx < opf.spine.length; spineIdx++) {
      final idref = opf.spine[spineIdx];
      final item = opf.manifest[idref];
      if (item == null) continue;
      final zipPath = idx.resolve(item.zipPath);
      if (zipPath == null) continue;

      if (_isSupportedImageExt(zipPath)) {
        if (spineIdx == 0 && emittedCover == zipPath) continue;
        final label = tocLabels[zipPath] ?? _fileStemLabel(zipPath);
        pages.add(EpubParsedPage(
          name: label,
          kind: 'image',
          zipPath: zipPath,
        ));
        continue;
      }
      if (!_isHtmlPathOrMime(zipPath, item.mediaType)) continue;
      String xml;
      try {
        xml = idx.readText(zipPath);
      } catch (_) {
        continue;
      }
      final (docTitle, segments) =
          _extractXhtmlSegments(xml, _parentDir(zipPath), idx);
      if (segments.isEmpty) continue;
      if (spineIdx == 0 &&
          segments.length == 1 &&
          segments.first.isImage &&
          emittedCover == segments.first.value) {
        continue;
      }
      final baseLabel = tocLabels[zipPath] ??
          ((docTitle != null && docTitle.isNotEmpty)
              ? docTitle
              : _fileStemLabel(zipPath));
      final textCount = segments.where((s) => !s.isImage).length;
      final imgCount = segments.where((s) => s.isImage).length;
      var textPart = 0;
      var imgPart = 0;
      for (final seg in segments) {
        if (!seg.isImage) {
          final segIndex = textPart;
          textPart++;
          final name = textCount <= 1 ? baseLabel : '$baseLabel ($textPart)';
          pages.add(EpubParsedPage(
            name: name,
            kind: 'text',
            zipPath: zipPath,
            textSegmentIndex: segIndex,
          ));
        } else {
          imgPart++;
          final name = (textCount == 0 && imgCount == 1)
              ? baseLabel
              : (imgCount == 1
                  ? '$baseLabel · 삽화'
                  : '$baseLabel · 삽화 $imgPart');
          pages.add(EpubParsedPage(
            name: name,
            kind: 'image',
            zipPath: seg.value,
          ));
        }
      }
    }
  }

  if (pages.isEmpty) {
    final htmlFiles = idx.allNames
        .where((n) =>
            !n.startsWith('__MACOSX/') &&
            !p.basename(n).startsWith('.') &&
            _isHtmlPathOrMime(n, '') &&
            !n.toLowerCase().endsWith('.xml'))
        .toList()
      ..sort(compareKoreanNatural);
    for (final htmlPath in htmlFiles) {
      try {
        final xml = idx.readText(htmlPath);
        final (docTitle, segments) =
            _extractXhtmlSegments(xml, _parentDir(htmlPath), idx);
        final baseLabel = docTitle ?? _fileStemLabel(htmlPath);
        var textSegIdx = 0;
        for (final seg in segments) {
          if (!seg.isImage) {
            pages.add(EpubParsedPage(
              name: baseLabel,
              kind: 'text',
              zipPath: htmlPath,
              textSegmentIndex: textSegIdx++,
            ));
          } else {
            pages.add(EpubParsedPage(
              name: baseLabel,
              kind: 'image',
              zipPath: seg.value,
            ));
          }
        }
      } catch (_) {}
    }
  }

  if (pages.isEmpty) {
    final imgs = idx.allNames
        .where((n) => !n.startsWith('__MACOSX/') && _isSupportedImageExt(n))
        .toList()
      ..sort(compareKoreanNatural);
    for (final imgPath in imgs) {
      pages.add(EpubParsedPage(
        name: _fileStemLabel(imgPath),
        kind: 'image',
        zipPath: imgPath,
      ));
    }
  }

  if (pages.isEmpty) {
    throw StateError('EPUB에서 읽을 수 있는 페이지를 찾을 수 없습니다');
  }
  return pages;
}

Future<List<EpubParsedPage>> parseEpubFile(String path) async {
  final input = InputFileStream(path);
  try {
    final archive = ZipDecoder().decodeStream(input);
    return parseEpubArchive(archive);
  } finally {
    await input.close();
  }
}

Future<Uint8List> extractEpubTextSegment(
  String path,
  String zipPath,
  int segmentIndex,
) async {
  final input = InputFileStream(path);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final idx = _ZipIndex.fromArchive(archive);
    final resolved = idx.resolve(zipPath);
    if (resolved == null) {
      throw StateError('EPUB 페이지를 찾을 수 없습니다');
    }
    final xml = idx.readText(resolved);
    final (_, segments) = _extractXhtmlSegments(xml, _parentDir(resolved), idx);
    final textSegments =
        segments.where((s) => !s.isImage).map((s) => s.value).toList();
    if (segmentIndex < 0 || segmentIndex >= textSegments.length) {
      throw StateError('EPUB 텍스트 구간을 찾을 수 없습니다');
    }
    return Uint8List.fromList(utf8.encode(textSegments[segmentIndex]));
  } finally {
    await input.close();
  }
}
