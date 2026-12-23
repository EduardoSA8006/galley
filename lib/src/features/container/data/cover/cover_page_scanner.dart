import 'dart:typed_data';

import '../../../../core/path/epub_path.dart';
import '../../../../core/xml/linear_html5_entities.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../../../core/xml/xml_exception.dart';
import '../../../../core/xml/xml_parser.dart';

/// Imagem escolhida numa página de capa XHTML.
final class CoverPageImage {
  /// Cria o resultado do [scanCoverPage].
  const CoverPageImage({required this.paths, required this.marked});

  /// Caminhos a tentar no zip, em ordem: o `src` resolvido contra a página e
  /// decodificado de `%`, seguido do caminho sem decodificar quando diferente.
  /// Sem `#fragmento` nem `?query`.
  final List<String> paths;

  /// A imagem tem marca de capa (§9.1, regra 3b).
  final bool marked;
}

/// Acha a imagem de capa de uma página XHTML pelas regras da §9.1 do spec,
/// sem renderizar.
///
/// Aceita se há exatamente uma imagem e nenhum texto visível, ou se a
/// primeira imagem tem marca de capa e vem antes de qualquer texto. Imagens
/// `data:`, remotas ou com `../` além da raiz são descartadas.
///
/// [strict] vale para a página heurística (spine[0]): se ela é
/// `titlepage`/`halftitlepage` (`epub:type` no `html`, `body` ou `section`
/// que contém a imagem), ou se [guideTitlePage], só aceita imagem marcada.
///
/// Analisa com o [parseXml] e entidades HTML5; se o XHTML não parsear, cai
/// numa varredura por regex só dentro do `<body>`.
CoverPageImage? scanCoverPage(
  String xhtml, {
  required String pagePath,
  bool strict = false,
  bool guideTitlePage = false,
}) {
  final scan = _Scan(pagePath);
  XmlDocument? doc;
  try {
    doc = parseXml(xhtml);
  } on XmlException {
    doc = null;
  }
  if (doc != null) {
    _scanDocument(doc, scan);
  } else {
    _scanWithRegex(xhtml, scan);
  }

  final images = scan.images;
  if (images.isEmpty) return null;
  final first = images.first;
  final accepted =
      (images.length == 1 && !scan.textSeen) ||
      (first.marked && !first.textBefore);
  if (!accepted) return null;
  if (strict && (first.inTitlePage || guideTitlePage) && !first.marked) {
    return null;
  }
  return CoverPageImage(paths: first.paths, marked: first.marked);
}

/// Se [bytes] (texto em codificação compatível com ASCII: UTF-8 ou latin1,
/// não UTF-16) têm alguma tag cujo nome local, sem diferenciar caixa, é
/// `img`, `image` ou `object`, com ou sem prefixo (`svg:image`, `h:img`).
///
/// Os dois caminhos do [scanCoverPage] (DOM e regex) só acham imagem nesses
/// três elementos, e toda tag começa por `<` seguido do nome, sem espaço; o
/// nome termina em qualquer byte fora de `[A-Za-z0-9_.-]` (e `:`), como no
/// regex de reserva. Com `false`, o [scanCoverPage] daria `null`, e a página nem precisa ser
/// decodificada e analisada. Falso positivo (em comentário, CDATA ou valor
/// de atributo) só custa a análise. Em UTF-8 e latin1, os bytes de `<`, `:`,
/// `/`, `>`, espaço e letras ASCII são os mesmos, e nenhum byte de uma
/// sequência UTF-8 multibyte é ASCII.
///
/// Laço à mão de propósito: em AOT, o regex roda no interpretador do
/// irregexp (um pré-filtro por regex custava mais que o parse de uma página
/// de 1 KiB).
bool mayHaveImageTagBytes(Uint8List bytes) {
  final n = bytes.length;
  var i = 0;
  while (i < n) {
    if (bytes[i] != 0x3C) {
      i++;
      continue;
    }
    var start = i + 1;
    var j = start;
    while (j < n) {
      final c = bytes[j];
      if (c == 0x3A) {
        start = j + 1; // `:`: o nome local vem depois do prefixo.
      } else if (!_isNameByte(c)) {
        break;
      }
      j++;
    }
    if (_isImageName(bytes, start, j - start)) return true;
    i = j;
  }
  return false;
}

