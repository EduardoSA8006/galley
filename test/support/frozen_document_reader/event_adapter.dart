// Cópia congelada de lib/src/features/document/data/event_adapter.dart,
// do commit f625ea9f, só para o teste diferencial dos capítulos: o leitor de
// lib/ tem de dar a mesma árvore e os mesmos diagnósticos. Não usar fora dos
// testes nem consertar aqui.
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/limited_diagnostic_sink.dart';
import 'package:galley/src/core/xml/xml_grammar.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/document/domain/tree_builder.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'entities.dart';

/// O que o [EventAdapter] faz quando a sequência de eventos não forma uma
/// árvore bem formada.
///
/// A política estrita ([StrictRepairPolicy]) não repara nada: lança
/// [XmlParserException], e quem chama decide o que fazer com o documento.
abstract base class RepairPolicy {
  /// Construtor para as subclasses.
  const RepairPolicy();

  /// Se o `parseEvents` valida o aninhamento das tags e a estrutura do
  /// documento (raiz única, declaração e doctype no lugar).
  bool get validating;

  /// Texto que não é só espaço em branco fora do elemento raiz.
  void textOutsideRoot(EventAdapter adapter, String text);

  /// Elemento depois do fechamento do elemento raiz.
  void extraRoot(EventAdapter adapter, XmlStartElementEvent event);

  /// Fechamento [name] sem elemento aberto ou diferente do aberto.
  void endTagMismatch(EventAdapter adapter, String name);

  /// Fim da entrada sem elemento raiz ou com elementos abertos (no modo
  /// não validante, chamado sempre no fim).
  void endOfInput(EventAdapter adapter);

  /// Se os eventos trazem a posição na entrada, para os diagnósticos
  /// levarem a linha (`caminho:linha`).
  bool get withLocation => false;

  /// Namespace dos elementos virtuais abertos antes de qualquer raiz real
  /// (ver [EventAdapter.openVirtual]).
  int get defaultNamespace => Namespaces.xhtml;

  /// Namespace padrão de um elemento raiz [rawName] sem declaração
  /// `xmlns`, herdado pelos descendentes sem prefixo como se fosse
  /// declarado: [impliedRootNamespace], nos dois caminhos.
  int rootNamespaceFor(String rawName) => impliedRootNamespace(rawName);

  /// Se a raiz sem `xmlns` padrão gera `document.impliedNamespace`. Só o
  /// `text/html` (em que a falta de `xmlns` é a norma) desliga.
  bool get reportsImpliedNamespace => true;

  /// Prepara o texto (já com fins de linha normalizados) antes da leitura
  /// no modo não validante.
  String prepare(EventAdapter adapter, String text) => text;

  /// Texto ou CDATA no modo não validante.
  void onText(EventAdapter adapter, String value) => adapter._text(value);

  /// Abertura de elemento no modo não validante.
  void onStart(EventAdapter adapter, XmlStartElementEvent event) =>
      adapter._start(event);

  /// Fechamento [name] no modo não validante.
  void onEnd(EventAdapter adapter, String name) => adapter._endTag(name);

  /// O `package:xml` não reconheceu marcação na posição [offset] da
  /// entrada preparada ([EventAdapter.source]) e pulou esse caractere.
  void onMarkupError(EventAdapter adapter, int offset) =>
      throw XmlParserException('invalid markup', position: offset);
}

/// Namespace implícito de uma raiz [rawName] sem `xmlns` padrão: SVG se o
/// nome local (sem prefixo, sem diferença de caixa) é `svg`; senão XHTML.
/// Num EPUB, todo documento lido aqui é XHTML ou SVG.
int impliedRootNamespace(String rawName) {
  final colon = rawName.indexOf(':');
  final local = colon < 0 ? rawName : rawName.substring(colon + 1);
  return local.length == 3 && local.toLowerCase() == 'svg'
      ? Namespaces.svg
      : Namespaces.xhtml;
}

/// Política do caminho estrito: qualquer defeito estrutural lança
/// [XmlParserException].
final class StrictRepairPolicy extends RepairPolicy {
  /// Cria a política estrita.
  const StrictRepairPolicy();

