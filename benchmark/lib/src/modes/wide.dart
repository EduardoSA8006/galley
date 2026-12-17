// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../bmf.dart' as bmf;
import '../corpus/fetcher.dart';
import '../corpus/manifest.dart';
import '../corpus/pg_wide.dart';
import 'docdiff.dart' show DocumentBytesParser, documentMediaTypes;
import 'wide_limits.dart';
import 'wide_paginate.dart';

export 'wide_limits.dart' show WideLimits;
export 'wide_paginate.dart'
    show
        BookPaginate,
        BookPagination,
        ChapterCheck,
        ChapterCheckResult,
        WideCase,
        WideLayoutInternalError,
        conservationCheck,
        paginateBook;

/// Classe de resultado de um livro do corpus amplo.
enum WideClass {
  /// Abriu, leu todos os recursos, parseou, estilizou e paginou os
  /// documentos do spine e não houve diagnóstico `error` no livro.
  ok('ok'),

  /// Abriu e leu tudo, mas com algum diagnóstico `error`.
  diagnosticsError('diagnostics-error'),

  /// O Galley lançou uma `GalleyException` (EPUB rejeitado de forma
  /// controlada).
  failed('failed'),

  /// O Galley lançou outra coisa (na abertura, na leitura ou no parse de um
  /// documento): **bug do Galley**; reprova o noturno.
  crashed('crashed'),

  /// O `sha256` mudou na origem (o PG regera os EPUBs); não reprova.
  drift('drift'),

  /// Não foi possível baixar (404, rede, prazo); não reprova.
  unavailable('unavailable');

  const WideClass(this.slug);

  /// Nome estável (chave no BMF: `wide/<slug>`).
  final String slug;
}

/// Resultado de um livro.
final class WideResult {
  /// Cria o resultado.
  const WideResult(
    this.entry,
    this.cls, [
    this.detail = '',
    this.documents = 0,
    this.tolerantDocuments = 0,
    this.styledDocuments = 0,
    this.pagination = const BookPagination(pages: 0),
  ]);

  /// O livro.
  final PgWideEntry entry;

  /// A classe.
  final WideClass cls;

  /// Detalhe: exceção (e o início da stack, no `crashed`) ou causa.
  final String detail;

  /// Documentos do spine parseados.
  final int documents;

  /// Desses, quantos caíram no modo tolerante (não reprova).
  final int tolerantDocuments;

  /// Documentos do spine estilizados sem erro interno.
  final int styledDocuments;

  /// Paginação e conservação do livro.
  final BookPagination pagination;

  /// Páginas do livro.
  int get pages => pagination.pages;

  /// Capítulos conferidos pelo verificador de conservação.
  int get conservationChecked => pagination.chapters;

  /// Falhas de conservação do livro.
  int get conservationViolations => pagination.violations;
}

/// O que o [WideReader] leu de um livro.
final class WideRead {
  /// Cria o resultado da leitura.
  const WideRead({
    required this.hasError,
    this.documents = 0,
    this.tolerantDocuments = 0,
    this.styledDocuments = 0,
    this.pagination = const BookPagination(pages: 0),
  });

  /// Se o livro teve diagnóstico `error`.
  final bool hasError;

  /// Documentos do spine parseados.
  final int documents;

  /// Desses, quantos caíram no modo tolerante.
  final int tolerantDocuments;

  /// Documentos do spine estilizados.
  final int styledDocuments;

  /// Paginação e conservação do livro.
  final BookPagination pagination;

  /// Páginas do livro.
  int get pages => pagination.pages;
}

/// Abre [file], lê todos os recursos do manifest e parseia os documentos do
/// spine. Pode lançar qualquer coisa; [runWide] classifica.
typedef WideReader = Future<WideRead> Function(File file);

/// Estiliza um documento do spine no contexto de estilo do livro.
typedef DocumentStyler = StyledDocument Function(
  BookStyleContext context,
  ParsedDocument document,
);

/// Estilizador padrão: o casamento e o `restyle` na página do paginador
/// ([kWidePageWidth] × [kWidePageHeight]), sem preferências do leitor e com
/// as notas de rodapé referidas fora do fluxo (`linkPass(...).hiddenNotes`,
/// como a produção): a conservação do texto de leitura as exclui dos dois
/// lados.
StyledDocument defaultDocumentStyler(
  BookStyleContext context,
  ParsedDocument document,
) => restyle(
  matchDocument(
    context,
    document,
    const StyleEnvironment(
      pageWidth: kWidePageWidth,
      pageHeight: kWidePageHeight,
    ),
    hiddenNodes: linkPass(document.tree, path: document.path).hiddenNotes,
  ),
  ReaderPreferences.none,
);