/// Byte de nome de tag: `[A-Za-z0-9_.-]`, o mesmo que `[\w.-]` do regex de
/// reserva. Qualquer outro (espaço, NBSP cru, vírgula, aspas, byte >= 0x80)
/// encerra o nome, como lá.
bool _isNameByte(int c) =>
    (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A || // a-z, A-Z
    c >= 0x30 && c <= 0x39 || // 0-9
    c == 0x5F || // _
    c == 0x2E || // .
    c == 0x2D; // -

/// Se os [length] bytes a partir de [start] são `img`, `image` ou `object`
/// em qualquer caixa. `| 0x20` leva a maiúscula ASCII à minúscula e só
/// iguala letras: os nomes procurados só têm letras.
bool _isImageName(Uint8List b, int start, int length) => switch (length) {
  3 =>
    b[start] | 0x20 == 0x69 && // i
        b[start + 1] | 0x20 == 0x6D && // m
        b[start + 2] | 0x20 == 0x67, // g
  5 =>
    b[start] | 0x20 == 0x69 && // i
        b[start + 1] | 0x20 == 0x6D && // m
        b[start + 2] | 0x20 == 0x61 && // a
        b[start + 3] | 0x20 == 0x67 && // g
        b[start + 4] | 0x20 == 0x65, // e
  6 =>
    b[start] | 0x20 == 0x6F && // o
        b[start + 1] | 0x20 == 0x62 && // b
        b[start + 2] | 0x20 == 0x6A && // j
        b[start + 3] | 0x20 == 0x65 && // e
        b[start + 4] | 0x20 == 0x63 && // c
        b[start + 5] | 0x20 == 0x74, // t
  _ => false,
};

final RegExp _coverWord = RegExp(
  r'cover|capa|portada|couverture|copertina|umschlag|表紙|封面',
  caseSensitive: false,
);
const Set<String> _coverRoles = {'cover', 'doc-cover'};
const Set<String> _titlePageTypes = {'titlepage', 'halftitlepage'};
const Set<String> _invisible = {'title', 'desc', 'style', 'script'};
const String _opsNamespace = 'http://www.idpf.org/2007/ops';

final RegExp _blank = RegExp(r'[\s ]+');

Set<String> _tokens(String? value) =>
    value == null ? const {} : value.trim().split(_blank).toSet();

bool _hasCoverWord(Iterable<String?> values) =>
    values.any((v) => v != null && _coverWord.hasMatch(v));

/// Imagem achada, já com os caminhos resolvidos.
final class _Image {
  _Image({
    required this.paths,
    required this.marked,
    required this.inTitlePage,
    required this.textBefore,
  });

  final List<String> paths;
  final bool marked;
  final bool inTitlePage;
  final bool textBefore;
}

/// Acumula, em ordem de documento, as imagens e se já houve texto visível.
final class _Scan {
  _Scan(this.pagePath);

  final String pagePath;
  final List<_Image> images = [];
  bool textSeen = false;

  void text(String s) {
    if (!textSeen && s.replaceAll(_blank, '').isNotEmpty) textSeen = true;
  }

  void image(String src, {required bool marked, required bool inTitlePage}) {
    final paths = _resolve(src.trim());
    if (paths == null) return;
    images.add(
      _Image(
        paths: paths,
        marked: marked,
        inTitlePage: inTitlePage,
        textBefore: textSeen,
      ),
    );
  }

  List<String>? _resolve(String src) {
    // `//host/x` é URL remota sem esquema; `resolveHref` já recusa esquemas
    // (`data:`, `https:`) e `../` além da raiz.
    if (src.isEmpty || src.startsWith('#') || src.startsWith('//')) {
      return null;
    }
    final decoded = resolveHref(pagePath, src);
    // Só fragmento ou só query resolve para a própria página: não é imagem.
    if (decoded == null || decoded.path.isEmpty || decoded.path == pagePath) {
      return null;
    }
    // `%` escapado de novo: a decodificação do `resolveHref` devolve o cru.
    final raw = resolveHref(pagePath, src.replaceAll('%', '%25'))?.path;
    return [decoded.path, if (raw != null && raw != decoded.path) raw];
  }
}

// --- XML -------------------------------------------------------------------

String? _attr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local && a.name.prefix == null) return a.value;
  }
  return null;
}