  @override
  bool get validating => true;

  @override
  void textOutsideRoot(EventAdapter adapter, String text) =>
      throw XmlParserException('text outside the root element');

  @override
  void extraRoot(EventAdapter adapter, XmlStartElementEvent event) =>
      throw XmlParserException('second root element <${event.name}>');

  @override
  void endTagMismatch(EventAdapter adapter, String name) =>
      throw XmlParserException('unexpected end tag </$name>');

  @override
  void endOfInput(EventAdapter adapter) => throw XmlParserException(
    adapter.rootSeen
        ? 'end of document with unclosed element(s)'
        : 'document without a root element',
  );
}

/// Converte os eventos do `parseEvents` do `package:xml` numa
/// [DocumentTree], com a própria pilha de namespaces.
///
/// - Nomes viram (namespace, nome local); declarações `xmlns`/`xmlns:p`
///   alimentam a pilha e não viram atributos. Os prefixos são resolvidos
///   depois de lidas todas as declarações do elemento.
/// - O texto passa por [normalizeLineEnds] (XML §2.11) antes da leitura.
/// - `epub:` e `xlink:` sem declaração caem em OPS e XLink; `xml:` é
///   sempre o namespace XML; outros prefixos sem declaração ficam em
///   [Namespaces.undeclaredPrefixUri], com o nome qualificado. Cada
///   prefixo sem declaração gera um `document.undeclaredPrefix`.
/// - Uma raiz sem declaração `xmlns` padrão recebe o namespace de
///   [RepairPolicy.rootNamespaceFor] (XHTML, ou SVG numa raiz `svg`),
///   herdado pelos descendentes sem prefixo, com `document.impliedNamespace`.
/// - Atributos sem prefixo ficam em [Namespaces.none]; com atributo
///   repetido, vale o primeiro (`document.duplicateAttribute`).
/// - Valores de atributo: TAB, LF e CR viram espaço (XML §3.3.3, sem
///   distinguir referências de caractere, já decodificadas pelo
///   `package:xml`). Caracteres proibidos no XML 1.0 (controles, surrogate
///   isolado, U+FFFE/U+FFFF) viram U+FFFD no texto e nos atributos, sem
///   mudar o comprimento.
/// - Declarações ilegais (`xmlns:p=""`, `xmlns:="…"`) são ignoradas, com
///   `document.invalidNamespaceDeclaration`.
/// - CDATA vira texto; comentários, PIs e doctype são descartados e
///   contados (`document.droppedNodes`), e o texto em volta deles é
///   fundido pelo montador. Espaço em branco fora da raiz é ignorado.
///
/// Com uma [policy] não validante (o modo tolerante), os eventos de texto,
/// abertura e fechamento vão todos para a política, que monta a árvore com
/// as primitivas públicas ([openElement], [openVirtual], [closeElement],
/// [appendText], [report]); o caminho estrito não passa por ela.
///
/// Cada instância lê um único documento.
final class EventAdapter {
  /// Cria o adaptador de um documento em [path] (local dos diagnósticos).
  ///
  /// [maxNodes] é o teto de nós da árvore (ver [TreeBuilder]).
  EventAdapter({
    required this.path,
    this.policy = const StrictRepairPolicy(),
    int maxNodes = kDefaultMaxDocumentNodes,
  }) : builder = TreeBuilder(maxNodes: maxNodes);

  /// Quantas ocorrências de cada código entram em [diagnostics]; as demais
  /// viram um único diagnóstico de resumo no fim, com o total.
  static const int reportLimit = kDiagnosticReportLimit;

  /// Entidades HTML5 completas, nos dois caminhos. Instância `const` única:
  /// o `package:xml` guarda o parser compilado por mapeamento.
  static const XmlEntityMapping entities = linearHtml5Entities;

  /// Caminho do documento no EPUB.
  final String path;

  /// Política para defeitos estruturais.
  final RepairPolicy policy;

  /// O montador da árvore.
  final TreeBuilder builder;

