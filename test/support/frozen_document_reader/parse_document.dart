// Cópia congelada de lib/src/features/document/data/parse_document.dart,
// do commit f625ea9f, só para o teste diferencial dos capítulos: o leitor de
// lib/ tem de dar a mesma árvore e os mesmos diagnósticos. Não usar fora dos
// testes nem consertar aqui.
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/head_extractor.dart';
import 'package:galley/src/features/document/domain/document_head.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/document/domain/tree_builder.dart';
import 'package:meta/meta.dart';
import 'package:xml/xml.dart';

import 'event_adapter.dart';
import 'recovery.dart';

/// Lê o documento em [path] do [book] e monta a árvore.
///
/// O media-type vem do manifest (sem item, `application/xhtml+xml`). Os
/// diagnósticos do documento também são repassados a [sink]. Um media-type
/// fora de `application/xhtml+xml`, `text/html` e `image/svg+xml` lança
/// [ArgumentError] (erro de programação do chamador); um [path] ausente do
/// livro propaga a `ResourceNotFoundException` de [EpubBook.resource].
///
/// Aplica os limites do livro (`EpubBook.limits`): acima de
/// `ZipLimits.maxContentDocumentSize` declarados, lança
/// [ArchiveLimitExceededException] sem ler o recurso ([checkContentSize]);
/// acima de `ZipLimits.maxDocumentNodes`, o mesmo, pelo
/// [frozenParseDocumentBytes]. Fora isso, nunca lança por conteúdo.
Future<ParsedDocument> parseDocument(
  EpubBook book,
  String path, {
  DiagnosticSink? sink,
}) async {
  final mediaType =
      book.manifestItemByPath(path)?.mediaType ?? 'application/xhtml+xml';
  if (!_supportedMediaTypes.contains(mediaType)) {
    throw ArgumentError.value(
      mediaType,
      'mediaType',
      'the document "$path" is not XHTML, HTML or SVG',
    );
  }
  checkContentSize(book, path);
  final bytes = await book.resource(path);
  final document = frozenParseDocumentBytes(
    bytes,
    path: path,
    mediaType: mediaType,
    maxNodes: book.limits.maxDocumentNodes,
  );
  if (sink != null) {
    document.diagnostics.forEach(sink.report);
  }
  return document;
}

/// Lança [ArchiveLimitExceededException] se o tamanho declarado de [path]
/// no zip do [book] passa de `ZipLimits.maxContentDocumentSize`, sem ler o
/// recurso. Um caminho fora do zip conta como 0 (a leitura falha depois).
void checkContentSize(EpubBook book, String path) {
  final size = book.resourceStamp(path)?.size ?? 0;
  final max = book.limits.maxContentDocumentSize;
  if (size > max) {
    throw ArchiveLimitExceededException(
      'The document "$path" declares $size bytes; the limit is $max.',
    );
  }
}

const Set<String> _supportedMediaTypes = {
  'application/xhtml+xml',
  'text/html',
  'image/svg+xml',
};

/// Lê os [bytes] de um documento XHTML/HTML/SVG e monta a árvore.
///
/// Função pura e segura para isolate: devolve a árvore e os diagnósticos
/// como dados e só lança [ArchiveLimitExceededException], quando a árvore
/// passa de [maxNodes] nós (qualquer outra falha vira o documento
/// irrecuperável). [path] é o caminho do documento no EPUB, usado
/// como local dos diagnósticos. [mediaType] é o do item do manifest.
///
/// O documento passa primeiro pelo caminho estrito. Se ele não é XML bem
/// formado, é lido de novo pelo modo tolerante ([TolerantRepairPolicy]),
/// com `document.recovered` (warning, na linha do erro original). Um
/// `text/html` vai direto para o modo tolerante, sem esse diagnóstico. Em
/// ambos os casos, [ParsedDocument.recovered] é `true`.
///
/// Um documento sem conteúdo (vazio, só espaços ou sem elemento nem texto)
/// vira uma árvore com `<html>` e `<body>` virtuais e vazios, com o
/// diagnóstico `document.unparseable`. Um defeito interno (exceção que
/// não é [XmlException]) também vira esse documento, com
/// [ParsedDocument.internalError] preenchido: sinal de bug do Galley.
ParsedDocument frozenParseDocumentBytes(
  Uint8List bytes, {
  required String path,
  String mediaType = 'application/xhtml+xml',
  int maxNodes = kDefaultMaxDocumentNodes,
}) {
  return guardParse(path, () {
    final text = decodeText(bytes);
    XmlException? failure;
    String? normalized;
    if (mediaType != 'text/html') {
      switch (_tryStrict(text, path, maxNodes)) {
        case (final ParsedDocument document, _, _):
          return document;
        case (_, final XmlException e, final String source):
          failure = e;
          normalized = source;
      }
    }
    final adapter = EventAdapter(
      path: path,
      policy: TolerantRepairPolicy(html: mediaType == 'text/html'),
      maxNodes: maxNodes,
    );
    return _assemble(
      adapter,
      normalized ?? text,
      path,
      failure,
      lineEndsNormalized: normalized != null,
    );
  });
}

