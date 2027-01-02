/// O trabalho do worker (spec §8.1, §8.14.1), em Dart puro e sem isolate:
/// lê cada item do spine (SP3), casa as folhas e calcula o estilo (SP4) e
/// monta a árvore de caixas, o resumo e a paleta. Roda **dentro** do
/// worker (`IsolateChapterSource`) ou no mesmo isolate nos testes
/// (`InProcessChapterSource`); nunca no isolate raiz em produção.
library;

import 'dart:convert';
import 'dart:collection';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/epub_origin.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/manifest.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/data/epub_resources.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart'
    as quote_match;
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart'
    show searchSkipRanges;
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart'
    as cascade
    show restyle;
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:meta/meta.dart';

/// Capítulos cujo [MatchedDocument] (com o documento) o worker guarda para
/// o `restyle` (LRU; decide a pendência "retenção do `MatchedDocument`").
/// São os pedidos por `chapter`: a janela de leitura. Um casamento que o
/// ambiente novo invalida (`isValidFor` falso) é refeito.
const int kRetainedMatchedChapters = 8;

/// Teto, em bytes, do cache de texto do livro no worker (o texto de
/// leitura de cada capítulo, montado na passagem `stats()` da abertura, e
/// o texto normalizado da última busca). Um texto que não cabe é refeito
/// sob demanda (`reading.textCacheLimited`); um normalizado que não cabe
/// não é guardado (em silêncio) e é refeito a cada busca.
const int kSearchTextCacheBytes = 32 << 20;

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

/// O capítulo entregue: a entrada do paginador, os representantes dos
/// estilos (o raiz os guarda por época para pedir a paleta depois) e o
/// texto de leitura.
final class PipelineChapter {
  /// Cria o resultado.
  const PipelineChapter(
    this.input,
    this.representatives, {
    required this.readingVersion,
    this.reading,
  });

  /// Documento, estilo, caixas, resumo, paleta e época.
  final ChapterInput input;

  /// Representantes dos estilos de `input.styled`.
  final StyleRepresentatives representatives;

  /// Versão do texto de leitura de `input` neste worker.
  final int readingVersion;

  /// O texto de leitura, ou `null` se o raiz já tem a versão
  /// [readingVersion] (sem cópia).
  final ChapterReading? reading;
}

/// O texto de leitura de um capítulo: a versão e o texto, ou `null` se o
/// raiz já tem a versão (sem cópia).
final class PipelineReading {
  /// Cria o resultado.
  const PipelineReading(this.version, this.reading);

  /// Versão do texto neste worker.
  final int version;

  /// O texto, ou `null` se o raiz já tem [version].
  final ChapterReading? reading;
}

/// A estatística de um capítulo e os textos de leitura que o pedido
/// refez: os de capítulos que o raiz já tem e que ganharam chamadas de
/// outros arquivos ao recolher as deste (o raiz troca o que tem e os
/// anuncia, sem esperar um `reading`).
final class PipelineStats {
  /// Cria o resultado.
  const PipelineStats(this.stats, [this.readings = const []]);

  /// A estatística do capítulo.
  final ChapterStats stats;

  /// Textos novos de outros capítulos (cada um com o texto).
  final List<PipelineReading> readings;
}

/// O fragmento de uma nota e os representantes do estilo dele (o raiz os
/// guarda pela época do fragmento, como a de um capítulo).
final class PipelineNote {
  /// Cria o resultado.
  const PipelineNote(this.fragment, this.representatives);

  /// O fragmento.
  final NoteFragment fragment;

  /// Representantes dos estilos de `fragment.input.styled`.
  final StyleRepresentatives representatives;
}

/// Uma tabela sozinha e os representantes do estilo dela (como
/// [PipelineNote]).
final class PipelineTable {
  /// Cria o resultado.
  const PipelineTable(this.input, this.representatives);

  /// O capítulo da tabela, com as caixas só dela.
  final ChapterInput input;

  /// Representantes dos estilos de `input.styled`.
  final StyleRepresentatives representatives;
}

/// Um capítulo lido e casado (e o estilo nas preferências atuais).
final class _Chapter {
  _Chapter(this.document, this.links, this.matched);

  final ParsedDocument document;

  /// Os links e as notas ocultas (só dependem do documento).
  final ChapterLinks links;
  final MatchedDocument matched;

  /// Estilo nas preferências atuais (`null` = refazer).
  StyledDocument? styled;

  /// Resumo de [styled] (`null` = calcular).
  ChapterSummary? summary;

  /// O texto de leitura (`null` = montar), a versão dele, o estilo de que
  /// saiu e a versão das chamadas de outros arquivos com que foi montado:
  /// um `restyle` só o refaz se o estilo novo muda o texto, e uma chamada
  /// nova para o arquivo o refaz.
  ChapterReading? reading;
  int readingVersion = 0;
  StyledDocument? readingStyled;
  int readingIncoming = 0;
}

/// O modo de um texto normalizado: a dobra `(caixa, acentos)` e se é o da
/// busca (`false`, `normalizeForSearch`) ou o das citações (`true`,
/// `normalizeForQuote`).
typedef _NormKey = (bool foldCase, bool foldDiacritics, bool quote);

/// Uma entrada do cache de texto do livro: o texto de leitura (com a versão
/// e o estilo de que saiu), os normalizados por modo e o que diz se ainda
/// vale.
final class _TextEntry {
  _TextEntry(
    this.reading,
    this.version,
    this.styled,
    this.validity,
    this.incomingVersion,
  ) : bytes = _bytesOf(reading, styled);