  /// Diagnósticos emitidos até aqui, em ordem.
  final List<Diagnostic> diagnostics = [];

  /// Se o elemento raiz já foi aberto.
  bool get rootSeen => _rootSeen;
  bool _rootSeen = false;

  /// Texto efetivamente lido (normalizado e, no modo não validante,
  /// preparado pela [policy]).
  String get source => _source;
  String _source = '';

  /// Linha do primeiro diagnóstico com localização, se houver.
  int? get firstReportLine => _firstReportLine;
  int? _firstReportLine;

  // Início do evento em curso na entrada (−1 sem localização) e a
  // contagem incremental de linhas até ele.
  int _eventStart = -1;
  int _lineScan = 0;
  int _line = 1;

  final Map<String, int> _reportCounts = {};
  final Map<String, DiagnosticSeverity> _reportSeverities = {};

  // Prefixos declarados, na ordem (cada elemento aberto desempilha os
  // seus no fechamento), e, por prefixo, a pilha de namespaces em escopo:
  // o topo é a declaração em vigor. Busca O(1), sem varrer as declarações.
  final List<String> _prefixes = [];
  final Map<String, List<int>> _prefixScopes = {};

  /// Cache nome qualificado → prefixo (evita um `substring` por nome).
  final Map<String, String> _prefixOf = {};

  // Por elemento aberto: início das suas declarações em _prefixes, o
  // namespace padrão em vigor e o nome bruto (para conferir o fechamento).
  final List<int> _frames = [];
  final List<int> _defaults = [];
  final List<String> _openNames = [];

  /// Cache nome qualificado → id, conferido pelo namespace (o mesmo
  /// prefixo pode mudar de namespace conforme o escopo).
  final Map<String, int> _qualified = {};

  /// Carimbo por id de nome: igual a [_attributeStamp] se o atributo já
  /// apareceu no elemento em curso (repetição em O(1)).
  final List<int> _attributeStamps = [];
  int _attributeStamp = 0;

  /// Prefixos sem declaração já reportados; os conhecidos (`epub`,
  /// `xlink`) ficam à parte, um bit por id de namespace.
  Set<String>? _undeclared;
  int _wellKnownReported = 0;
  int _comments = 0;
  int _instructions = 0;
  bool _cleanText = false;
  int _doctypes = 0;

  /// Trabalho da leitura tolerante além de uma passada pelo texto, em
  /// unidades de código: o que o `package:xml` examinou numa tentativa que
  /// falhou ([_failedReach]) mais as varreduras de busca do preparo. Só é
  /// contado em debug (dentro de `assert`). Linear no tamanho do texto em
  /// qualquer entrada; os testes conferem isso sem medir tempo. Escrito
  /// também pela política (o preparo do tolerante); fora dos testes,
  /// ninguém lê.
  int debugWork = 0;

  /// Lê [text] inteiro e devolve a árvore.
  ///
  /// Defeitos estruturais vão para a [policy]; com a política estrita, a
  /// [XmlException] do `package:xml` ou da política propaga.
  ///
  /// [lineEndsNormalized] diz que [text] já não tem CR (o [source] de uma
  /// leitura estrita que falhou): o tolerante dispensa a busca por CR.
  DocumentTree run(String text, {bool lineEndsNormalized = false}) {
    assert(!lineEndsNormalized || !text.contains('\r'));
    if (policy.validating) {
      _scanStrict(text);
      _runStrict();
    } else {
      // O tolerante sanitiza cada texto (appendText): não lê _cleanText,
      // então não paga a passada dos proibidos.
      _cleanText = false;
      _source = lineEndsNormalized || !text.contains('\r')
          ? text
          : normalizeLineEnds(text);
      _runTolerant();
    }
    _reportDropped();
    _reportOverflow();
    return builder.build();
  }

