import 'package:xml/xml.dart';

/// Converte o `description` lido do OPF (texto puro, HTML escapado ou
/// fragmento com marcação) em texto simples para exibição.
///
/// Parágrafos (`p`, `div`, `li`, `h1`–`h6`, `blockquote`, `section`) ficam
/// separados por uma linha em branco, `<br>` vira quebra de linha e
/// `script`/`style` somem. Sem marcação, linha em branco separa parágrafos e
/// quebra simples vira espaço. Entidades HTML são decodificadas; com marcação,
/// o que ainda for entidade depois do parse é decodificado uma vez mais
/// (`&amp;amp;` do HTML escapado pelo Calibre vira `&`).
///
/// Devolve `null` se o resultado for vazio. O resultado nunca contém `<tag>`.
///
/// Tempo linear no tamanho da entrada, inclusive no fallback de HTML
/// malformado: as remoções de tags são varreduras à mão (equivalentes às
/// regexes `<[^>]*>` & cia., que retrocediam até o fim do texto a cada `<`
/// sem `>`) e a decodificação de entidades não procura `;` além do próximo
/// `&`. Sem teto de tamanho: a saída não depende do tamanho.
String? descriptionToText(String? description) {
  if (description == null) return null;
  var source = description;
  String marked;
  if (!_hasMarkup(source)) {
    source = _entities.decode(source);
    if (!_hasMarkup(source)) {
      marked = source.replaceAll(_blankLine, _blockMark);
      return _finish(marked);
    }
  }
  marked = _markupToMarked(source);
  return _finish(marked);
}

// Marcadores de uso privado (Private Use Area) que não ocorrem no texto real.
const String _blockMark = '';
const String _lineMark = '';

const XmlEntityMapping _entities = _LinearHtml5EntityMapping();

// Regexes que sobraram são lineares (sem retrocesso que atravesse o texto).
final RegExp _tagStart = RegExp(r'<(?:[a-zA-Z]|/[a-zA-Z]|!)');
final RegExp _blankLine = RegExp(r'\n[ \t\r]*\n\s*');
final RegExp _whitespace = RegExp(r'\s+');

const List<String> _voidNames = [
  'br',
  'hr',
  'img',
  'input',
  'meta',
  'link',
  'area',
  'base',
  'col',
  'embed',
  'param',
  'source',
  'track',
  'wbr',
];

const Set<String> _blockNames = {
  'p',
  'div',
  'li',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'blockquote',
  'section',
};

bool _hasMarkup(String s) => _tagStart.hasMatch(s);

/// Texto com marcadores de bloco/linha a partir de um trecho com tags.
String _markupToMarked(String source) {
  final cleaned = _removeScriptStyle(_removeComments(source));
  final fixed = _closeVoidTags(cleaned);
  String? parsed;
  try {
    parsed = _walk(
      XmlDocument.parse('<div>$fixed</div>', entityMapping: _entities),
    );
  } on XmlException {
    parsed = null;
  }
  if (parsed != null) return _entities.decode(parsed);
  // Varredura: tags removidas, blocos reconhecidos. O texto está cru, então
  // decodifica duas vezes (literal + "uma vez mais").
  final scanned = _removeAnyTags(_replaceBlockTags(_replaceBrTags(cleaned)));
  return _entities.decode(_entities.decode(scanned));
}

/// Percurso iterativo (pilha explícita) por causa do aninhamento.
String _walk(XmlNode root) {
  final out = StringBuffer();
  final stack = <Object>[root];
  while (stack.isNotEmpty) {
    final item = stack.removeLast();
    if (item == _blockMark) {
      out.write(_blockMark);
    } else if (item is XmlText) {
      out.write(item.value);
    } else if (item is XmlCDATA) {
      out.write(item.value);
    } else if (item is XmlElement) {
      final name = item.name.local.toLowerCase();
      if (name == 'script' || name == 'style') continue;
      if (name == 'br') {
        out.write(_lineMark);
        continue;
      }
      if (_blockNames.contains(name)) {
        out.write(_blockMark);
        stack.add(_blockMark);
      }
      stack.addAll(item.children.reversed);
    } else if (item is XmlDocument) {
      stack.addAll(item.children.reversed);
    }
  }
  return out.toString();
}

