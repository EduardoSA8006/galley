/// O trabalho do worker (spec §8.1, §8.14.1), em Dart puro e sem isolate:
/// lê cada item do spine (SP3), casa as folhas e calcula o estilo (SP4) e
/// monta a árvore de caixas, o resumo e a paleta. Roda **dentro** do
/// worker (`IsolateChapterSource`) ou no mesmo isolate nos testes
/// (`InProcessChapterSource`); nunca no isolate raiz em produção.
library;

import 'dart:collection';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/crypto/sha1.dart';
import 'package:galley/src/features/container/data/epub_origin.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/data/epub_resources.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart'
    as cascade
    show restyle;
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

/// Capítulos cujo [MatchedDocument] (com o documento) o worker guarda para
/// o `restyle` (LRU; decide a pendência "retenção do `MatchedDocument`").
/// São os pedidos por `chapter`: a janela de leitura. Um casamento que o
/// ambiente novo invalida (`isValidFor` falso) é refeito.
const int kRetainedMatchedChapters = 8;

/// Media types de documento que o SP3 lê.
const Set<String> _documentTypes = {
  'application/xhtml+xml',
  'text/html',
  'image/svg+xml',
};

/// Reabre o livro de [origin] com os limites da abertura original. Os
/// diagnósticos da reabertura não vão para lugar nenhum (o raiz já
/// recebeu os da abertura); os dos acessos posteriores vão para [sink].
Future<EpubBook> reopenBook(EpubOrigin origin, DiagnosticSink sink) async {
  final gate = _GateSink(sink);
  final book = switch (origin) {
    EpubFileOrigin(:final path, :final limits) => await EpubBook.open(
      path,
      diagnostics: gate,
      limits: limits,
    ),
    EpubBytesOrigin(:final bytes, :final limits) => await EpubBook.fromBytes(
      bytes,
      diagnostics: gate,
      limits: limits,
    ),
  };
  gate.open = true;
  return book;
}

/// Descarta tudo até [open]; depois repassa.
final class _GateSink implements DiagnosticSink {
  _GateSink(this._target);

  final DiagnosticSink _target;
  bool open = false;

  @override
  void report(Diagnostic diagnostic) {
    if (open) _target.report(diagnostic);
  }
}

/// O capítulo entregue: a entrada do paginador e os representantes dos
/// estilos (o raiz os guarda por época para pedir a paleta depois).
final class PipelineChapter {
  /// Cria o resultado.
  const PipelineChapter(this.input, this.representatives);

  /// Documento, estilo, caixas, resumo, paleta e época.
  final ChapterInput input;

  /// Representantes dos estilos de `input.styled`.
  final StyleRepresentatives representatives;
}

/// Um capítulo lido e casado (e o estilo nas preferências atuais).
final class _Chapter {
  _Chapter(this.document, this.matched);

  final ParsedDocument document;
  final MatchedDocument matched;

  /// Estilo nas preferências atuais (`null` = refazer).
  StyledDocument? styled;

  /// Resumo de [styled] (`null` = calcular).
  ChapterSummary? summary;
}

/// O worker de um livro, sem isolate: mesma superfície do `ChapterSource`
/// (cada operação atende um pedido). Os diagnósticos de tudo (leitura,
/// folhas, casamento, `restyle`, caixas e acessos ao livro reaberto) vão
/// para o `sink` de [start], sem deduplicar (quem deduplica é o raiz).
final class ChapterPipeline {
  ChapterPipeline._(
    this._book,
    this._ownsBook,
    this._context,
    this._css,
    this._preferences,
    this._environment,
    this._sink,
  );