  /// Uma passada só, no caminho estrito: CR (normalizar) e proibidos no
  /// XML 1.0 (sem nenhum, o texto dos nós dispensa o _sanitize).
  void _scanStrict(String text) {
    var cr = false;
    var clean = true;
    for (var i = 0, n = text.length; i < n; i++) {
      final c = text.codeUnitAt(i);
      if (c > 0x26 && c < 0xD800) continue;
      if (c < 0x20) {
        if (c == 0x0D) {
          cr = true;
        } else if (c != 0x0A && c != 0x09) {
          clean = false;
        }
      } else if (c == 0x26) {
        // `&#…;` pode decodificar para um proibido (`&#1;`).
        if (i + 1 < n && text.codeUnitAt(i + 1) == 0x23) clean = false;
      } else if (c >= 0xD800 && (c <= 0xDFFF || c >= 0xFFFE)) {
        clean = false;
      }
    }
    _cleanText = clean;
    _source = cr ? normalizeLineEnds(text) : text;
  }

  void _runStrict() {
    final events = parseEvents(
      _source,
      entityMapping: entities,
      validateNesting: true,
      validateDocument: true,
    );
    for (final event in events) {
      switch (event) {
        case XmlTextEvent():
          _text(event.value);
        case XmlStartElementEvent():
          _start(event);
        case XmlEndElementEvent():
          _endTag(event.name);
        case XmlCDATAEvent():
          _text(event.value);
        case XmlCommentEvent():
          _comments++;
        case XmlProcessingEvent():
          _instructions++;
        case XmlDoctypeEvent():
          _doctypes++;
        case XmlDeclarationEvent():
          break;
      }
    }
    if (!_rootSeen || _openNames.isNotEmpty) policy.endOfInput(this);
  }

  /// Leitura não validante: todo evento passa pela [policy], e um erro do
  /// `package:xml` no meio do fluxo (que já pula o caractere problemático)
  /// vira [RepairPolicy.onMarkupError] antes de seguir.
  void _runTolerant() {
    _source = policy.prepare(this, _source);
    final withLocation = policy.withLocation;
    final iterator = parseEvents(
      _source,
      entityMapping: entities,
      withLocation: withLocation,
    ).iterator;
    // Fim do último evento: é onde o `package:xml` tenta de novo, e o
    // caractere que ele pula num erro.
    var cursor = 0;
    while (true) {
      final XmlEvent event;
      try {
        if (!iterator.moveNext()) break;
        event = iterator.current;
      } on XmlException catch (e) {
        assert(() {
          debugWork += _failedReach(cursor, e) - cursor;
          return true;
        }());
        if (withLocation) _eventStart = cursor;
        policy.onMarkupError(this, cursor);
        cursor++;
        continue;
      }
      if (withLocation) {
        _eventStart = event.start!;
        cursor = event.stop!;
      }
      switch (event) {
        case XmlTextEvent():
          policy.onText(this, event.value);
        case XmlStartElementEvent():
          policy.onStart(this, event);
        case XmlEndElementEvent():
          policy.onEnd(this, event.name);
        case XmlCDATAEvent():
          policy.onText(this, event.value);
        case XmlCommentEvent():
          _comments++;
        case XmlProcessingEvent():
          _instructions++;
        case XmlDoctypeEvent():
          _doctypes++;
        case XmlDeclarationEvent():
          break;
      }
    }
    if (withLocation) _eventStart = _source.length;
    policy.endOfInput(this);
  }

  /// Quantidade de elementos abertos.
  int get openDepth => _openNames.length;

  /// Nome bruto (como escrito) do elemento aberto na posição [index] da
  /// pilha (0 é a raiz).
  String openNameAt(int index) => _openNames[index];

  /// Acrescenta [value] como texto no elemento aberto.
  void appendText(String value) =>
      builder.text(_sanitize(value, attribute: false));