  final ChapterReading reading;
  final int version;

  /// O estilo de que [reading] saiu (para conferir com `sameReadingStyle`).
  StyledDocument styled;

  /// A mídia do casamento de que [reading] saiu.
  MediaValidity validity;

  /// A versão das chamadas de outros arquivos de [reading] (só os papéis
  /// dependem dela, não o texto: a busca a ignora).
  int incomingVersion;

  /// Um `restyle` mudou a mídia de um jeito que o casamento não vale mais:
  /// conferir o estilo novo antes de usar.
  bool unchecked = false;

  /// Os textos normalizados guardados, um por modo.
  final Map<_NormKey, NormalizedText> normalized = {};

  /// Bytes de [reading] e de [styled] (sem [normalized]).
  int bytes;

  static int _bytesOf(ChapterReading reading, StyledDocument styled) =>
      reading.text.retainedBytes +
      reading.links.entries.length * 48 +
      styled.retainedBytes;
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
    this._textCacheBytes,
  );

  /// Prepara o livro [book]: pré-carrega as folhas `text/css` do manifest
  /// (o `BookStyleContext` resolve síncrono; folha fora do manifest →
  /// `css.missingStyleSheet`) e usa a chave `identificador único|OPF`.
  /// Com [ownsBook], [close] fecha o livro. [textCacheBytes] é o teto do
  /// cache de texto (outro valor só nos testes).
  static Future<ChapterPipeline> start(
    EpubBook book, {
    required ReaderPreferences preferences,
    required StyleEnvironment environment,
    required DiagnosticSink sink,
    bool ownsBook = false,
    @visibleForTesting int textCacheBytes = kSearchTextCacheBytes,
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
      bookKey: book.contentFingerprint,
    );
    return ChapterPipeline._(
      book,
      ownsBook,
      context,
      css,
      preferences,
      environment,
      sink,
      textCacheBytes,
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

  /// Quantos documentos [_match] já leu e casou (só para testes).
  @visibleForTesting
  int get debugMatchCount => _matchCount;
  int _matchCount = 0;

  /// O prefixo das famílias de fontes embutidas deste livro (só para
  /// testes).
  @visibleForTesting
  String get debugFontPrefix => _context.fontPrefix;

  /// O item do spine do arquivo de notas guardado, ou `null` (só para
  /// testes).
  @visibleForTesting
  int? get debugNoteTargetSpine => _noteTarget?.$1;

  /// O último arquivo-alvo de nota fora da janela de leitura (item do
  /// spine e capítulo casado), fora de [_retained] para não mexer na
  /// janela: notas de fim num arquivo próprio (`notas.xhtml`) não relêem
  /// nem recasam o arquivo a cada toque. Um só arquivo; sai num `restyle`
  /// de métricas e no [close].
  (int, _Chapter)? _noteTarget;

  /// Última versão de texto de leitura dada (única neste worker).
  int _readingVersions = 0;

  /// Item do spine de cada caminho (`null` = ainda não montado).
  Map<String, int>? _spineOfPath;

  /// O sumário agrupado por arquivo (`null` = nenhum arquivo lido ainda).
  TocEntries? _tocEntries;

  /// Arquivos cujos lugares do sumário já foram achados neste worker, e os
  /// achados que ainda não saíram ([takeTocPlaces]).
  final Set<int> _tocPlaced = {};
  List<TocPlaces> _newTocPlaces = const [];

  /// Alvos da navegação do livro (sumário e marcos): (caminho, `id`),
  /// lidos uma vez por livro.
  Set<(String, String)>? _navTargets;

  /// Alvos já avisados por [noteFragment] (código + alvo).
  final Set<String> _reportedTargets = {};
  bool _heuristicReported = false;

  // ------------------------------------------------- cache de texto

  /// Teto do cache de texto ([kSearchTextCacheBytes]).
  final int _textCacheBytes;

  /// O cache de texto do livro, por item do spine. Uma entrada só sai
  /// quando é refeita (ou no [close]): passado o teto, o texto novo não
  /// entra, e num percurso em ordem do spine um prefixo do livro fica
  /// quente, sem a inundação de um LRU.
  final Map<int, _TextEntry> _texts = {};

  /// Normalizados guardados, por (capítulo, modo), do mais antigo ao mais
  /// novo (o primeiro a sair quando um texto novo precisa do espaço, ou
  /// quando o normalizado é de outro modo).
  final LinkedHashSet<(int, _NormKey)> _normalizedOrder = LinkedHashSet();

  /// Bytes do cache (textos, estilos e normalizados) e só dos normalizados.
  int _textBytes = 0;
  int _normalizedBytes = 0;
  bool _textLimitReported = false;
  int _textBuilds = 0;
  int _normalizations = 0;

  // ------------------------------------- chamadas entre arquivos

  /// Chamadas de outros arquivos: caminho do alvo → `id` → sinais de cada
  /// chamada (todo link interno para outro arquivo, recolhido pelo
  /// [stats] do capítulo dele).
  final Map<String, Map<String, List<NoteCallSignals>>> _incoming = {};

  /// Versão das chamadas recebidas por caminho (sobe a cada capítulo que
  /// traz chamada nova para ele; 0 = nenhuma).
  final Map<String, int> _incomingVersions = {};

  /// Capítulos cujas chamadas já foram recolhidas.
  final Set<int> _callsFrom = {};

  /// Versão do texto de leitura entregue ao raiz por capítulo (por
  /// [chapter] ou [reading]): a que o raiz pode ter guardado.
  final Map<int, int> _rootReadings = {};

  /// Quantos textos de leitura foram montados (só para testes).
  @visibleForTesting
  int get debugTextBuilds => _textBuilds;

  /// Bytes do cache de texto (só para testes).
  @visibleForTesting
  int get debugTextCacheBytes => _textBytes;

  /// Quantos textos normalizados a busca e as citações montaram (só para
  /// testes).
  @visibleForTesting
  int get debugNormalizations => _normalizations;

  /// Os modos `(caixa, acentos, citação)` com normalizado guardado em
  /// [spine] (só para testes).
  @visibleForTesting
  Set<(bool, bool, bool)> debugNormalizedModes(int spine) => {
    ...?_texts[spine]?.normalized.keys,
  };

  /// Se a entrada de [spine] no cache de texto espera conferência, ou
  /// `null` sem entrada (só para testes).
  @visibleForTesting
  bool? debugTextUnchecked(int spine) => _texts[spine]?.unchecked;

  /// O capítulo [spine] pronto, com a época [epoch]; o texto de leitura
  /// vai junto, salvo se o raiz já tem a versão [knownReading].
  Future<PipelineChapter> chapter(
    int spine, {
    required int epoch,
    int knownReading = 0,
  }) async {
    final c = await _load(spine, retain: true);
    final styled = c.styled!;
    final tree = c.document.tree;
    final boxes = buildBoxTree(c.document, styled, sink: _sink);
    final reading = _readingOf(c, spine);
    _rootReadings[spine] = c.readingVersion;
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
      readingVersion: c.readingVersion,
      reading: c.readingVersion == knownReading ? null : reading,
    );
  }

  /// O texto de leitura de [spine] no estilo atual, salvo se o raiz já tem
  /// a versão [knownReading].
  Future<PipelineReading> reading(int spine, {int knownReading = 0}) async {
    final c = await _load(spine, retain: false);
    final reading = _readingOf(c, spine);
    _rootReadings[spine] = c.readingVersion;
    return PipelineReading(
      c.readingVersion,
      c.readingVersion == knownReading ? null : reading,
    );
  }

  /// O fragmento da nota chamada pelo `<a>` [callElement] de [spine], com
  /// a época [epoch], ou `null` (link comum, alvo inexistente ou fora do
  /// spine, extração vazia). Ver `ChapterSource.noteFragment`.
  Future<PipelineNote?> noteFragment(
    int spine,
    int callElement, {
    required bool callSuperscript,
    required int epoch,
  }) async {
    final call = await _load(spine, retain: false);
    final entry = call.links.linkAt(callElement);
    if (entry == null ||
        entry.element != callElement ||
        entry.kind != LinkKind.internal) {
      return null;
    }
    final callTree = call.document.tree;
    final callPath = call.document.path;
    final targetPath = entry.targetPath!;
    final id = entry.targetId;
    final targetSpine = _spineOf(targetPath);
    if (targetSpine == null) {
      _reportTarget(
        DiagnosticCodes.readingLinkTargetMissing,
        '$targetPath#${id ?? ''}',
        callPath,
        callElement,
        'link to a file outside the spine ($targetPath)',
      );
      return null;
    }
    if (id == null) return null;
    final _Chapter target;
    if (targetSpine == spine) {
      target = call;
    } else {
      try {
        target = await _load(targetSpine, retain: false, noteTarget: true);
      } on ArchiveLimitExceededException {
        // Arquivo de notas acima de um teto do `ZipLimits`: a nota não
        // abre, como um alvo inexistente. Se a exceção subisse, o pedido
        // (do capítulo da chamada) envenenaria o capítulo errado.
        return null;
      }
    }
    final targetTree = target.document.tree;
    final element = targetTree.elementById(id);
    if (element == null) {
      // No mesmo documento, o `linkPass` já avisou.
      if (targetSpine != spine) {
        _reportTarget(
          DiagnosticCodes.readingLinkTargetMissing,
          '$targetPath#$id',
          callPath,
          callElement,
          'link to a missing id ($targetPath#$id)',
        );
      }
      return null;
    }
    final detection = classifyNote(
      callTree: callTree,
      callElement: callElement,
      callSuperscript: callSuperscript,
      targetTree: targetTree,
      targetElement: element,
      targetIsNavTarget: _isNavTarget(targetPath, id),
      sameDocument: targetSpine == spine,
    );
    if (detection == null) return null;
    final extraction = extractNote(
      targetTree,
      element,
      callId: callIdOf(callTree, callElement),
      callLabel: textContentOf(callTree, callElement),
    );
    if (extraction == null) {
      if (detection == NoteDetection.semantic) {
        _reportTarget(
          DiagnosticCodes.readingNoteUnresolved,
          '$targetPath#$id',
          callPath,
          callElement,
          'note without readable content ($targetPath#$id)',
        );
      }
      return null;
    }
    if (detection == NoteDetection.heuristic && !_heuristicReported) {
      _heuristicReported = true;
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.readingNoteHeuristic,
          message: 'notes recognized by heuristics only (no markup)',
          location: nodeLocation(callPath, callElement),
        ),
      );
    }
    final styled = target.styled!;
    final boxes = buildBoxTree(
      target.document,
      styled,
      sink: _sink,
      fragment: BoxFragment(root: extraction.block, skip: extraction.skip),
    );
    return PipelineNote(
      NoteFragment(
        input: ChapterInput(
          document: target.document,
          styled: styled,
          boxes: boxes,
          summary: _summaryOf(target),
          colors: ChapterColors.of(styled, tree: targetTree),
          styleEpoch: epoch,
        ),
        target: DocumentPosition(targetSpine, element, 0),
        detection: detection,
      ),
      StyleRepresentatives.of(styled, tree: targetTree),
    );
  }

  /// A tabela do elemento [tableElement] de [spine], com a época [epoch], ou
  /// `null` se o nó não é uma tabela. Ver `ChapterSource.tableFragment`.
  Future<PipelineTable?> tableFragment(
    int spine,
    int tableElement, {
    required int epoch,
  }) async {
    final c = await _load(spine, retain: false);
    final styled = c.styled!;
    final boxes = buildTableBoxTree(
      c.document,
      styled,
      table: tableElement,
      sink: _sink,
    );
    if (boxes == null) return null;
    final tree = c.document.tree;
    return PipelineTable(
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

  /// O texto de leitura de [c] no estilo atual: o guardado em [c] ou no
  /// cache de texto, se foi montado com as mesmas chamadas de outros
  /// arquivos e o estilo novo dá o mesmo texto ([sameReadingStyle]); senão
  /// um novo, com versão nova.
  ChapterReading _readingOf(_Chapter c, int spine) {
    final styled = c.styled!;
    final path = c.document.path;
    final incoming = _incomingVersions[path] ?? 0;
    final old = c.reading;
    final from = c.readingStyled;
    if (old != null &&
        from != null &&
        c.readingIncoming == incoming &&
        sameReadingStyle(from, styled)) {
      c.readingStyled = styled;
      return old;
    }
    final e = _texts[spine];
    if (e != null &&
        e.incomingVersion == incoming &&
        sameReadingStyle(e.styled, styled)) {
      _restamp(e, styled, c.matched.validity, incoming);
      c
        ..reading = e.reading
        ..readingStyled = styled
        ..readingVersion = e.version
        ..readingIncoming = incoming;
      return e.reading;
    }
    _textBuilds++;
    final reading = ChapterReading(
      buildReadingText(
        spine,
        c.document.tree,
        styled,
        c.links,
        notes: NoteContext(
          path: path,
          incoming: _incoming[path] ?? const {},
          isNavTarget: _isNavTarget,
        ),
      ),
      c.links,
    );
    c
      ..reading = reading
      ..readingStyled = styled
      ..readingVersion = ++_readingVersions
      ..readingIncoming = incoming;
    // Uma entrada velha (chamadas ou estilo de antes) é trocada pela nova:
    // senão cada carga de fora da janela remontaria o texto e mandaria uma
    // cópia nova ao raiz.
    if (e != null) _storeText(spine, c, reading);
    return reading;
  }

  /// Recolhe as chamadas de [c] (o capítulo [spine]) para outros arquivos,
  /// uma vez por capítulo: os sinais de cada link interno com outro
  /// caminho, em [_incoming]. Cada caminho que ganha chamada sobe de
  /// versão; o texto dele, se o raiz já o tem, é refeito e devolvido (o
  /// raiz o troca sem pedir: `reading()` e o cache do raiz usam `peek`).
  Future<List<PipelineReading>> _collectCalls(int spine, _Chapter c) async {
    if (!_callsFrom.add(spine)) return const [];
    final tree = c.document.tree;
    final styled = c.styled!;
    final path = c.document.path;
    final changed = <String>{};
    for (final entry in c.links.entries) {
      final target = entry.targetPath;
      final id = entry.targetId;
      if (entry.kind != LinkKind.internal ||
          target == null ||
          id == null ||
          target == path) {
        continue;
      }
      final a = entry.element;
      final call = callSignals(
        tree,
        a,
        path: path,
        superscript: callIsSuperscript(tree, styled, a),
      );
      ((_incoming[target] ??= {})[id] ??= []).add(call);
      changed.add(target);
    }
    if (changed.isEmpty) return const [];
    final pushed = <PipelineReading>[];
    for (final target in changed) {
      _incomingVersions[target] = (_incomingVersions[target] ?? 0) + 1;
      final other = _spineOf(target);
      if (other == null || !_rootReadings.containsKey(other)) continue;
      final _Chapter o;
      try {
        // Como o arquivo de notas de um toque: fora da janela de leitura.
        o = await _load(other, retain: false, noteTarget: true);
      } on GalleyException {
        continue;
      }
      final reading = _readingOf(o, other);
      _rootReadings[other] = o.readingVersion;
      _storeText(other, o, reading);
      pushed.add(PipelineReading(o.readingVersion, reading));
    }
    return pushed;
  }

  // ------------------------------------------------- cache de texto

  /// Põe o texto de [c] (o capítulo [spine]) no cache, se não há entrada
  /// ou se a que há espera conferência depois de um `restyle`. Uma entrada
  /// de chamadas velhas fica: o texto não depende delas (a busca a usa),
  /// e só os papéis mudam, refeitos quando o raiz pede o texto.
  void _keepText(int spine, _Chapter c) {
    final e = _texts[spine];
    if (e != null && !e.unchecked && e.validity.isValidFor(_environment)) {
      return;
    }
    _storeText(spine, c, _readingOf(c, spine));
  }

  /// Guarda [reading], o texto de [c] (capítulo [spine]), no cache, pela
  /// política do teto; devolve a entrada, ou `null` se não coube (a velha,
  /// se ainda serve à busca, fica).
  _TextEntry? _storeText(int spine, _Chapter c, ChapterReading reading) {
    final old = _texts[spine];
    if (old != null && identical(old.reading, reading)) {
      _restamp(old, c.readingStyled!, c.matched.validity, c.readingIncoming);
      return old;
    }
    final entry = _TextEntry(
      reading,
      c.readingVersion,
      c.readingStyled!,
      c.matched.validity,
      c.readingIncoming,
    );
    // Política do teto (I1): os normalizados saem primeiro (refazem-se
    // barato), e o novo toma o lugar do velho; se nem assim cabe, o texto
    // novo não entra. O velho que só tem chamadas velhas fica: o texto é o
    // mesmo, e a busca o usa sem montar.
    final others = _textBytes - _normalizedBytes - (old?.bytes ?? 0);
    if (others + entry.bytes > _textCacheBytes) {
      _reportTextLimit(c.document.path);
      if (old != null &&
          (old.unchecked || !old.validity.isValidFor(_environment))) {
        _dropText(spine);
      }
      return null;
    }
    if (old != null) _dropText(spine);
    _texts[spine] = entry;
    _textBytes += entry.bytes;
    _evictNormalized();
    return entry;
  }

  /// [e] conferido com o estilo [styled] (da mídia [validity]) e as
  /// chamadas [incoming].
  void _restamp(
    _TextEntry e,
    StyledDocument styled,
    MediaValidity validity,
    int incoming,
  ) {
    if (!identical(e.styled, styled)) {
      final bytes = _TextEntry._bytesOf(e.reading, styled);
      _textBytes += bytes - e.bytes;
      e
        ..styled = styled
        ..bytes = bytes;
    }
    e
      ..validity = validity
      ..incomingVersion = incoming
      ..unchecked = false;
  }

  void _dropText(int spine) {
    final e = _texts.remove(spine);
    if (e == null) return;
    for (final key in e.normalized.keys.toList()) {
      _clearNormalized(spine, e, key);
    }
    _textBytes -= e.bytes;
  }

  /// Guarda [normalized] (do modo [key]) na entrada [e] de [spine], pela
  /// política do teto: saem antes os normalizados de outro modo de outros
  /// capítulos (do mais antigo ao mais novo); se ainda não cabe, o novo
  /// não entra. Expulsar os do mesmo modo esvaziaria o prefixo quente: numa
  /// segunda busca em ordem do spine, cada capítulo expulsaria justamente o
  /// próximo. Os outros modos do próprio capítulo ficam: uma busca e um
  /// lote de citações no mesmo capítulo não se expulsam.
  void _setNormalized(
    int spine,
    _TextEntry e,
    _NormKey key,
    NormalizedText normalized,
  ) {
    _clearNormalized(spine, e, key);
    final bytes = normalized.retainedBytes;
    if (_textBytes + bytes > _textCacheBytes) {
      final stale = [
        for (final pair in _normalizedOrder)
          if (pair.$2 != key && pair.$1 != spine) pair,
      ];
      for (final (s, k) in stale) {
        if (_textBytes + bytes <= _textCacheBytes) break;
        _clearNormalized(s, _texts[s]!, k);
      }
      if (_textBytes + bytes > _textCacheBytes) return;
    }
    e.normalized[key] = normalized;
    _textBytes += bytes;
    _normalizedBytes += bytes;
    _normalizedOrder.add((spine, key));
  }

  void _clearNormalized(int spine, _TextEntry e, _NormKey key) {
    final n = e.normalized.remove(key);
    if (n == null) return;
    final bytes = n.retainedBytes;
    _textBytes -= bytes;
    _normalizedBytes -= bytes;
    _normalizedOrder.remove((spine, key));
  }

  /// Tira normalizados, do mais antigo ao mais novo, até caber no teto
  /// (um texto novo tem prioridade sobre eles).
  void _evictNormalized() {
    while (_textBytes > _textCacheBytes && _normalizedOrder.isNotEmpty) {
      final (spine, key) = _normalizedOrder.first;
      _clearNormalized(spine, _texts[spine]!, key);
    }
  }

  void _reportTextLimit(String path) {
    if (_textLimitReported) return;
    _textLimitReported = true;
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.readingTextCacheLimited,
        message:
            'book text cache at its limit ($_textCacheBytes bytes): '
            'chapters outside it are rebuilt on demand',
        location: nodeLocation(path, 0),
      ),
    );
  }

  /// O texto de leitura de [spine]: o do cache (sem montar), ou montado e
  /// oferecido a ele (entra se couber no teto).
  Future<ChapterReading> _readingFor(int spine) async {
    final e = _texts[spine];
    if (e != null && !e.unchecked && e.validity.isValidFor(_environment)) {
      return e.reading;
    }
    // Sem entrada, ou à espera de conferência: monta o estilo atual e
    // confere (ou refaz) o texto.
    final c = await _load(spine, retain: false);
    final reading = _readingOf(c, spine);
    _storeText(spine, c, reading);
    return reading;
  }

  /// O texto de [r] (o de [spine]) normalizado no modo [key]: o guardado,
  /// ou montado e oferecido ao cache se [r] é o texto da entrada.
  NormalizedText _normalizedFor(int spine, ChapterReading r, _NormKey key) {
    final e = _texts[spine];
    final entry = e != null && identical(e.reading, r) ? e : null;
    final cached = entry?.normalized[key];
    if (cached != null) return cached;
    _normalizations++;
    final (foldCase, foldDiacritics, quote) = key;
    final text = r.text;
    final normalized = quote
        ? normalizeForQuote(
            text.text,
            kFoldTable,
            foldCase: foldCase,
            foldDiacritics: foldDiacritics,
          )
        : normalizeForSearch(
            text.text,
            kFoldTable,
            foldCase: foldCase,
            foldDiacritics: foldDiacritics,
            isBlockBreak: text.isBlockBreak,
            // A vista da fala: sem anotação de ruby nem chamada de nota.
            skip: searchSkipRanges(text),
          );
    if (entry != null) _setNormalized(spine, entry, key, normalized);
    return normalized;
  }

  /// Busca [query] no capítulo [spine] com [options]: até [limit]
  /// resultados, com o [token] ecoado. O texto vem do cache (sem montar),
  /// ou é montado e tenta entrar nele; o normalizado da dobra pedida fica
  /// guardado (um por modo e capítulo).
  Future<ChapterSearchResult> search(
    int spine,
    String query,
    SearchOptions options, {
    required int limit,
    required int token,
  }) async {
    final reading = await _readingFor(spine);
    final foldCase = !options.matchCase;
    final foldDiacritics = !options.matchDiacritics;
    return searchChapter(
      reading.text,
      _normalizedFor(spine, reading, (foldCase, foldDiacritics, false)),
      normalizeQuery(
        query,
        kFoldTable,
        foldCase: foldCase,
        foldDiacritics: foldDiacritics,
      ),
      limit: limit,
      token: token,
    );
  }

  // A normalização das citações do último lote ([matchQuotes] com o
  // mesmo `token`) visto; trocada no lote seguinte e solta no [close].
  int? _quoteMemoToken;
  quote_match.QuoteNormMemo? _quoteMemo;

  /// Casa as citações [queries] no capítulo [spine], com o [token] ecoado
  /// (ver `matchQuotes` de `quote_match.dart`). O texto e os normalizados
  /// vêm do cache como na [search]; o dobrado só é montado se alguma
  /// citação não tem casamento estrito.
  Future<ChapterQuoteResult> matchQuotes(
    int spine,
    List<QuoteQuery> queries, {
    required int token,
  }) async {
    final reading = await _readingFor(spine);
    // As mesmas citações chegam num pedido por capítulo do lote: a
    // normalização delas é feita uma vez por lote ([token]).
    if (_quoteMemoToken != token || _quoteMemo == null) {
      _quoteMemoToken = token;
      _quoteMemo = quote_match.QuoteNormMemo();
    }
    return ChapterQuoteResult(
      spine: spine,
      token: token,
      matches: quote_match.matchQuotes(
        reading.text,
        (folded) => _normalizedFor(spine, reading, (folded, folded, true)),
        queries,
        table: kFoldTable,
        memo: _quoteMemo,
      ),
    );
  }

  /// The spine item of [path]: the item itself or, for a path outside the
  /// spine, the item that reads it as its fallback document.
  int? _spineOf(String path) => _spineByPath[path];

  Map<String, int> get _spineByPath =>
      _spineOfPath ??= spineIndexByPath(_book.spine.items, _book.manifest);

  /// Os lugares do sumário nos arquivos lidos pela primeira vez desde a
  /// última chamada.
  List<TocPlaces> takeTocPlaces() {
    final out = _newTocPlaces;
    _newTocPlaces = const [];
    return out;
  }

  /// Acha os lugares do sumário em [spine], lido em [tree], se ele tem
  /// entrada e ainda não foi lido por este worker.
  void _placeToc(int spine, DocumentTree tree) {
    final toc = _tocEntries ??= TocEntries(_book.navigation.toc, _spineByPath);
    if (toc.entriesOf(spine).isEmpty || !_tocPlaced.add(spine)) return;
    _newTocPlaces = [
      ..._newTocPlaces,
      (spine: spine, places: placeToc(toc, spine, tree: tree)),
    ];
  }

  /// Resultado da sondagem de cada caminho por [_sniffedDocument]: os
  /// capítulos são casados de novo (LRU, troca de ambiente) e a sondagem
  /// não se repete.
  final Map<String, bool> _sniffedXhtml = {};

  /// Os bytes e o media-type de [item] (sem documento nem imagem na cadeia
  /// de fallback) quando ele é XHTML/HTML ([looksLikeXhtml]); `null` se não
  /// é ou se não dá para ler. Só o prefixo de [kXhtmlSniffLength] bytes é
  /// lido para decidir; o recurso inteiro, só se der positivo. Falha de
  /// leitura (ausente, corrompido, cifrado, acima do limite) dá `null`,
  /// como antes: capítulo vazio com `document.unsupportedMediaType`.
  Future<({Uint8List bytes, String mediaType})?> _sniffedDocument(
    ManifestItem item,
  ) async {
    final path = item.path;
    if (_sniffedXhtml[path] == false) return null;
    final Uint8List prefix;
    try {
      prefix = await _book.resourcePrefix(path, kXhtmlSniffLength);
      final yes = looksLikeXhtml(prefix, path);
      _sniffedXhtml[path] = yes;
      if (!yes) return null;
    } on BookClosedException {
      rethrow;
    } on GalleyException {
      _sniffedXhtml[path] = false;
      return null;
    }
    // É documento: o teto de tamanho vale como para os outros capítulos
    // (lança, fora do `try`).
    _checkContentSize(path);
    try {
      return (
        bytes: await _book.resource(path),
        mediaType: sniffedMediaType(prefix, path),
      );
    } on BookClosedException {
      rethrow;
    } on GalleyException {
      _sniffedXhtml[path] = false;
      return null;
    }
  }

  /// O teto de tamanho de [path] (ver [checkContentSize]).
  void _checkContentSize(String path) => checkContentSize(_book, path);

  /// What the spine [item] shows (see [spineContentOf]).
  SpineContent? _contentOf(ManifestItem item) =>
      spineContentOf(item, _book.manifest);

  bool _isNavTarget(String path, String id) {
    final targets = _navTargets ??= () {
      final out = <(String, String)>{};
      void add(List<NavPoint> points) {
        for (final p in points) {
          final path = p.path;
          final fragment = p.fragment;
          if (path != null && fragment != null && fragment.isNotEmpty) {
            out.add((path, fragment));
          }
          add(p.children);
        }
      }

      add(_book.navigation.toc);
      add(_book.navigation.landmarks);
      return out;
    }();
    return targets.contains((path, id));
  }

  /// Avisa [code] para [target] uma vez por livro (neste worker).
  void _reportTarget(
    String code,
    String target,
    String path,
    int node,
    String message,
  ) {
    if (!_reportedTargets.add('$code\u0000$target')) return;
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: code,
        message: message,
        location: nodeLocation(path, node),
      ),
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

  /// A estatística de texto de [spine]. Na mesma passagem, recolhe as
  /// chamadas do capítulo para outros arquivos (e devolve os textos que o
  /// raiz tem e que elas mudaram) e põe o texto de leitura dele no cache de
  /// texto, reaproveitando uma entrada que ainda vale ou o texto do
  /// capítulo retido.
  Future<PipelineStats> stats(int spine) async {
    final c = await _load(spine, retain: false);
    final stats = chapterStats(c.document, c.styled!);
    final pushed = await _collectCalls(spine, c);
    _keepText(spine, c);
    return PipelineStats(stats, pushed);
  }

  /// Emite os totais dos diagnósticos de folha omitidos no livro
  /// (`BookStyleContext.flush`); chamado no fim das estatísticas.
  void flushStyleDiagnostics() => _context.flush(sink: _sink);

  /// Idiomas de [spine] e o do livro.
  Future<Set<String>> languages(int spine) async {
    final c = await _load(spine, retain: false);
    return documentLanguages(c.document, bookLanguage: _book.metadata.language);
  }

  /// O elemento com `id` [id] em [spine], ou `null`.
  Future<int?> nodeOfId(int spine, String id) async =>
      (await _load(spine, retain: false)).document.tree.elementById(id);

  /// Dimensões das imagens em [paths], pelo começo de cada uma (sem
  /// inflar a imagem inteira).
  Future<Map<String, ImageSize?>> imageSizes(List<String> paths) =>
      resolveImageSizesByPrefix(
        paths,
        resourcePrefixOver(_book.resourcePrefix),
      );

  /// Bytes de [path] (fontes desofuscadas), ou `null`.
  Future<Uint8List?> resource(String path) =>
      resourceBytesOver(_book.resource)(path);

  /// O digest de [path] pelo diretório central do zip, sem ler o recurso:
  /// `<crc32 em hex>-<tamanho descomprimido>` da entrada, ou `null` se ela
  /// não existe. Ver `ChapterSource.digest`.
  Future<String?> digest(String path) async {
    final stamp = _book.resourceStamp(path);
    if (stamp == null) return null;
    return '${stamp.crc32.toRadixString(16).padLeft(8, '0')}-${stamp.size}';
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
    // Cache de texto (I2): as preferências não mexem no que o texto lê
    // (`display`, `visibility`, `white-space`, `vertical-align`); só a
    // mídia mexe. A entrada cuja mídia ainda vale fica como está; as
    // outras esperam conferência (no próximo `stats()` ou busca).
    for (final e in _texts.values) {
      if (!e.unchecked && !e.validity.isValidFor(environment)) {
        e.unchecked = true;
      }
    }
    final note = _noteTarget;
    if (note != null) {
      final (_, c) = note;
      if (!colorsOnly || !c.matched.isValidFor(environment)) {
        _noteTarget = null;
      } else {
        c
          ..styled = null
          ..summary = null;
      }
    }
    return colorsOnly ? RestyleKind.colorsOnly : RestyleKind.metrics;
  }

  /// Procura `prefers-color-scheme` nas folhas do manifest e nos
  /// documentos do spine (resultado guardado).
  Future<bool> _bookUsesColorScheme() async {
    final known = _usesColorScheme;
    if (known != null) return known;
    var found = _css.values.any(citesColorScheme);
    if (!found) {
      final read = resourceBytesOver(_book.resource);
      for (final item in _book.spine.items) {
        final content = _contentOf(item.item);
        if (content == null || content.image) continue;
        final bytes = await read(content.item.path);
        if (bytes != null && citesColorScheme(bytes)) {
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
    _quoteMemo = null;
    _quoteMemoToken = null;
    _noteTarget = null;
    _texts.clear();
    _normalizedOrder.clear();
    _textBytes = 0;
    _normalizedBytes = 0;
    if (_ownsBook) await _book.close();
  }

  /// O capítulo [spine] casado e estilizado no ambiente e nas preferências
  /// atuais; com [retain], entra (ou sobe) no LRU dos guardados (e sai de
  /// [_noteTarget]); com [noteTarget], fora dos guardados, vira o
  /// [_noteTarget].
  Future<_Chapter> _load(
    int spine, {
    required bool retain,
    bool noteTarget = false,
  }) async {
    var c = _retained[spine];
    if (c != null && !c.matched.isValidFor(_environment)) {
      _retained.remove(spine);
      c = null;
    }
    final note = _noteTarget;
    if (c == null && note != null && note.$1 == spine) {
      c = note.$2;
      if (!c.matched.isValidFor(_environment)) {
        _noteTarget = null;
        c = null;
      }
    }
    c ??= await _match(spine);
    if (c.styled == null) _style(c);
    if (retain && _noteTarget?.$1 == spine) _noteTarget = null;
    if (noteTarget && !_retained.containsKey(spine)) {
      _noteTarget = (spine, c);
    }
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
    _matchCount++;
    final items = _book.spine.items;
    if (spine < 0 || spine >= items.length) {
      throw InvalidPositionException(
        'item $spine outside the spine (${items.length} items)',
      );
    }
    final item = items[spine].item;
    final content = _contentOf(item);
    final maxNodes = _book.limits.maxDocumentNodes;
    final ParsedDocument document;
    final sniffed = content == null ? await _sniffedDocument(item) : null;
    if (sniffed != null) {
      // Media-type errado, mas o conteúdo é XHTML/HTML: lido como XHTML no
      // próprio caminho, com aviso.
      document = parseDocumentBytes(
        sniffed.bytes,
        path: item.path,
        mediaType: sniffed.mediaType,
        maxNodes: maxNodes,
      );
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: DiagnosticCodes.mediaTypeMismatch,
          message:
              'spine item of type ${item.mediaType} with XHTML/HTML '
              'content; read as ${sniffed.mediaType}',
          location: item.path,
        ),
      );
    } else if (content == null) {
      // No document or image in the fallback chain: an empty chapter (the
      // tree of a document with no content), with its own diagnostic
      // instead of `document.unparseable`.
      document = parseDocumentBytes(Uint8List(0), path: item.path);
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.unsupportedMediaType,
          message:
              'spine item of type ${item.mediaType} with neither a document nor '
              'an image in the fallback chain',
          location: item.path,
        ),
      );
    } else if (content.image) {
      // An image with no document in the chain: a minimal document with
      // just it, beside the image (the `src` resolves to it). The path is
      // not the image's own (an image at the document's path is taken as
      // inline SVG) and, with a `#`, no href can point to it. Fixed text:
      // saved positions depend on the tree.
      final path = content.item.path;
      final name = Uri.encodeComponent(
        path.substring(path.lastIndexOf('/') + 1),
      );
      document = parseDocumentBytes(
        utf8.encode(
          '<html xmlns="http://www.w3.org/1999/xhtml">'
          '<body><img src="$name" alt="" '
          'style="display:block;margin:0 auto"/></body></html>',
        ),
        path: '$path#image',
      );
    } else {
      // The item itself or the document of its fallback, read at its own
      // path (relative `src` and `href` resolve from it). Above the size
      // limit, it is not read.
      _checkContentSize(content.item.path);
      document = parseDocumentBytes(
        await _book.resource(content.item.path),
        path: content.item.path,
        mediaType: normalizeMediaType(content.item.mediaType),
        maxNodes: maxNodes,
      );
    }
    _placeToc(spine, document.tree);
    if (content != null || sniffed != null) {
      document.diagnostics.forEach(_sink.report);
    }
    // Os links e as notas ocultas antes da cascata: as notas de rodapé
    // referidas saem do fluxo (caixas, estatística e resumo).
    final links = linkPass(document.tree, path: document.path, sink: _sink);
    final hidden = links.hiddenNotes;
    return _Chapter(
      document,
      links,
      matchDocument(
        _context,
        document,
        _environment,
        sink: _sink,
        hiddenNodes: hidden.isEmpty ? null : hidden,
      ),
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

/// `prefers-color-scheme` em ASCII, para [citesColorScheme].
const String _colorSchemeNeedle = 'prefers-color-scheme';

/// Se [bytes] (um documento ou folha) cita `prefers-color-scheme`, sem
/// diferença de caixa.
///
/// A agulha é ASCII, então em UTF-8 e Latin-1 basta varrer os bytes: sem
/// decodificar nem copiar o documento em minúsculas (o `toLowerCase` do
/// documento inteiro custava mais que o decode). Só as letras ignoram a
/// caixa (`b | 0x20`); o hífen compara exato (`0x0D | 0x20` também dá
/// `-`). Com BOM UTF-16, decodifica e procura no texto, como antes.
@visibleForTesting
bool citesColorScheme(Uint8List bytes) {
  if (_hasUtf16Bom(bytes)) {
    _schemeDecodes++;
    return decodeText(bytes).toLowerCase().contains(_colorSchemeNeedle);
  }
  const needle = _colorSchemeNeedle;
  const n = needle.length;
  const first = 0x70; // 'p'
  const hyphen = 0x2D;
  final last = bytes.length - n;
  outer:
  for (var i = 0; i <= last; i++) {
    if (bytes[i] | 0x20 != first) continue;
    for (var k = 1; k < n; k++) {
      final c = needle.codeUnitAt(k);
      final b = bytes[i + k];
      if (c == hyphen ? b != hyphen : b | 0x20 != c) continue outer;
    }
    return true;
  }
  return false;
}

int _schemeDecodes = 0;

/// Quantas vezes [citesColorScheme] decodificou os bytes para texto neste
/// isolate (só para testes).
@visibleForTesting
int get debugSchemeDecodes => _schemeDecodes;

/// Se [bytes] começa com BOM UTF-16 (LE ou BE).
bool _hasUtf16Bom(Uint8List bytes) =>
    bytes.length >= 2 &&
    ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
        (bytes[0] == 0xFE && bytes[1] == 0xFF));