/// Aplica os marcadores: parágrafos, quebras, espaço colapsado, trim.
String? _finish(String marked) {
  final paragraphs = <String>[];
  for (final block in marked.split(_blockMark)) {
    final lines = <String>[];
    for (final line in block.split(_lineMark)) {
      final text = line.replaceAll(_whitespace, ' ').trim();
      if (text.isNotEmpty) lines.add(text);
    }
    if (lines.isNotEmpty) paragraphs.add(lines.join('\n'));
  }
  var result = paragraphs.join('\n\n');
  // Entidade dupla (`&amp;lt;b&amp;gt;`) pode ter reintroduzido uma tag.
  if (_hasMarkup(result)) {
    result = _removeAnyTags(result).trim();
  }
  return result.isEmpty ? null : result;
}

// ---------------------------------------------------------------------------
// Varreduras lineares. Cada uma reproduz exatamente um `replaceAll` com a
// regex indicada (mesmas posições de casamento, mesma substituição); o
// equivalente por regex é quadrático quando há muitos `<` sem `>` adiante.
// ---------------------------------------------------------------------------

const int _gt = 0x3E; // >
const int _slash = 0x2F; // /

/// Primeira ocorrência de `>` a partir de uma posição, para consultas com
/// posição não decrescente: cada trecho do texto é percorrido uma vez só.
class _NextGt {
  _NextGt(this._s);

  final String _s;
  int _from = 0;
  int _at = -2; // -2: nada calculado ainda.

  int from(int i) {
    if (_at != -2 && i >= _from && (_at == -1 || _at >= i)) return _at;
    _from = i;
    _at = _s.indexOf('>', i);
    return _at;
  }
}

/// Substitui, da esquerda para a direita e sem sobreposição, cada `<` em que
/// [match] reconhece um trecho. [match] devolve o fim (exclusivo) do trecho e
/// escreve a substituição em `out`, ou devolve -1 sem escrever nada; devolver
/// -2 encerra a varredura (nenhum casamento possível dali em diante).
String _replaceAtLt(
  String s,
  int Function(String s, int i, StringBuffer out) match,
) {
  var i = s.indexOf('<');
  if (i < 0) return s;
  final out = StringBuffer();
  var copied = 0;
  while (i >= 0) {
    final replacement = StringBuffer();
    final end = match(s, i, replacement);
    if (end == -2) break;
    if (end >= 0) {
      out
        ..write(s.substring(copied, i))
        ..write(replacement);
      copied = end;
      i = s.indexOf('<', end);
    } else {
      i = s.indexOf('<', i + 1);
    }
  }
  if (copied == 0) return s;
  out.write(s.substring(copied));
  return out.toString();
}

/// `replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')`.
String _removeComments(String s) {
  var i = s.indexOf('<!--');
  if (i < 0) return s;
  final out = StringBuffer();
  var copied = 0;
  while (i >= 0) {
    final end = s.indexOf('-->', i + 4);
    // Sem `-->` daqui em diante, nenhum `<!--` posterior casa.
    if (end < 0) break;
    out.write(s.substring(copied, i));
    copied = end + 3;
    i = s.indexOf('<!--', copied);
  }
  if (copied == 0) return s;
  out.write(s.substring(copied));
  return out.toString();
}