  /// Abre o elemento de [event] (namespaces, atributos), sem as checagens
  /// de raiz; um elemento `<x/>` é fechado na hora.
  void openElement(XmlStartElementEvent event) {
    _rootSeen = true;
    final attributes = event.attributes;
    _frames.add(_prefixes.length);
    final isRoot = _defaults.isEmpty;
    var defaultNamespace = isRoot
        ? policy.rootNamespaceFor(event.name)
        : _defaults.last;
    var declaresDefault = false;
    var declarations = 0;
    for (var i = 0; i < attributes.length; i++) {
      final attribute = attributes[i];
      final name = attribute.name;
      if (!_isDeclaration(name)) continue;
      declarations++;
      final value = attribute.value;
      if (name.length == 5) {
        declaresDefault = true;
        defaultNamespace = value.isEmpty
            ? Namespaces.none
            : builder.names.internNamespace(value);
      } else if (name.length == 6 || value.isEmpty) {
        // `xmlns:="…"` e `xmlns:p=""` são ilegais (Namespaces in XML).
        report(
          DiagnosticCodes.invalidNamespaceDeclaration,
          DiagnosticSeverity.info,
          'illegal declaration "$name="$value""; ignored',
        );
      } else {
        _pushPrefix(name.substring(6), builder.names.internNamespace(value));
      }
    }
    if (isRoot && !declaresDefault && policy.reportsImpliedNamespace) {
      report(
        DiagnosticCodes.impliedNamespace,
        DiagnosticSeverity.info,
        'root <${event.name}> without xmlns; unprefixed elements read in '
        'the namespace ${Namespaces.uriOf(defaultNamespace)}',
      );
    }
    _defaults.add(defaultNamespace);
    _openNames.add(event.name);

    builder.startElement(_resolve(event.name, defaultNamespace));
    if (attributes.length > declarations) {
      _attributes(event.name, attributes);
    }
    if (event.isSelfClosing) _close();
  }

  /// Abre um elemento XHTML [localName] virtual (criado pela recuperação).
  void openVirtual(String localName) {
    _rootSeen = true;
    _frames.add(_prefixes.length);
    _defaults.add(_defaults.isEmpty ? policy.defaultNamespace : _defaults.last);
    _openNames.add(localName);
    builder.startElement(
      builder.names.intern(Namespaces.xhtml, localName),
      virtual: true,
    );
  }

  /// Até onde o `package:xml` varreu o texto na tentativa que começou em
  /// [at] e falhou com [failure] (só para o [debugWork]).
  ///
  /// A posição do erro é a mais distante das alternativas, mas as que
  /// procuram um terminador (comentário, CDATA, instrução, subconjunto do
  /// doctype) informam o início do conteúdo, não o fim da busca: para
  /// essas, o alcance é o terminador ou o fim, como a gramática do
  /// `package:xml` as lê.
  int _failedReach(int at, XmlException failure) {
    final s = _source;
    var reach = failure is XmlParserException ? (failure.position ?? at) : at;
    int past(String terminator, int from) {
      final k = s.indexOf(terminator, from);
      return k < 0 ? s.length : k + terminator.length;
    }

    void extend(int to) {
      if (to > reach) reach = to;
    }

    if (s.startsWith('<!--', at)) {
      extend(past('-->', at + 4));
    } else if (s.startsWith('<![CDATA[', at)) {
      extend(past(']]>', at + 9));
    } else if (s.startsWith('<?', at)) {
      // O miolo só é lido com alvo válido seguido de espaço ou `?>`.
      final nameEnd = xmlNameEnd(s, at + 2);
      if (nameEnd >= 0 &&
          nameEnd < s.length &&
          (s.startsWith('?>', nameEnd) || isXmlSpace(s.codeUnitAt(nameEnd)))) {
        extend(past('?>', nameEnd));
      }
    } else if (s.startsWith('<!DOCTYPE', at) &&
        at + 9 < s.length &&
        isXmlSpace(s.codeUnitAt(at + 9))) {
      extend(past(']', at + 9));
      extend(past('>', at + 9));
    }
    return reach;
  }

  /// Fecha o elemento aberto mais interno.
  void closeElement() => _close();

  /// Conta um doctype descartado pela própria política (entra em
  /// `document.droppedNodes`).
  void countDoctype() => _doctypes++;