/// Leitor padrão: `EpubBook.open`, leitura de **todos** os recursos do
/// manifest (cada um uma vez, guardados num mapa que serve de resolvedor de
/// recursos do estilo, para as folhas já estarem disponíveis), depois
/// [parse] (por padrão `parseDocumentBytes`) e [style] (por padrão
/// [defaultDocumentStyler], com um `BookStyleContext` por livro) de cada
/// documento do spine (itens que não são documento ficam de fora) e, por
/// fim, [paginate] (por padrão [paginateBook]: paginação com o medidor
/// falso e o verificador de conservação) sobre os documentos estilizados.
///
/// Um documento com `internalError` no parse ou no estilo (exceção inesperada
/// capturada pelo leitor: bug do Galley) lança [WideInternalError], e um
/// `layout.internalError` lança [WideLayoutInternalError]; [runWide]
/// classifica os dois como `crashed`.
Future<WideRead> readWholeBook(
  File file, {
  DocumentBytesParser parse = parseDocumentBytes,
  DocumentStyler style = defaultDocumentStyler,
  BookPaginate paginate = paginateBook,
}) async {
  final book = await EpubBook.open(file.path);
  try {
    // `itemref` repetido no spine é o mesmo documento: lido e estilizado
    // uma vez só (deduplicado por caminho, na ordem do spine).
    final seen = <String>{};
    final spineDocuments = <ManifestItem>[
      for (final s in book.spine.items)
        if (documentMediaTypes.contains(s.item.mediaType) &&
            seen.add(s.item.path))
          s.item,
    ];
    final resources = <String, Uint8List>{};
    for (final item in book.manifest.values) {
      resources[item.path] = await book.resource(item.path);
    }
    final context = BookStyleContext(
      resolve: (path) => resources[path],
      bookKey: file.path,
    );
    var documents = 0;
    var tolerant = 0;
    var styled = 0;
    final chapters = <ChapterInput>[];
    for (final item in spineDocuments) {
      final parsed = parse(
        resources[item.path]!,
        path: item.path,
        mediaType: item.mediaType,
      );
      final internal = parsed.internalError;
      if (internal != null) throw WideInternalError(item.path, internal);
      documents++;
      if (parsed.recovered) tolerant++;
      final result = style(context, parsed);
      final styleInternal = result.internalError;
      if (styleInternal != null) {
        throw WideInternalError(item.path, styleInternal);
      }
      styled++;
      chapters.add(ChapterInput(document: parsed, styled: result));
    }
    final pagination = await paginate(book, chapters, resources);
    return WideRead(
      hasError: book.diagnostics.any(
        (d) => d.severity == DiagnosticSeverity.error,
      ),
      documents: documents,
      tolerantDocuments: tolerant,
      styledDocuments: styled,
      pagination: pagination,
    );
  } finally {
    await book.close();
  }
}

/// Um documento do spine voltou com `ParsedDocument.internalError`: o
/// leitor do Galley capturou uma exceção inesperada (bug).
final class WideInternalError implements Exception {
  /// Cria o erro do documento [path] com a exceção do tipo [type].
  const WideInternalError(this.path, this.type);

  /// Caminho do documento no EPUB.
  final String path;

  /// Tipo da exceção capturada.
  final String type;

  @override
  String toString() => 'erro interno do Galley ($type) no documento $path';
}

/// Resultados de uma execução do modo `wide`.
final class WideReport {
  /// Cria o relatório.
  const WideReport(this.results);

  /// Um resultado por livro, na ordem do manifesto.
  final List<WideResult> results;

  /// Contagem por classe (todas as classes presentes, mesmo com zero).
  Map<WideClass, int> get counts => {
    for (final c in WideClass.values)
      c: results.where((r) => r.cls == c).length,
  };

  /// Documentos do spine parseados, somando todos os livros.
  int get documents => results.fold(0, (s, r) => s + r.documents);

  /// Documentos que caíram no modo tolerante, somando todos os livros.
  int get tolerantDocuments =>
      results.fold(0, (s, r) => s + r.tolerantDocuments);

  /// Documentos do spine estilizados, somando todos os livros.
  int get styledDocuments => results.fold(0, (s, r) => s + r.styledDocuments);

  /// Páginas, somando todos os livros.
  int get pages => results.fold(0, (s, r) => s + r.pages);