/// `replaceAll(RegExp(r'<(script|style)\b[^>]*>.*?</\1\s*>', dotAll: true,
/// caseSensitive: false), '')`.
String _removeScriptStyle(String s) {
  final nextGt = _NextGt(s);
  final closers = {
    'script': _Closer(s, 'script'),
    'style': _Closer(s, 'style'),
  };
  return _replaceAtLt(s, (s, i, out) {
    final name = _nameAt(s, i + 1, 'script')
        ? 'script'
        : _nameAt(s, i + 1, 'style')
        ? 'style'
        : null;
    if (name == null) return -1;
    final afterName = i + 1 + name.length;
    if (!_wordBoundaryAfter(s, afterName)) return -1;
    final gt = nextGt.from(afterName);
    if (gt < 0) return -2;
    return closers[name]!.endFrom(gt + 1);
  });
}

/// Fim (exclusivo) do primeiro `</nome\s*>` (sem caixa) a partir de uma
/// posição, para consultas com posição não decrescente.
class _Closer {
  _Closer(this._s, this._name);

  final String _s;
  final String _name;
  int _from = 0;
  int _start = -2; // Início do fechamento achado; -1: nenhum; -2: não buscado.
  int _end = -1;

  int endFrom(int i) {
    if (_start != -2 && i >= _from && (_start == -1 || _start >= i)) {
      return _start == -1 ? -1 : _end;
    }
    _from = i;
    _start = -1;
    var k = _s.indexOf('</', i);
    while (k >= 0) {
      if (_nameAt(_s, k + 2, _name)) {
        var j = k + 2 + _name.length;
        while (j < _s.length && _isRegExpSpace(_s.codeUnitAt(j))) {
          j++;
        }
        if (j < _s.length && _s.codeUnitAt(j) == _gt) {
          _start = k;
          _end = j + 1;
          break;
        }
      }
      k = _s.indexOf('</', k + 2);
    }
    return _start == -1 ? -1 : _end;
  }
}

/// `replaceAllMapped(RegExp(r'<(br|hr|…|wbr)(\s[^>]*?)?(?<!/)>',
/// caseSensitive: false), (m) => '<${m[1]}${m[2] ?? ''}/>')`.
String _closeVoidTags(String s) {
  final nextGt = _NextGt(s);
  return _replaceAtLt(s, (s, i, out) {
    // Nenhum nome é prefixo de outro: no máximo um casa aqui.
    String? name;
    for (final candidate in _voidNames) {
      if (_nameAt(s, i + 1, candidate)) {
        name = candidate;
        break;
      }
    }
    if (name == null) return -1;
    final afterName = i + 1 + name.length;
    if (afterName >= s.length) return -1;
    final next = s.codeUnitAt(afterName);
    var end = -1;
    if (_isRegExpSpace(next)) {
      // `\s[^>]*?` só pode ir até o primeiro `>`; casa se não vier após `/`.
      final gt = nextGt.from(afterName + 1);
      if (gt >= 0 && s.codeUnitAt(gt - 1) != _slash) end = gt;
    } else if (next == _gt) {
      end = afterName; // Grupo 2 ausente; antes do `>` vem letra do nome.
    }
    if (end < 0) return -1;
    out
      ..write('<')
      ..write(s.substring(i + 1, end))
      ..write('/>');
    return end + 1;
  });
}

/// `replaceAll(RegExp(r'<br\b[^>]*>', caseSensitive: false), _lineMark)`.
String _replaceBrTags(String s) {
  final nextGt = _NextGt(s);
  return _replaceAtLt(s, (s, i, out) {
    if (!_nameAt(s, i + 1, 'br') || !_wordBoundaryAfter(s, i + 3)) return -1;
    final gt = nextGt.from(i + 3);
    if (gt < 0) return -2;
    out.write(_lineMark);
    return gt + 1;
  });
}