  /// Junta um `<html>` que chegou depois de a raiz já estar aberta: as
  /// declarações de prefixo passam a valer na raiz (para o documento todo)
  /// e os atributos vão para o elemento raiz. A declaração `xmlns` padrão é
  /// ignorada (os elementos já abertos têm o namespace resolvido).
  ///
  /// Só é válido uma vez por documento e antes de qualquer atributo tardio
  /// em outro elemento.
  void mergeIntoRoot(XmlStartElementEvent event) {
    final attributes = event.attributes;
    final insertAt = _frames.length > 1 ? _frames[1] : _prefixes.length;
    // Declarações do <html> tardio, agrupadas por prefixo (na ordem).
    final prefixes = <String>[];
    final merged = <String, List<int>>{};
    for (final attribute in attributes) {
      final name = attribute.name;
      if (!_isDeclaration(name) || name.length <= 6) continue;
      if (attribute.value.isEmpty) continue;
      final prefix = name.substring(6);
      prefixes.add(prefix);
      (merged[prefix] ??= []).add(
        builder.names.internNamespace(attribute.value),
      );
    }
    if (prefixes.isNotEmpty) {
      // Na pilha de cada prefixo, entram juntas logo acima das declarações
      // da própria raiz e abaixo das dos elementos internos: uma contagem
      // e um insertAll por prefixo, linear no total.
      final rootCounts = <String, int>{};
      for (var i = 0; i < insertAt; i++) {
        final prefix = _prefixes[i];
        if (merged.containsKey(prefix)) {
          rootCounts[prefix] = (rootCounts[prefix] ?? 0) + 1;
        }
      }
      for (final MapEntry(key: prefix, value: namespaces) in merged.entries) {
        (_prefixScopes[prefix] ??= []).insertAll(
          rootCounts[prefix] ?? 0,
          namespaces,
        );
      }
      _prefixes.insertAll(insertAt, prefixes);
      for (var k = 1; k < _frames.length; k++) {
        _frames[k] += prefixes.length;
      }
    }
    final root = builder.openNodeAt(1);
    final stamp = _nextAttributeStamp();
    for (final attribute in attributes) {
      final name = attribute.name;
      if (_isDeclaration(name)) continue;
      final id = _resolve(name, Namespaces.none);
      if (!_markAttribute(id, stamp)) continue;
      builder.lateAttribute(
        root,
        id,
        _sanitize(attribute.value, attribute: true),
      );
    }
  }

  /// Registra um diagnóstico no local do evento em curso (`caminho:linha`
  /// quando há localização). Cada código entra no máximo [reportLimit]
  /// vezes; o excedente vira um resumo no fim.
  void report(String code, DiagnosticSeverity severity, String message) {
    final count = (_reportCounts[code] ?? 0) + 1;
    _reportCounts[code] = count;
    if (count > reportLimit) return;
    _reportSeverities[code] = severity;
    var location = path;
    if (_eventStart >= 0) {
      final line = _lineAt(_eventStart);
      _firstReportLine ??= line;
      location = '$path:$line';
    }
    diagnostics.add(
      Diagnostic(
        severity: severity,
        code: code,
        message: message,
        location: location,
      ),
    );
  }

  /// Linha (a partir de 1) de [offset] em [source]. As consultas chegam em
  /// ordem crescente, então a contagem avança sem voltar.
  int _lineAt(int offset) {
    final end = offset < _source.length ? offset : _source.length;
    for (var i = _lineScan; i < end; i++) {
      if (_source.codeUnitAt(i) == 0x0A) _line++;
    }
    if (end > _lineScan) _lineScan = end;
    return _line;
  }

  void _reportOverflow() {
    for (final MapEntry(key: code, value: count) in _reportCounts.entries) {
      if (count <= reportLimit) continue;
      diagnostics.add(
        Diagnostic(
          severity: _reportSeverities[code]!,
          code: code,
          message:
              '${count - reportLimit} more occurrence(s) of $code omitted '
              '(total $count)',
          location: path,
        ),
      );
    }
  }

  void _text(String value) {
    if (_openNames.isNotEmpty) {
      builder.text(_cleanText ? value : _sanitize(value, attribute: false));
    } else if (!_isBlank(value)) {
      policy.textOutsideRoot(this, value);
    }
  }