/// Leitura estrita de [text]: o documento, ou o erro e o texto com as
/// quebras de linha já normalizadas, que o tolerante reaproveita em vez de
/// varrê-lo de novo. Separada para que o adaptador estrito (e a árvore
/// parcial dele) não fique vivo durante a leitura tolerante.
(ParsedDocument?, XmlException?, String) _tryStrict(
  String text,
  String path,
  int maxNodes,
) {
  final strict = EventAdapter(path: path, maxNodes: maxNodes);
  try {
    return (_assemble(strict, text, path, null), null, text);
  } on XmlException catch (e) {
    return (null, e, strict.source);
  }
}

/// O catch-all de [frozenParseDocumentBytes]: roda [body] e transforma qualquer
/// exceção, fora a [ArchiveLimitExceededException] (relançada), no
/// documento irrecuperável de [path].
///
/// Uma [XmlException] é conteúdo ruim; qualquer outra coisa é defeito
/// interno e também preenche [ParsedDocument.internalError] com o tipo da
/// exceção. Separado só para os testes exercitarem esse caminho, que o
/// parse real não alcança sem um bug.
@visibleForTesting
ParsedDocument guardParse(String path, ParsedDocument Function() body) {
  try {
    return body();
  } on XmlException catch (e) {
    return _unparseable(path, e.message);
  } on ArchiveLimitExceededException {
    // Teto de nós: o capítulo falha (e fica indisponível), em vez de virar
    // um documento vazio que pareceria lido.
    rethrow;
  } on Object catch (e) {
    // Contrato "nunca lança": um defeito inesperado também vira capítulo
    // vazio, em vez de exceção crua, marcado como erro interno.
    final type = '${e.runtimeType}';
    return _unparseable(path, 'unexpected error ($type)', internalError: type);
  }
}

/// Monta a árvore de [text] com [adapter] e extrai o `<head>`. [failure],
/// se houver, é o erro do caminho estrito que levou ao modo tolerante.
ParsedDocument _assemble(
  EventAdapter adapter,
  String text,
  String path,
  XmlException? failure, {
  bool lineEndsNormalized = false,
}) {
  final tree = adapter.run(text, lineEndsNormalized: lineEndsNormalized);
  final diagnostics = <Diagnostic>[];
  if (failure != null) {
    final line = _lineOf(failure) ?? adapter.firstReportLine;
    diagnostics.add(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.recovered,
        message:
            'malformed document (${failure.message}); '
            'read in lenient mode',
        location: line == null ? path : '$path:$line',
      ),
    );
  }
  diagnostics.addAll(adapter.diagnostics);
  final head = extractHead(
    tree,
    documentPath: path,
    sink: _ListSink(diagnostics),
  );
  return ParsedDocument(
    path: path,
    tree: tree,
    head: head,
    diagnostics: diagnostics,
    recovered: !adapter.policy.validating,
  );
}

/// Linha do erro do `package:xml`, se ele trouxer a posição.
int? _lineOf(XmlException e) => switch (e) {
  XmlFormatException(buffer: _?, position: _?, :final line) => line,
  _ => null,
};

/// Documento irrecuperável: `<html><body/></html>` virtuais.
ParsedDocument _unparseable(
  String path,
  String reason, {
  String? internalError,
}) {
  final builder = TreeBuilder();
  final names = builder.names;
  builder
    ..startElement(names.intern(Namespaces.xhtml, 'html'), virtual: true)
    ..startElement(names.intern(Namespaces.xhtml, 'body'), virtual: true)
    ..endElement()
    ..endElement();
  return ParsedDocument(
    path: path,
    tree: builder.build(),
    head: DocumentHead.empty,
    diagnostics: [
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.unparseable,
        message: 'unrecoverable document: $reason',
        location: path,
      ),
    ],
    recovered: true,
    internalError: internalError,
  );
}

/// Sink que acrescenta numa lista existente.
final class _ListSink implements DiagnosticSink {
  _ListSink(this._list);

  final List<Diagnostic> _list;

  @override
  void report(Diagnostic diagnostic) => _list.add(diagnostic);
}