/// `replaceAll(RegExp(r'</?(?:p|div|li|h[1-6]|blockquote|section)\b[^>]*>',
/// caseSensitive: false), _blockMark)`.
String _replaceBlockTags(String s) {
  final nextGt = _NextGt(s);
  return _replaceAtLt(s, (s, i, out) {
    var q = i + 1;
    if (q < s.length && s.codeUnitAt(q) == _slash) q++;
    final nameEnd = _blockNameEnd(s, q);
    if (nameEnd < 0 || !_wordBoundaryAfter(s, nameEnd)) return -1;
    final gt = nextGt.from(nameEnd);
    if (gt < 0) return -2;
    out.write(_blockMark);
    return gt + 1;
  });
}

/// Fim do nome de bloco em [q] (sem caixa), ou -1. As alternativas começam
/// por letras distintas, então no máximo uma casa.
int _blockNameEnd(String s, int q) {
  for (final name in const ['p', 'div', 'li', 'blockquote', 'section']) {
    if (_nameAt(s, q, name)) return q + name.length;
  }
  if (_nameAt(s, q, 'h') && q + 1 < s.length) {
    final d = s.codeUnitAt(q + 1);
    if (d >= 0x31 && d <= 0x36) return q + 2; // 1–6
  }
  return -1;
}

/// `replaceAll(RegExp(r'<[^>]*>'), '')`.
String _removeAnyTags(String s) {
  final nextGt = _NextGt(s);
  return _replaceAtLt(s, (s, i, out) {
    final gt = nextGt.from(i + 1);
    return gt < 0 ? -2 : gt + 1;
  });
}

/// [name] (ASCII minúsculo) em [pos], sem caixa só para ASCII, como numa
/// RegExp `caseSensitive: false` sem `unicode`.
bool _nameAt(String s, int pos, String name) {
  if (pos + name.length > s.length) return false;
  for (var k = 0; k < name.length; k++) {
    var c = s.codeUnitAt(pos + k);
    if (c >= 0x41 && c <= 0x5A) c |= 0x20;
    if (c != name.codeUnitAt(k)) return false;
  }
  return true;
}

/// `\b` logo após um caractere de palavra: fim do texto ou não-`\w` em [pos].
bool _wordBoundaryAfter(String s, int pos) {
  if (pos >= s.length) return true;
  final c = s.codeUnitAt(pos);
  final word =
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F;
  return !word;
}

/// `\s` de RegExp (ECMAScript): espaço em branco e terminadores de linha.
bool _isRegExpSpace(int c) =>
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x20 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// Entidades HTML5 com `decode` linear.
///
/// O `XmlEntityMapping.decode` do pacote xml procura o `;` a partir de cada
/// `&` até o fim do texto: com muitos `&` soltos e sem `;` (comum em HTML
/// escapado quebrado) vira quadrático. Aqui a busca para no próximo `&`, o que
/// não muda o resultado: nenhuma entidade válida (nome HTML5 ou número)
/// contém `&`, então um candidato com `&` sempre falharia em
/// [decodeEntity]. Também é o mapeamento passado ao parser, que decodifica
/// os nós de texto com ele.
class _LinearHtml5EntityMapping extends XmlDefaultEntityMapping {
  const _LinearHtml5EntityMapping() : super.html5();

  @override
  String decode(String input) {
    var start = input.indexOf('&');
    if (start < 0) return input;
    final out = StringBuffer();
    var copied = 0;
    final n = input.length;
    while (start >= 0) {
      var j = start + 1;
      while (j < n) {
        final c = input.codeUnitAt(j);
        if (c == 0x3B /* ; */ || c == 0x26 /* & */ ) break;
        j++;
      }
      if (j < n && input.codeUnitAt(j) == 0x3B && j > start + 1) {
        final value = decodeEntity(input.substring(start + 1, j));
        if (value != null) {
          out
            ..write(input.substring(copied, start))
            ..write(value);
          copied = j + 1;
          start = input.indexOf('&', copied);
          continue;
        }
      }
      start = input.indexOf('&', start + 1);
    }
    if (copied == 0) return input;
    out.write(input.substring(copied));
    return out.toString();
  }
}