  void _start(XmlStartElementEvent event) {
    if (_openNames.isEmpty && _rootSeen) {
      policy.extraRoot(this, event);
      return;
    }
    openElement(event);
  }

  void _attributes(String element, List<XmlEventAttribute> attributes) {
    final stamp = _nextAttributeStamp();
    var duplicates = 0;
    for (var i = 0; i < attributes.length; i++) {
      final attribute = attributes[i];
      final name = attribute.name;
      if (_isDeclaration(name)) continue;
      final id = _resolve(name, Namespaces.none);
      if (!_markAttribute(id, stamp)) {
        duplicates++;
        continue;
      }
      builder.attribute(id, _sanitize(attribute.value, attribute: true));
    }
    if (duplicates > 0) {
      report(
        DiagnosticCodes.duplicateAttribute,
        DiagnosticSeverity.info,
        '$duplicates duplicate attribute(s) in <$element>; the first one is used',
      );
    }
  }

  int _nextAttributeStamp() => ++_attributeStamp;

  /// Marca o atributo [id] com [stamp]; `false` se já estava marcado
  /// (repetição no mesmo elemento).
  bool _markAttribute(int id, int stamp) {
    final stamps = _attributeStamps;
    while (stamps.length <= id) {
      stamps.add(0);
    }
    if (stamps[id] == stamp) return false;
    stamps[id] = stamp;
    return true;
  }

  void _pushPrefix(String prefix, int namespace) {
    _prefixes.add(prefix);
    (_prefixScopes[prefix] ??= []).add(namespace);
  }

  void _endTag(String name) {
    if (_openNames.isEmpty || _openNames.last != name) {
      policy.endTagMismatch(this, name);
      return;
    }
    _close();
  }

  /// Fecha o elemento aberto mais interno e o seu escopo de namespaces.
  void _close() {
    builder.endElement();
    final frame = _frames.removeLast();
    if (_prefixes.length > frame) {
      for (var i = _prefixes.length - 1; i >= frame; i--) {
        _prefixScopes[_prefixes[i]]!.removeLast();
      }
      _prefixes.length = frame;
    }
    _defaults.removeLast();
    _openNames.removeLast();
  }

  /// Id do nome [qualified]; sem prefixo, vai para [unprefixed].
  int _resolve(String qualified, int unprefixed) {
    final colon = qualified.indexOf(':');
    if (colon <= 0) return builder.names.intern(unprefixed, qualified);
    final namespace = _prefixNamespace(qualified, colon);
    final cached = _qualified[qualified];
    if (cached != null && builder.names.namespaceOf(cached) == namespace) {
      return cached;
    }
    final local = namespace == _undeclaredNamespace
        ? qualified
        : qualified.substring(colon + 1);
    final id = builder.names.intern(namespace, local);
    _qualified[qualified] = id;
    return id;
  }

  int _undeclaredNamespace = -1;

  /// Namespace do prefixo `qualified[0, colon)`, pelo topo da pilha do
  /// prefixo (O(1); o prefixo de cada nome qualificado é extraído uma vez).
  int _prefixNamespace(String qualified, int colon) {
    if (_prefixes.isNotEmpty) {
      final prefix = _prefixOf[qualified] ??= qualified.substring(0, colon);
      final scope = _prefixScopes[prefix];
      if (scope != null && scope.isNotEmpty) return scope.last;
    }
    if (colon == 3 && qualified.startsWith('xml')) return Namespaces.xml;
    final wellKnown = colon == 4 && qualified.startsWith('epub')
        ? Namespaces.ops
        : colon == 5 && qualified.startsWith('xlink')
        ? Namespaces.xlink
        : -1;
    if (wellKnown >= 0) {
      if (_wellKnownReported & (1 << wellKnown) == 0) {
        _wellKnownReported |= 1 << wellKnown;
        _reportUndeclared(
          'undeclared prefix "${qualified.substring(0, colon)}"; '
          'using ${Namespaces.uriOf(wellKnown)}',
        );
      }
      return wellKnown;
    }
    final prefix = qualified.substring(0, colon);
    if ((_undeclared ??= {}).add(prefix)) {
      _reportUndeclared('undeclared prefix "$prefix"');
    }
    if (_undeclaredNamespace < 0) {
      _undeclaredNamespace = builder.names.internNamespace(
        Namespaces.undeclaredPrefixUri,
      );
    }
    return _undeclaredNamespace;
  }