String? _epubType(XmlElement e) {
  for (final a in e.attributes) {
    if (a.name.local == 'type' &&
        (a.name.prefix == 'epub' || a.name.namespaceUri == _opsNamespace)) {
      return a.value;
    }
  }
  return null;
}

String? _href(XmlElement e) {
  for (final a in e.attributes) {
    if (a.name.local == 'href') return a.value;
  }
  return null;
}

bool _isHidden(XmlElement e) =>
    _attr(e, 'hidden') != null ||
    _attr(e, 'aria-hidden')?.trim().toLowerCase() == 'true';

bool _hasCoverType(XmlElement e) =>
    _tokens(_epubType(e)).any(_coverRoles.contains) ||
    _tokens(_attr(e, 'role')).any(_coverRoles.contains);

bool _isTitlePage(XmlElement e) =>
    _tokens(_epubType(e)).any(_titlePageTypes.contains);

void _scanDocument(XmlDocument doc, _Scan scan) {
  final root = doc.rootElement;
  final body =
      root.descendantElements
          .where((e) => e.name.local.toLowerCase() == 'body')
          .firstOrNull ??
      root;
  final rootTitlePage = _isTitlePage(root) || _isTitlePage(body);

  // Ancestrais `section`/`body` que contam para marca e titlepage.
  final containers = <XmlElement>[body];

  void addImage(XmlElement e, String src) {
    final marked =
        _hasCoverWord([
          _attr(e, 'alt'),
          _attr(e, 'class'),
          _attr(e, 'id'),
          src,
        ]) ||
        _hasCoverType(e) ||
        containers.any(_hasCoverType);
    scan.image(
      src,
      marked: marked,
      inTitlePage: rootTitlePage || containers.any(_isTitlePage),
    );
  }

  // Pilha explícita: a profundidade da página não pode estourar a da thread
  // (em AOT, uma página de 56 KB já bastava). O `null` marca a saída de um
  // `section`.
  final pending = <XmlNode?>[];
  void pushChildren(XmlElement e) {
    final children = e.children;
    for (var i = children.length - 1; i >= 0; i--) {
      pending.add(children[i]);
    }
  }

  pushChildren(body);
  while (pending.isNotEmpty) {
    final node = pending.removeLast();
    if (node == null) {
      containers.removeLast();
      continue;
    }
    if (node is XmlText || node is XmlCDATA) {
      scan.text(node.value ?? '');
      continue;
    }
    if (node is! XmlElement) continue;
    final name = node.name.local.toLowerCase();
    if (_invisible.contains(name) || _isHidden(node)) continue;
    switch (name) {
      case 'img':
        final src = _attr(node, 'src');
        if (src != null) addImage(node, src);
        continue;
      case 'image':
        final href = _href(node);
        if (href != null) addImage(node, href);
        continue;
      case 'object':
        final data = _attr(node, 'data');
        final type = _attr(node, 'type')?.trim().toLowerCase();
        // O conteúdo de um object de imagem é só reserva: não é exibido.
        if (data != null && type != null && type.startsWith('image/')) {
          addImage(node, data);
          continue;
        }
      case 'section':
        containers.add(node);
        pending.add(null);
    }
    pushChildren(node);
  }
}

// --- Regex (XHTML malformado) ----------------------------------------------

const _entities = linearHtml5Entities;

