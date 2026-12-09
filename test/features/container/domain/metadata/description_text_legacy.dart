// Cópia congelada da implementação por regex anterior a 2026-12-08 (commit
// 332e325), só para o teste de equivalência: a versão linear em
// lib/.../description_text.dart tem de dar exatamente o mesmo resultado.
// Não usar fora dos testes: é quadrática em entradas malformadas grandes.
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
String? legacyDescriptionToText(String? description) {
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

final XmlEntityMapping _entities = XmlDefaultEntityMapping.html5();

final RegExp _tagStart = RegExp(r'<(?:[a-zA-Z]|/[a-zA-Z]|!)');
final RegExp _blankLine = RegExp(r'\n[ \t\r]*\n\s*');
final RegExp _whitespace = RegExp(r'\s+');
final RegExp _comment = RegExp(r'<!--.*?-->', dotAll: true);
final RegExp _scriptStyle = RegExp(
  r'<(script|style)\b[^>]*>.*?</\1\s*>',
  dotAll: true,
  caseSensitive: false,
);
final RegExp _voidTag = RegExp(
  r'<(br|hr|img|input|meta|link|area|base|col|embed|param|source|track|wbr)'
  r'(\s[^>]*?)?(?<!/)>',
  caseSensitive: false,
);
final RegExp _brTag = RegExp(r'<br\b[^>]*>', caseSensitive: false);
final RegExp _blockTag = RegExp(
  r'</?(?:p|div|li|h[1-6]|blockquote|section)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _anyTag = RegExp(r'<[^>]*>');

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
  final cleaned = source.replaceAll(_comment, '').replaceAll(_scriptStyle, '');
  final fixed = cleaned.replaceAllMapped(
    _voidTag,
    (m) => '<${m[1]}${m[2] ?? ''}/>',
  );
  String? parsed;
  try {
    parsed = _walk(
      XmlDocument.parse(
        '<div>$fixed</div>',
        entityMapping: XmlDefaultEntityMapping.html5(),
      ),
    );
  } on XmlException {
    parsed = null;
  }
  if (parsed != null) return _entities.decode(parsed);
  // Varredura por regex: tags removidas, blocos reconhecidos. O texto está
  // cru, então decodifica duas vezes (literal + "uma vez mais").
  final scanned = cleaned
      .replaceAll(_brTag, _lineMark)
      .replaceAll(_blockTag, _blockMark)
      .replaceAll(_anyTag, '');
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
    result = result.replaceAll(_anyTag, '').trim();
  }
  return result.isEmpty ? null : result;
}