  void _reportUndeclared(String message) => report(
    DiagnosticCodes.undeclaredPrefix,
    DiagnosticSeverity.info,
    message,
  );

  void _reportDropped() {
    if (_comments + _instructions + _doctypes == 0) return;
    diagnostics.add(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.droppedNodes,
        message:
            'discarded: $_comments comment(s), $_instructions '
            'processing instruction(s), $_doctypes doctype(s)',
        location: path,
      ),
    );
  }

  /// `xmlns` ou `xmlns:p`.
  static bool _isDeclaration(String name) =>
      name.startsWith('xmlns') &&
      (name.length == 5 || name.codeUnitAt(5) == 0x3A);

  static bool _isBlank(String value) {
    for (var i = 0; i < value.length; i++) {
      final c = value.codeUnitAt(i);
      if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) return false;
    }
    return true;
  }

  /// [value] sem caracteres proibidos no XML 1.0 (trocados por U+FFFD) e,
  /// se [attribute], com TAB, LF e CR trocados por espaço. Devolve o próprio
  /// [value] quando não há o que trocar (o caso comum, num laço curto).
  ///
  /// O laço rápido só desvia num controle, num surrogate isolado ou em
  /// U+FFFE/U+FFFF: a faixa U+E000–U+FFFD (pontuação de largura total do
  /// japonês, por exemplo) e os pares de surrogates válidos (emoji) passam
  /// sem alocar.
  static String _sanitize(String value, {required bool attribute}) {
    final length = value.length;
    for (var i = 0; i < length; i++) {
      final c = value.codeUnitAt(i);
      if (c < 0x20) {
        if (attribute || (c != 0x0A && c != 0x09 && c != 0x0D)) {
          return _sanitizeFrom(value, i, attribute);
        }
      } else if (c >= 0xD800) {
        if (c <= 0xDBFF &&
            i + 1 < length &&
            (value.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
          i++; // par válido
        } else if (c <= 0xDFFF || c >= 0xFFFE) {
          return _sanitizeFrom(value, i, attribute);
        }
      }
    }
    return value;
  }

  /// Caminho lento de [_sanitize], a partir do índice [from].
  static String _sanitizeFrom(String value, int from, bool attribute) {
    final length = value.length;
    final out = Uint16List(length);
    for (var j = 0; j < from; j++) {
      out[j] = value.codeUnitAt(j);
    }
    var changed = false;
    for (var i = from; i < length; i++) {
      final c = value.codeUnitAt(i);
      var unit = c;
      if (c < 0x20) {
        if (c == 0x09 || c == 0x0A || c == 0x0D) {
          if (attribute) unit = 0x20;
        } else {
          unit = 0xFFFD;
        }
      } else if (c >= 0xD800) {
        if (c <= 0xDBFF &&
            i + 1 < length &&
            (value.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
          // Par de surrogates válido: copia os dois.
          out[i] = c;
          out[++i] = value.codeUnitAt(i);
          continue;
        }
        if (c <= 0xDFFF || c >= 0xFFFE) unit = 0xFFFD;
      }
      if (unit != c) changed = true;
      out[i] = unit;
    }
    return changed ? String.fromCharCodes(out) : value;
  }
}

/// [text] com CRLF e CR isolado trocados por LF (XML 1.0 §2.11).
String normalizeLineEnds(String text) {
  final length = text.length;
  final out = Uint16List(length);
  var n = 0;
  for (var i = 0; i < length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x0D) {
      out[n++] = 0x0A;
      if (i + 1 < length && text.codeUnitAt(i + 1) == 0x0A) i++;
    } else {
      out[n++] = c;
    }
  }
  return String.fromCharCodes(out, 0, n);
}