  /// Capítulos conferidos pelo verificador de conservação.
  int get conservationChecked =>
      results.fold(0, (s, r) => s + r.pagination.chapters);

  /// Falhas de conservação, somando todos os livros.
  int get conservationViolations =>
      results.fold(0, (s, r) => s + r.pagination.violations);

  /// Livros com ao menos uma falha de conservação.
  int get booksWithViolations =>
      results.where((r) => r.pagination.violations > 0).length;

  /// Faltas aceitas pelo verificador, somando todos os livros.
  int get conservationExceptions =>
      results.fold(0, (s, r) => s + r.pagination.exceptions);

  /// Capítulos em que o texto de leitura não se conserva nas páginas.
  int get textFailures =>
      results.fold(0, (s, r) => s + r.pagination.textFailures);

  /// Diagnósticos `layout.oversizedContent`, somando todos os livros.
  int get oversized => results.fold(0, (s, r) => s + r.pagination.oversized);

  /// 1 se houve `crashed` ou falha de conservação (algo visível sumiu do
  /// layout: bug do Galley); as demais classes não reprovam.
  int get exitCode =>
      counts[WideClass.crashed]! > 0 || conservationViolations > 0 ? 1 : 0;

  /// Casos de exceção de conservação agrupados por livro, documento e tipo
  /// (`#ebook documento tipo ×n`), sem trecho do texto do livro.
  List<String> exceptionCaseLines() =>
      _caseLines((r) => r.pagination.exceptionCases);

  /// Casos de texto de leitura fora das páginas (`#ebook documento tipo`).
  List<String> textCaseLines() => _caseLines((r) => r.pagination.textCases);

  List<String> _caseLines(List<WideCase> Function(WideResult) of) => [
    for (final r in results)
      for (final e in _grouped(of(r)).entries)
        '#${r.entry.ebookNo} ${e.key.document} ${e.key.kind}'
            '${e.value > 1 ? ' ×${e.value}' : ''}',
  ];

  static Map<WideCase, int> _grouped(List<WideCase> cases) {
    final m = <WideCase, int>{};
    for (final c in cases) {
      m[c] = (m[c] ?? 0) + 1;
    }
    return m;
  }

  /// Avisos informativos (não reprovam): contador abaixo do limite, para
  /// baixar o limite e a catraca apertar.
  List<String> limitNotes(WideLimits limits) => [
    for (final (name, value, limit) in [
      (
        'exceções de conservação',
        conservationExceptions,
        limits.conservationExceptions,
      ),
      (
        'texto de leitura fora das páginas',
        textFailures,
        limits.readingTextFailures,
      ),
    ])
      if (value < limit)
        'contador $name abaixo do limite ($value < $limit): '
            'baixe o limite para $value',
  ];

  /// Contadores acima dos [limits]: uma mensagem por contador estourado,
  /// com os casos (livro, documento, tipo) para achar o novo sem rodar o
  /// corpus. Vazio se nada subiu.
  List<String> limitBreaches(WideLimits limits) {
    final out = <String>[];
    void check(String name, int value, int limit, List<String> lines) {
      if (value <= limit) return;
      out.add(
        'CATRACA: $name subiu para $value (limite $limit, '
        '+${value - limit}); casos (livro, documento, tipo):\n'
        '${lines.map((l) => '  $l').join('\n')}',
      );
    }

    check(
      'exceções de conservação',
      conservationExceptions,
      limits.conservationExceptions,
      exceptionCaseLines(),
    );
    check(
      'texto de leitura fora das páginas (capítulos)',
      textFailures,
      limits.readingTextFailures,
      textCaseLines(),
    );
    return out;
  }

  /// BMF com `wide/<classe>`, `wide/documents`, `wide/documents-tolerant`,
  /// `wide/documents-styled`, `wide/pages`, `wide/conservation-violations`,
  /// `wide/conservation-books`, `wide/conservation-exceptions` e
  /// `wide/oversized-content` → `count`.
  Map<String, Object> toBmf() => bmf.toBmf({
    for (final e in counts.entries)
      'wide/${e.key.slug}': [
        bmf.Measure(slug: bmf.MeasureSlug.count, value: e.value.toDouble()),
      ],
    'wide/documents': [
      bmf.Measure(slug: bmf.MeasureSlug.count, value: documents.toDouble()),
    ],
    'wide/documents-tolerant': [
      bmf.Measure(
        slug: bmf.MeasureSlug.count,
        value: tolerantDocuments.toDouble(),
      ),
    ],
    'wide/documents-styled': [
      bmf.Measure(
        slug: bmf.MeasureSlug.count,
        value: styledDocuments.toDouble(),
      ),
    ],
    for (final (id, value) in [
      ('pages', pages),
      ('conservation-violations', conservationViolations),
      ('conservation-books', booksWithViolations),
      ('conservation-exceptions', conservationExceptions),
      ('text-failures', textFailures),
      ('oversized-content', oversized),
    ])
      'wide/$id': [
        bmf.Measure(slug: bmf.MeasureSlug.count, value: value.toDouble()),
      ],
  });