  /// Prepara o livro [book]: pré-carrega as folhas `text/css` do manifest
  /// (o `BookStyleContext` resolve síncrono; folha fora do manifest →
  /// `css.missingStyleSheet`) e usa a chave `identificador único|OPF`.
  /// Com [ownsBook], [close] fecha o livro.
  static Future<ChapterPipeline> start(
    EpubBook book, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
    required DiagnosticSink sink,
    bool ownsBook = false,
  }) async {
    final css = <String, Uint8List>{};
    final read = resourceBytesOver(book.resource);
    for (final item in book.manifest.values) {
      if (item.mediaType != 'text/css') continue;
      final bytes = await read(item.path);
      if (bytes != null) css[item.path] = bytes;
    }
    final context = BookStyleContext(
      resolve: (path) => css[path],
      bookKey: '${book.metadata.uniqueIdentifier ?? ''}|${book.packagePath}',
    );
    return ChapterPipeline._(
      book,
      ownsBook,
      context,
      css,
      preferences,
      environment,
      sink,
    );
  }

  final EpubBook _book;
  final bool _ownsBook;
  final BookStyleContext _context;

  /// Bytes das folhas `text/css` do manifest.
  final Map<String, Uint8List> _css;
  final DiagnosticSink _sink;

  /// Se alguma folha ou documento do livro cita `prefers-color-scheme`
  /// (`null` = ainda não procurado).
  bool? _usesColorScheme;
  ReaderPreferences _preferences;
  StyleEnvironment _environment;

  /// Os casamentos guardados, do menos ao mais recentemente pedido.
  final LinkedHashMap<int, _Chapter> _retained = LinkedHashMap();

  /// Capítulos com o casamento guardado (do menos ao mais recente).
  Iterable<int> get retainedSpines => _retained.keys;

  /// O capítulo [spine] pronto, com a época [epoch].
  Future<PipelineChapter> chapter(int spine, {required int epoch}) async {
    final c = await _load(spine, retain: true);
    final styled = c.styled!;
    final tree = c.document.tree;
    final boxes = buildBoxTree(c.document, styled, sink: _sink);
    return PipelineChapter(
      ChapterInput(
        document: c.document,
        styled: styled,
        boxes: boxes,
        summary: _summaryOf(c),
        colors: ChapterColors.of(styled, tree: tree),
        styleEpoch: epoch,
      ),
      StyleRepresentatives.of(styled, tree: tree),
    );
  }

  /// O resumo do capítulo [spine] no estilo atual.
  Future<ChapterSummary> summary(int spine) async =>
      _summaryOf(await _load(spine, retain: false));

  /// A paleta do estilo atual de [spine] no espaço de [representatives].
  Future<ChapterColors> colors(
    int spine,
    StyleRepresentatives representatives,
  ) async {
    final c = await _load(spine, retain: false);
    return ChapterColors.remapFrom(representatives, c.styled!);
  }

  /// A estatística de texto de [spine].
  Future<ChapterStats> stats(int spine) async {
    final c = await _load(spine, retain: false);
    return chapterStats(c.document, c.styled!);
  }

  /// Emite os totais dos diagnósticos de folha omitidos no livro
  /// (`BookStyleContext.flush`); chamado no fim das estatísticas.
  void flushStyleDiagnostics() => _context.flush(sink: _sink);

  /// Idiomas de [spine] e o do livro.
  Future<Set<String>> languages(int spine) async {
    final c = await _load(spine, retain: false);
    return documentLanguages(
      c.document,
      bookLanguage: _book.metadata.languages.firstOrNull,
    );
  }

  /// O elemento com `id` [id] em [spine], ou `null`.
  Future<int?> nodeOfId(int spine, String id) async =>
      (await _load(spine, retain: false)).document.tree.elementById(id);

  /// Dimensões das imagens em [paths].
  Future<Map<String, ImageSize?>> imageSizes(List<String> paths) =>
      resolveImageSizes(paths, resourceBytesOver(_book.resource));

  /// Bytes de [path] (fontes desofuscadas), ou `null`.
  Future<Uint8List?> resource(String path) =>
      resourceBytesOver(_book.resource)(path);

  /// SHA-1 hexadecimal dos bytes de [path], ou `null`.
  Future<String?> digest(String path) async {
    final bytes = await resource(path);
    if (bytes == null) return null;
    final sb = StringBuffer();
    for (final b in sha1(bytes)) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Troca preferências e ambiente; ver `ChapterSource.restyle`.
  ///
  /// [RestyleKind.colorsOnly] quando as preferências são iguais ou só o
  /// tema difere, o tamanho da página é o mesmo, nenhum casamento guardado
  /// fica inválido, o `layoutStyleHash` de nenhum guardado muda e, se o
  /// `colorScheme` mudou, nenhuma folha do livro (do manifest ou `<style>`
  /// de um item do spine) cita `prefers-color-scheme`; senão
  /// [RestyleKind.metrics]. Casamentos invalidados pelo ambiente saem.
  ///
  /// A última condição vale para os capítulos fora do LRU (e para o worker
  /// recriado, de LRU vazio): a única media feature que depende do
  /// `colorScheme` é `prefers-color-scheme`, então um livro sem ela não
  /// muda de métrica com o esquema. A procura é textual e conservadora
  /// (qualquer bloco, mesmo só de cor, dá `metrics`) e lê o livro inteiro
  /// uma vez por worker, na primeira troca de esquema.
  Future<RestyleKind> restyle(
    ReaderPreferences preferences,
    StyleEnvironment environment,
  ) async {
    final previous = _environment;
    var colorsOnly =
        (preferences == _preferences ||
            preferences.onlyColorsDiffer(_preferences)) &&
        environment.pageWidth == previous.pageWidth &&
        environment.pageHeight == previous.pageHeight;
    if (colorsOnly &&
        environment.colorScheme != previous.colorScheme &&
        await _bookUsesColorScheme()) {
      colorsOnly = false;
    }
    _preferences = preferences;
    _environment = environment;
    final invalid = <int>[];
    for (final MapEntry(key: spine, value: c) in _retained.entries) {
      if (!c.matched.isValidFor(environment)) {
        invalid.add(spine);
        colorsOnly = false;
        continue;
      }
      final old = c.styled;
      final oldHash = old == null ? null : _summaryOf(c).styleHash;
      c
        ..styled = null
        ..summary = null;
      if (!colorsOnly || oldHash == null) continue;
      _style(c);
      if (c.summary!.styleHash != oldHash) colorsOnly = false;
    }
    invalid.forEach(_retained.remove);
    return colorsOnly ? RestyleKind.colorsOnly : RestyleKind.metrics;
  }

  /// Procura `prefers-color-scheme` nas folhas do manifest e nos
  /// documentos do spine (resultado guardado).
  Future<bool> _bookUsesColorScheme() async {
    final known = _usesColorScheme;
    if (known != null) return known;
    bool cites(Uint8List bytes) =>
        decodeText(bytes).toLowerCase().contains('prefers-color-scheme');
    var found = _css.values.any(cites);
    if (!found) {
      final read = resourceBytesOver(_book.resource);
      for (final item in _book.spine.items) {
        if (!_documentTypes.contains(item.item.mediaType)) continue;
        final bytes = await read(item.item.path);
        if (bytes != null && cites(bytes)) {
          found = true;
          break;
        }
      }
    }
    return _usesColorScheme = found;
  }

  /// Fecha o livro, se é deste worker.
  Future<void> close() async {
    _retained.clear();
    if (_ownsBook) await _book.close();
  }

  /// O capítulo [spine] casado e estilizado no ambiente e nas preferências
  /// atuais; com [retain], entra (ou sobe) no LRU dos guardados.
  Future<_Chapter> _load(int spine, {required bool retain}) async {
    var c = _retained[spine];
    if (c != null && !c.matched.isValidFor(_environment)) {
      _retained.remove(spine);
      c = null;
    }
    c ??= await _match(spine);
    if (c.styled == null) _style(c);
    if (retain) {
      _retained
        ..remove(spine)
        ..[spine] = c;
      while (_retained.length > kRetainedMatchedChapters) {
        _retained.remove(_retained.keys.first);
      }
    }
    return c;
  }

  Future<_Chapter> _match(int spine) async {
    final items = _book.spine.items;
    if (spine < 0 || spine >= items.length) {
      throw InvalidPositionException(
        'item $spine fora do spine (${items.length} itens)',
      );
    }
    final item = items[spine].item;
    final ParsedDocument document;
    if (_documentTypes.contains(item.mediaType)) {
      document = parseDocumentBytes(
        await _book.resource(item.path),
        path: item.path,
        mediaType: item.mediaType,
      );
    } else {
      // Item do spine que não é documento (ex.: uma imagem): capítulo
      // vazio, com o `document.unparseable` do documento sem conteúdo.
      document = parseDocumentBytes(Uint8List(0), path: item.path);
    }
    document.diagnostics.forEach(_sink.report);
    return _Chapter(
      document,
      matchDocument(_context, document, _environment, sink: _sink),
    );
  }

  void _style(_Chapter c) {
    c
      ..styled = cascade.restyle(c.matched, _preferences, sink: _sink)
      ..summary = null;
    _summaryOf(c);
  }

  ChapterSummary _summaryOf(_Chapter c) => c.summary ??= ChapterSummary.of(
    ChapterInput(document: c.document, styled: c.styled!),
  );
}