// Todas lineares no tamanho da página, mesmo com marcação quebrada (antes,
// um `<!--`, `<script>`, `<section`, `<body` ou aspas sem fechamento faziam
// cada ocorrência varrer até o fim do texto: segundos em 64 KiB):
// - comentário e `script`/`style`/`title`/`desc` sem fechamento engolem o
//   resto da página (`(?:…|$)`), como no HTML; a forma autofechada
//   (`<script src="a.js"/>`, `<title/>` dentro do `svg`) não abre bloco;
// - uma tag termina no `>` e é descartada se outro `<` vier antes dele
//   (`[^<>]*`), então nenhuma busca atravessa a tag seguinte;
// - o nome da tag e o do atributo não devolvem caracteres no retrocesso
//   (`(?![\w:.-])`, `(?<![\w:.-])`);
// - aspas sem fechamento vão até o fim do trecho.
final RegExp _bodyContent = RegExp(
  r'<body\b([^<>]*)>(.*?)(?:</body\s*>|$)',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _htmlTag = RegExp(r'<html\b([^<>]*)>', caseSensitive: false);
final RegExp _skipped = RegExp(
  r'<!--.*?(?:-->|$)|<(script|style|title|desc)\b(?:[^<>]*[^/<>])?>.*?(?:</\1\s*>|$)',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _tag = RegExp(r'<(/?)([a-zA-Z][\w:.-]*)(?![\w:.-])([^<>]*)>');
final RegExp _attribute = RegExp(
  r'''(?<![\w:.-])([\w:.-]+)\s*=\s*(?:"([^"]*)(?:"|$)|'([^']*)(?:'|$)|([^\s"'>]+))''',
);

Map<String, String> _attrs(String source) => {
  for (final m in _attribute.allMatches(source))
    m[1]!.toLowerCase(): _entities.decode(m[2] ?? m[3] ?? m[4] ?? ''),
};

bool _mapHasCoverType(Map<String, String> a) =>
    _tokens(a['epub:type']).any(_coverRoles.contains) ||
    _tokens(a['role']).any(_coverRoles.contains);

bool _mapIsTitlePage(Map<String, String> a) =>
    _tokens(a['epub:type']).any(_titlePageTypes.contains);

void _scanWithRegex(String xhtml, _Scan scan) {
  final bodyMatch = _bodyContent.firstMatch(xhtml);
  if (bodyMatch == null) return;
  final bodyAttrs = _attrs(bodyMatch[1]!);
  final htmlMatch = _htmlTag.firstMatch(xhtml);
  final rootTitlePage =
      (htmlMatch != null && _mapIsTitlePage(_attrs(htmlMatch[1]!))) ||
      _mapIsTitlePage(bodyAttrs);
  final containers = <Map<String, String>>[bodyAttrs];
  final content = bodyMatch[2]!.replaceAll(_skipped, ' ');

  var last = 0;
  for (final m in _tag.allMatches(content)) {
    scan.text(_entities.decode(content.substring(last, m.start)));
    last = m.end;
    final closing = m[1]!.isNotEmpty;
    final name = m[2]!.toLowerCase();
    if (name == 'section') {
      if (closing) {
        if (containers.length > 1) containers.removeLast();
      } else {
        containers.add(_attrs(m[3]!));
      }
      continue;
    }
    if (closing) continue;
    final a = _attrs(m[3]!);
    final String? src = switch (name) {
      'img' => a['src'],
      'image' || 'svg:image' => a['xlink:href'] ?? a['href'],
      'object'
          when (a['type'] ?? '').trim().toLowerCase().startsWith('image/') =>
        a['data'],
      _ => null,
    };
    if (src == null) continue;
    scan.image(
      src,
      marked:
          _hasCoverWord([a['alt'], a['class'], a['id'], src]) ||
          _mapHasCoverType(a) ||
          containers.any(_mapHasCoverType),
      inTitlePage: rootTitlePage || containers.any(_mapIsTitlePage),
    );
  }
  scan.text(_entities.decode(content.substring(last)));
}