  /// Resumo em texto: contagem por classe e os livros de cada classe que
  /// merece atenção (os números são públicos do Project Gutenberg).
  String summary() {
    final b = StringBuffer('Corpus amplo do Project Gutenberg: ');
    b.writeln('${results.length} livros');
    for (final e in counts.entries) {
      b.writeln('  ${e.key.slug}: ${e.value}');
    }
    b.writeln(
      'documentos do spine: $documents '
      '(modo tolerante: $tolerantDocuments; estilizados: $styledDocuments)',
    );
    b.writeln(
      'páginas: $pages; conservação: $conservationChecked capítulos, '
      '$conservationViolations falha(s) em $booksWithViolations livro(s), '
      '$conservationExceptions exceção(ões); '
      'texto de leitura fora das páginas: $textFailures capítulo(s); '
      'layout.oversizedContent: $oversized',
    );
    // Só o número do livro e as contagens: o motivo de cada falha traz
    // trechos do texto e fica fora do relatório.
    final violating = [
      for (final r in results)
        if (r.pagination.violations > 0)
          '#${r.entry.ebookNo} (${r.pagination.violations} em '
              '${r.pagination.violatingChapters} capítulo(s))',
    ];
    if (violating.isNotEmpty) {
      b.writeln('  livros com falha de conservação: ${violating.join(', ')}');
    }
    final exceptionCases = exceptionCaseLines();
    if (exceptionCases.isNotEmpty) {
      b.writeln('exceções de conservação (livro, documento, tipo):');
      for (final l in exceptionCases) {
        b.writeln('  $l');
      }
    }
    final textCases = textCaseLines();
    if (textCases.isNotEmpty) {
      b.writeln('texto de leitura fora das páginas (livro, documento, tipo):');
      for (final l in textCases) {
        b.writeln('  $l');
      }
    }
    final tolerantBooks = [
      for (final r in results)
        if (r.tolerantDocuments > 0)
          '#${r.entry.ebookNo} (${r.tolerantDocuments})',
    ];
    if (tolerantBooks.isNotEmpty) {
      b.writeln(
        '  livros com documento tolerante: ${tolerantBooks.join(', ')}',
      );
    }
    for (final cls in [
      WideClass.crashed,
      WideClass.failed,
      WideClass.diagnosticsError,
      WideClass.drift,
      WideClass.unavailable,
    ]) {
      final of = results.where((r) => r.cls == cls).toList();
      if (of.isEmpty) continue;
      b.writeln('${cls.slug}:');
      for (final r in of) {
        final detail = cls == WideClass.crashed
            ? '\n${r.detail.split('\n').map((l) => '      $l').join('\n')}'
            : r.detail.isEmpty
            ? ''
            : ' — ${r.detail.split('\n').first}';
        b.writeln('  #${r.entry.ebookNo}$detail');
      }
    }
    return b.toString();
  }
}

/// Abre cada livro de [entries] (baixando para [cacheDir] se preciso) e o
/// classifica; nunca lança por causa de um livro.
///
/// [fetcher] e [reader] são injetáveis (padrões: [CorpusFetcher] com pausa de
/// [pgPause] e [readWholeBook]); [documentParser] troca o parse de
/// documentos, [documentStyler] o estilo e [bookPaginate] a paginação do
/// leitor padrão. Progresso em [log] (padrão: stderr).
Future<WideReport> runWide(
  List<PgWideEntry> entries, {
  required Directory cacheDir,
  CorpusFetcher? fetcher,
  WideReader? reader,
  DocumentBytesParser? documentParser,
  DocumentStyler? documentStyler,
  BookPaginate? bookPaginate,
  StringSink? log,
}) async {
  final out = log ?? stderr;
  final f = fetcher ?? CorpusFetcher(cacheDir: cacheDir, pause: pgPause);
  final read =
      reader ??
      (File file) => readWholeBook(
        file,
        parse: documentParser ?? parseDocumentBytes,
        style: documentStyler ?? defaultDocumentStyler,
        paginate: bookPaginate ?? paginateBook,
      );
  final results = <WideResult>[];
  try {
    var suspended = false; // o servidor pediu Retry-After: sem mais rede
    for (final (i, e) in entries.indexed) {
      final WideResult r;
      if (suspended &&
          !File('${cacheDir.path}/${e.sha256}.epub').existsSync()) {
        r = WideResult(
          e,
          WideClass.unavailable,
          'requisições suspensas após Retry-After do servidor',
        );
      } else {
        final c = await _classify(e, f, read);
        r = c.result;
        if (c.retryAfter != null && !suspended) {
          suspended = true;
          out.writeln(
            'O servidor pediu Retry-After de ${c.retryAfter!.inSeconds} s: '
            'sem novas requisições; livros fora do cache viram unavailable.',
          );
        }
      }
      results.add(r);
      if (r.cls != WideClass.ok) {
        out.writeln(
          '[${i + 1}/${entries.length}] #${e.ebookNo}: ${r.cls.slug}',
        );
      } else if ((i + 1) % 25 == 0) {
        out.writeln('[${i + 1}/${entries.length}]');
      }
    }
  } finally {
    if (fetcher == null) f.close();
  }
  return WideReport(results);
}

Future<({WideResult result, Duration? retryAfter})> _classify(
  PgWideEntry e,
  CorpusFetcher fetcher,
  WideReader read,
) async {
  final File file;
  try {
    file = await fetcher.fetch(
      CorpusEntry(
        id: 'pg${e.ebookNo}',
        url: e.url,
        mirrorUrl: null,
        sha256: e.sha256,
        license: 'public-domain',
        source: 'Project Gutenberg',
        tags: const {},
        mirrorable: false,
      ),
    );
  } on CorpusFetchException catch (x) {
    return (
      result: WideResult(
        e,
        x.digestMismatch ? WideClass.drift : WideClass.unavailable,
        x.causes.join('; '),
      ),
      retryAfter: x.retryAfter,
    );
  } on Object catch (x) {
    return (
      result: WideResult(e, WideClass.unavailable, '$x'),
      retryAfter: null,
    );
  }
  try {
    final r = await read(file);
    return (
      result: WideResult(
        e,
        r.hasError ? WideClass.diagnosticsError : WideClass.ok,
        '',
        r.documents,
        r.tolerantDocuments,
        r.styledDocuments,
        r.pagination,
      ),
      retryAfter: null,
    );
  } on GalleyException catch (x) {
    return (
      result: WideResult(e, WideClass.failed, '${x.runtimeType}: $x'),
      retryAfter: null,
    );
  } on Object catch (x, stack) {
    final head = stack.toString().split('\n').take(8).join('\n');
    return (
      result: WideResult(e, WideClass.crashed, '${x.runtimeType}: $x\n$head'),
      retryAfter: null,
    );
  }
}

/// Executa o modo `wide`: lê [manifestPath] (`corpus/pg-wide.json`), roda
/// [runWide], imprime o resumo em [log] e grava o BMF em [outPath] e o
/// relatório em [reportPath] (se dados).
///
/// Com [limitsPath] (`corpus/pg-wide-limites.json`), a catraca: reprova
/// também quando as exceções de conservação ou o texto de leitura fora das
/// páginas sobem acima dos limites; a mensagem (e o relatório) traz os
/// casos.
///
/// Devolve 1 se houver `crashed`, falha de conservação ou contador acima
/// do limite; senão 0.
Future<int> runWideMode({
  required String manifestPath,
  String? limitsPath,
  required Directory cacheDir,
  String? outPath,
  String? reportPath,
  StringSink? log,
}) async {
  final sink = log ?? stderr;
  // Falha cedo se o arquivo de limites for inválido (antes do corpus).
  final limits = limitsPath == null ? null : WideLimits.load(limitsPath);
  final report = await runWide(
    loadPgWide(manifestPath),
    cacheDir: cacheDir,
    log: sink,
  );
  final breaches = limits == null
      ? const <String>[]
      : report.limitBreaches(limits);
  final notes = limits == null ? const <String>[] : report.limitNotes(limits);
  final summary =
      '${breaches.map((m) => '$m\n').join()}'
      '${notes.map((m) => '$m\n').join()}${report.summary()}';
  sink.write(summary);
  if (outPath != null) {
    await File(outPath).writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(report.toBmf())}\n',
    );
  }
  if (reportPath != null) {
    await File(reportPath).writeAsString('```\n$summary```\n');
  }
  return breaches.isNotEmpty ? 1 : report.exitCode;
}
