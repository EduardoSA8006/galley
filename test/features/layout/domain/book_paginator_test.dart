import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

import '../../../support/layout_fixture.dart';

const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

ChapterInput _input(TestChapter c) =>
    ChapterInput(document: c.document, styled: c.styled);

/// Capítulo de [lines] linhas num só `<p>`.
TestChapter _lines(int lines) => chapter('<p>${wordsForLines(lines)}</p>');

/// Provedor sobre uma lista; registra os pedidos em [calls].
final class _Book {
  _Book(this.chapters, {this.failing = const {}, this.override = const {}});

  final List<TestChapter?> chapters;
  final Set<int> failing;
  final Map<int, ChapterInput> override;
  final List<int> calls = [];

  Future<ChapterInput> provide(int spine) async {
    calls.add(spine);
    if (failing.contains(spine)) {
      throw ResourceNotFoundException('capítulo $spine');
    }
    final o = override[spine];
    if (o != null) return o;
    return _input(chapters[spine]!);
  }
}

BookPaginator _paginator(
  _Book book, {
  LayoutConfig config = _config,
  TextMeasurer? measurer,
  FakeClock? clock,
  CollectingDiagnosticSink? sink,
  bool hyphenate = false,
  String? language,
  FontRegistry? fonts,
  _Images? images,
}) => BookPaginator(
  chapterCount: book.chapters.length,
  provider: book.provide,
  measurer: measurer ?? FakeTextMeasurer(clock: clock),
  config: config,
  resources: (_) async => null,
  imageSizes: images?.resolve ?? resolveImageSizes,
  sink: sink,
  clock: clock,
  hyphenators: hyphenate ? HyphenationCatalog.forLanguage : null,
  bookLanguage: language,
  fonts: fonts,
);

/// Passos até o fim; devolve quantos.
Future<int> _finish(
  BookPaginator p, {
  DocumentPosition target = const DocumentPosition(0, 0, 0),
  int budget = 1 << 30,
}) async {
  for (var i = 0; i < 100000; i++) {
    if (await p.step(target: target, budgetMicros: budget) ==
        LayoutStep.complete) {
      return i + 1;
    }
  }
  fail('a paginação não termina');
}

/// Resposta programada do pedido de tamanhos das imagens: lança os erros de
/// [errors], em ordem, e depois responde 100×80 para toda imagem.
final class _Images {
  _Images([List<Object> errors = const []]) : errors = [...errors];

  final List<Object> errors;

  /// Pedidos com alguma imagem.
  int calls = 0;

  /// Os caminhos de cada pedido com alguma imagem.
  final List<List<String>> asked = [];

  /// O erro de todo pedido que inclui o caminho.
  final Map<String, Object> bad = {};

  /// Os caminhos que respondem sem tamanho.
  final Set<String> unreadable = {};

  /// Segura o próximo pedido até completar.
  Completer<void>? hold;

  Future<Map<String, ImageSize?>> resolve(
    Iterable<String> paths,
    ResourceBytes _,
  ) async {
    if (paths.isEmpty) return const {};
    calls++;
    asked.add([...paths]);
    await hold?.future;
    for (final p in paths) {
      if (bad[p] case final e?) throw e;
    }
    if (errors.isNotEmpty) throw errors.removeAt(0);
    return {
      for (final p in paths)
        p: unreadable.contains(p) ? null : const ImageSize(100, 80),
    };
  }
}

/// Falha que não é de queda do worker (não gasta o orçamento da sessão).
const GalleyException _broken = CorruptArchiveException('disco');

List<Object> _always(Object e) => [for (var i = 0; i < 50; i++) e];

/// Texto das linhas mostradas por [page].
String _textOf(PageContent page) => [
  for (final i in page.items.whereType<TextLinesItem>())
    page.paragraphs[i.paragraph].spec.text,
].join('\n');

/// O que [page] mostra, para comparar com a página do índice.
String _shape(PageContent page) => [
  page.start,
  for (final s in page.positions) '${s.node} ${s.start}-${s.end} ${s.rect}',
  for (final i in page.items) i is ImageItem ? '${i.path} ${i.rect}' : i,
  _textOf(page),
].join('|');

/// Primeiro nó de texto de [t] cujo texto contém [needle].
int _textNode(DocumentTree t, String needle) {
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.text && t.textOf(n).contains(needle)) {
      return n;
    }
  }
  fail('sem nó de texto com "$needle"');
}

int _count(CollectingDiagnosticSink s, String code) =>
    s.diagnostics.where((d) => d.code == code).length;

void main() {
  group('fontes ou imagens que não chegam: o capítulo segue com o texto', () {
    const here = DocumentPosition(0, 0, 0);
    const far = DocumentPosition(3, 0, 0);
    const small = LayoutConfig(viewportWidth: 448, viewportHeight: 336);

    /// O capítulo 0 abre com uma imagem e segue com 100 linhas.
    TestChapter illustrated() =>
        chapter('<img src="a.png" alt="Mapa"/><p>${wordsForLines(100)}</p>');
    _Book book() =>
        _Book([illustrated(), _lines(100), _lines(100), _lines(100)]);
    bool hasImage(PageContent page) =>
        page.items.whereType<ImageItem>().isNotEmpty;

    test('imagens, falha passageira: pedidas de novo uma vez, sem '
        'diagnóstico', () async {
      final sink = CollectingDiagnosticSink();
      final images = _Images([_broken]);
      final p = _paginator(book(), images: images, sink: sink);
      await _finish(p);
      expect(images.calls, 2);
      expect(hasImage(await p.page(0)), isTrue);
      expect(sink.diagnostics, isEmpty);
    });

    test('imagens, falha que persiste: dois pedidos, o alt no lugar e um '
        'diagnóstico', () async {
      final sink = CollectingDiagnosticSink();
      final images = _Images(_always(_broken));
      final p = _paginator(book(), images: images, sink: sink);
      await _finish(p);
      expect(images.calls, 2);
      final page = await p.page(0);
      expect(hasImage(page), isFalse);
      expect(_textOf(page), startsWith('Mapa'));
      expect(p.index.pageCountOf(0), greaterThanOrEqualTo(4));
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.layoutImageUnreadable,
      ]);
    });

    test('várias imagens: a que derruba o worker é achada na repetição, uma a '
        'uma, e as sãs ficam', () async {
      final images = _Images()
        ..bad['OEBPS/text/b.png'] = WorkerFailedException('x', fatal: false);
      final p = _paginator(
        _Book([
          chapter('<img src="a.png"/><img src="b.png"/><img src="c.png"/>'),
          chapter('<img src="b.png" alt="B"/><img src="d.png"/>'),
        ]),
        images: images,
      );
      List<String> shown(PageContent page) => [
        for (final i in page.items.whereType<ImageItem>())
          i.path.split('/').last,
      ];
      await _finish(p);
      expect(shown(await p.page(0)), ['a.png', 'c.png']);
      expect(shown(await p.page(1)), ['d.png']);
      expect(
        images.asked.where((a) => a.any((x) => x.endsWith('b.png'))),
        hasLength(2),
        reason: '2 quedas',
      );
    });

    test('muitas imagens que derrubam o worker num capítulo: no máximo 3 '
        'quedas', () async {
      final images = _Images(_always(WorkerFailedException('x', fatal: false)));
      final p = _paginator(
        _Book([
          chapter(
            '<p>texto</p>${[for (var i = 0; i < 9; i++) '<img src="$i.png"/>'].join()}',
          ),
        ]),
        images: images,
      );
      await _finish(p);
      expect(images.calls, 3);
      expect(p.index.pageCountOf(0), 1);
    });

    for (final (name, end) in <(String, GalleyException)>[
      ('livro fechado', const BookClosedException()),
      ('falha fatal', WorkerFailedException('x')),
    ]) {
      for (final retried in [false, true]) {
        test('$name ${retried ? 'na repetição' : 'no pedido'}: 0 páginas, sem '
            'fonte reserva nem outro pedido', () async {
          final sink = CollectingDiagnosticSink();
          final images = _Images([if (retried) _broken, ..._always(end)]);
          final p = _paginator(book(), images: images, sink: sink);
          await _finish(p);
          expect(images.calls, retried ? 2 : 1);
          expect(p.index.pageCountOf(0), 0);
          expect(sink.diagnostics.map((d) => d.code), [
            DiagnosticCodes.layoutChapterUnavailable,
          ]);
        });
      }
    }

    test('paginador descartado durante o pedido que falha: sem repetição nem '
        'diagnóstico', () async {
      final sink = CollectingDiagnosticSink();
      final images = _Images(_always(_broken))..hold = Completer();
      final measurer = FakeTextMeasurer();
      final p = _paginator(
        _Book([illustrated()]),
        images: images,
        sink: sink,
        measurer: measurer,
      );
      final step = p.step(target: here);
      await pumpEventQueue();
      expect(images.calls, 1, reason: 'controle: o pedido está em voo');
      p.dispose();
      images.hold!.complete();
      await step;
      expect(images.calls, 1);
      expect(measurer.layoutCalls, 0);
      expect(sink.diagnostics, isEmpty);
    });

    test('reconfigure durante o pedido que falha: o layout velho não repete '
        'nem relata; o novo pede de novo e sai com a imagem', () async {
      final sink = CollectingDiagnosticSink();
      final images = _Images([_broken])..hold = Completer();
      final p = _paginator(_Book([illustrated()]), images: images, sink: sink);
      final step = p.step(target: here);
      await pumpEventQueue();
      expect(images.calls, 1, reason: 'controle: o pedido está em voo');
      final reconfigured = p.reconfigure(config: small, keep: here);
      images.hold!.complete();
      await step;
      expect(images.calls, 1);
      await reconfigured;
      await _finish(p);
      expect(images.calls, 2);
      expect(hasImage(await p.page(0)), isTrue);
      expect(sink.diagnostics, isEmpty);
    });

    for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
      test('${mode.name}: a página refeita de um capítulo sem imagens é a do '
          'índice, sem pedir de novo', () async {
        final config = LayoutConfig(
          viewportWidth: 448,
          viewportHeight: 624,
          mode: mode,
        );
        final images = _Images([_broken, _broken]);
        final p = _paginator(book(), images: images, config: config);
        await _finish(p);
        final total = p.index.pageCountOf(0);
        final first = [for (var n = 0; n < total; n++) _shape(await p.page(n))];
        await _finish(p, target: far);
        await p.step(target: far);
        expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
        for (var n = 0; n < total; n++) {
          expect(_shape(await p.page(n)), first[n], reason: 'página $n');
        }
        expect(images.calls, 2);
      });
    }

    test('depois do reconfigure as imagens são pedidas de novo, também na '
        'configuração em que faltaram (fora do cache)', () async {
      final images = _Images([_broken, _broken]);
      final p = _paginator(book(), images: images);
      await _finish(p);
      expect(hasImage(await p.page(0)), isFalse, reason: 'controle');
      await p.reconfigure(config: small, keep: here);
      await _finish(p);
      expect(images.calls, 3);
      expect(hasImage(await p.page(0)), isTrue);
      await p.reconfigure(config: _config, keep: here);
      await _finish(p);
      expect(images.calls, 3, reason: 'o tamanho já se sabe');
      expect(hasImage(await p.page(0)), isTrue);
      // O índice é o de quem sempre teve a imagem, não o guardado sem ela.
      final sound = _paginator(book(), images: _Images());
      await _finish(sound);
      List<DocumentPosition> starts(BookPaginator x) => [
        for (var n = 0; n < x.index.length; n++) x.positionOf(n),
      ];
      expect(starts(p), starts(sound));
      // Controle: a configuração com as imagens volta do cache.
      final before = images.calls;
      await p.reconfigure(config: small, keep: here);
      await _finish(p);
      expect(p.index.pageCountOf(0), greaterThan(4));
      expect(images.calls, before);
    });

    test('refazer a página não pede as imagens de novo: uma falha nova não '
        'a esvazia nem relata nada', () async {
      final sink = CollectingDiagnosticSink();
      final images = _Images();
      final p = _paginator(book(), images: images, sink: sink);
      await _finish(p);
      final first = _shape(await p.page(0));
      await _finish(p, target: far);
      await p.step(target: far);
      expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
      images.errors.addAll(_always(_broken));
      expect(_shape(await p.page(0)), first);
      expect(images.calls, 1);
      expect(sink.diagnostics, isEmpty);
    });

    test('capítulo com uma imagem já conhecida e outra nova: só a nova é '
        'pedida, e as duas aparecem', () async {
      final images = _Images();
      final p = _paginator(
        _Book([
          chapter('<img src="a.png"/>'),
          chapter('<img src="a.png"/><img src="b.png"/>'),
        ]),
        images: images,
      );
      await _finish(p);
      expect(images.asked, [
        ['OEBPS/text/a.png'],
        ['OEBPS/text/b.png'],
      ]);
      final page = await p.page(p.index.firstPageOfChapter(1));
      expect(
        [
          for (final i in page.items.whereType<ImageItem>())
            (i.path, i.rect.width, i.rect.height),
        ],
        [('OEBPS/text/a.png', 100, 80), ('OEBPS/text/b.png', 100, 80)],
      );
    });

    test('imagem sem tamanho: não é pedida de novo ao refazer a página nem '
        'noutro capítulo; depois do reconfigure, sim', () async {
      final images = _Images()..unreadable.add('OEBPS/text/a.png');
      final p = _paginator(
        _Book([illustrated(), illustrated(), _lines(100), _lines(100)]),
        images: images,
      );
      await _finish(p);
      final first = _shape(await p.page(0));
      images.unreadable.clear();
      await _finish(p, target: far);
      await p.step(target: far);
      expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
      expect(_shape(await p.page(0)), first);
      expect(images.calls, 1);
      await p.reconfigure(config: small, keep: here);
      await _finish(p);
      expect(images.calls, 2);
      expect(hasImage(await p.page(0)), isTrue);
    });

    for (final alone in [false, true]) {
      test('erro comum no pedido ${alone ? 'um a um' : 'em lote'}: a imagem '
          'fica sem tamanho, sem outro pedido até o reconfigure', () async {
        final sink = CollectingDiagnosticSink();
        final images = _Images([if (alone) _broken, StateError('interno')]);
        final p = _paginator(book(), images: images, sink: sink);
        await _finish(p);
        final calls = alone ? 2 : 1;
        expect(images.calls, calls);
        final first = _shape(await p.page(0));
        expect(first, contains('Mapa'));
        await _finish(p, target: far);
        await p.step(target: far);
        expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
        expect(_shape(await p.page(0)), first);
        expect(images.calls, calls);
        expect(sink.diagnostics.map((d) => d.code), [
          DiagnosticCodes.layoutImageUnreadable,
        ]);
        await p.reconfigure(config: small, keep: here);
        await _finish(p);
        expect(hasImage(await p.page(0)), isTrue);
      });
    }

    /// Capítulo que usa as famílias [names], cada uma no seu arquivo.
    TestChapter inFonts(List<String> names) => chapter(
      [for (final n in names) '<p class="$n">texto</p>'].join(),
      css: [
        for (final n in names)
          '@font-face{font-family:$n; src:url($n.ttf)} .$n{font-family:$n}',
      ].join(' '),
    );

    /// Registro cujas fontes de [killers] derrubam o worker; os caminhos
    /// lidos vão a [reads].
    FontRegistry killing(
      Set<String> killers,
      List<String> reads,
      CollectingDiagnosticSink sink,
    ) => FontRegistry(_Loader([]), (path) async {
      final name = path.split('/').last.split('.').first;
      reads.add(name);
      if (killers.contains(name)) {
        throw WorkerFailedException('x', fatal: false);
      }
      return Uint8List.fromList([...'true'.codeUnits, 0, 1, 2, 3]);
    }, sink: sink);

    test('fonte já carregada: não é relatada nem lida de novo depois do teto '
        'de quedas', () async {
      final sink = CollectingDiagnosticSink();
      final reads = <String>[];
      final p = _paginator(
        _Book([
          inFonts(['Boa']),
          inFonts(['Ma', 'Mb', 'Mc', 'Boa']),
          inFonts(['Nova', 'Md', 'Boa']),
          inFonts(['Tarde', 'Boa']),
        ]),
        fonts: killing({'Ma', 'Mb', 'Mc', 'Md'}, reads, sink),
        sink: sink,
      );
      await _finish(p);
      expect(reads, [
        'Boa',
        ...['Ma', 'Ma', 'Mb'],
        ...['Nova', 'Md'],
      ], reason: '4 quedas');
      for (final (name, lost) in [
        ('Boa', false),
        ('Ma', true),
        ('Mb', true),
        ('Mc', true),
        ('Md', true),
        ('Nova', false),
        ('Tarde', true),
      ]) {
        expect(
          sink.diagnostics.where((d) => d.message.contains('"$name"')),
          hasLength(lost ? 1 : 0),
          reason: name,
        );
      }
    });

    test('@font-face repetido (mesma família e arquivo) que derruba o worker: '
        '2 quedas', () async {
      final sink = CollectingDiagnosticSink();
      final reads = <String>[];
      const face = '@font-face{font-family:Ma; src:url(Ma.ttf)} ';
      final p = _paginator(
        _Book([
          chapter(
            '<p class="a">texto</p>',
            css: '$face$face.a{font-family:Ma}',
          ),
        ]),
        fonts: killing({'Ma'}, reads, sink),
        sink: sink,
      );
      await _finish(p);
      expect(reads, ['Ma', 'Ma']);
      expect(p.index.pageCountOf(0), 1);
    });

    test('falha numa configuração e volta à outra pelo cache: a página '
        'refeita tem a imagem', () async {
      final images = _Images();
      final p = _paginator(book(), images: images);
      await _finish(p);
      final first = _shape(await p.page(0));
      images.errors.addAll(_always(_broken));
      await p.reconfigure(config: small, keep: here);
      await _finish(p);
      await p.reconfigure(config: _config, keep: far);
      await _finish(p, target: far);
      expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
      expect(_shape(await p.page(0)), first);
      expect(hasImage(await p.page(0)), isTrue);
    });

    /// Capítulo de 100 linhas na fonte do livro.
    TestChapter lettered() => chapter(
      '<p class="a">${wordsForLines(100)}</p>',
      css:
          '@font-face{font-family:Corpo; src:url(corpo.ttf)} '
          'body{margin:0} p.a{margin:0; font-family:Corpo}',
    );

    for (final (name, error) in <(String, Object)>[
      ('GalleyException', _broken),
      ('queda do worker', WorkerFailedException('x', fatal: false)),
      ('outro erro de leitura', StateError('disco')),
    ]) {
      test('fonte perdida ($name): outro capítulo não a carrega depois, e a '
          'página refeita conserva contagem, início e texto', () async {
        var reads = 0;
        final loaded = <String>[];
        final registry = FontRegistry(_Loader(loaded), (path) async {
          if (reads++ < 2) throw error;
          return Uint8List.fromList([...'true'.codeUnits, 0, 1, 2, 3]);
        });
        final p = _paginator(
          _Book([lettered(), lettered(), lettered(), lettered()]),
          fonts: registry,
          measurer: _FontAwareMeasurer(loaded),
        );
        await _finish(p);
        final total = p.index.pageCountOf(0);
        final first = [for (var n = 0; n < total; n++) _shape(await p.page(n))];
        await _finish(p, target: far);
        await p.step(target: far);
        expect(p.pageIfReady(0), isNull, reason: 'controle: fora da memória');
        expect([
          for (var n = 0; n < total; n++) _shape(await p.page(n)),
        ], first);
        expect(p.index.pageCountOf(0), total);
        expect(reads, 2);
        // Na repaginação ela é pedida de novo, menos a que derruba o worker.
        await p.reconfigure(config: small, keep: here);
        await _finish(p);
        expect(loaded, hasLength(error is WorkerFailedException ? 0 : 1));
        // De volta: o layout sem a fonte não vem do cache.
        await p.reconfigure(config: _config, keep: here);
        await _finish(p);
        expect(
          p.index.pageCountOf(0),
          error is WorkerFailedException ? total : greaterThan(total),
        );
      });
    }

    test('fontes: falha que persiste, o texto sai na fonte reserva, com um '
        'diagnóstico; a página refeita não as pede de novo', () async {
      final sink = CollectingDiagnosticSink();
      var reads = 0;
      final registry = FontRegistry(_Loader([]), (path) async {
        reads++;
        throw _broken;
      }, sink: sink);
      final p = _paginator(
        _Book([
          chapter(
            '<p class="a">${wordsForLines(100)}</p>',
            css:
                '@font-face{font-family:Corpo; src:url(corpo.ttf)} '
                'body{margin:0} p.a{margin:0; font-family:Corpo}',
          ),
          _lines(100),
          _lines(100),
          _lines(100),
        ]),
        fonts: registry,
        sink: sink,
      );
      await _finish(p);
      expect(reads, 2);
      expect(p.index.pageCountOf(0), 4);
      final first = _shape(await p.page(1));
      await _finish(p, target: far);
      await p.step(target: far);
      expect(p.pageIfReady(1), isNull, reason: 'controle: fora da memória');
      expect(_shape(await p.page(1)), first);
      expect(reads, 2);
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.layoutFontUnusable,
      ]);
      // Outra configuração: pedidas de novo, sem repetir o diagnóstico.
      await p.reconfigure(config: small, keep: here);
      await _finish(p);
      expect(reads, 4);
      expect(sink.diagnostics, hasLength(1));
    });
  });

  group('índice de páginas', () {
    test('3 capítulos de 100, 1 e 45 linhas → 4 + 1 + 2 páginas', () async {
      final p = _paginator(_Book([_lines(100), _lines(1), _lines(45)]));
      await _finish(p);
      expect(p.complete, isTrue);
      expect(p.index.length, 7);
      expect(p.index.firstPageOfChapter(0), 0);
      expect(p.index.firstPageOfChapter(1), 4);
      expect(p.index.firstPageOfChapter(2), 5);
      expect(p.positionOf(4).spineIndex, 1);
      expect(
        [for (var i = 0; i < 7; i++) p.index.spineOf(i)],
        [0, 0, 0, 0, 1, 2, 2],
      );
    });

    test('bytes do índice por página: posição de leitura (8) + uma faixa '
        '(12) no texto corrido', () async {
      final p = _paginator(_Book([_lines(100)]));
      await _finish(p);
      expect(p.index.length, 4);
      // Texto corrido: uma faixa por página depois de juntar as vizinhas.
      expect(p.index.runCountOf(0), 4);
      // Arranjos aparados no fim do capítulo: 20 bytes por página + o fixo.
      expect(p.index.retainedBytes, lessThanOrEqualTo(4 * 20 + 64));
      expect(p.index.bytesPerPage, lessThanOrEqualTo(20 + 64 ~/ 4));
    });

    test('pageOf: 3ª linha da página 2 → 2; antes do livro → 0', () async {
      final c = _lines(100);
      final p = _paginator(_Book([c]));
      await _finish(p);
      final node = _textNode(c.document.tree, 'aaaa');
      // Página 2 começa na linha 60; a 3ª linha dela é a 62.
      expect(p.pageOf(DocumentPosition(0, node, 62 * 50 + 10)), 2);
      expect(p.pageOf(DocumentPosition(0, node, 60 * 50)), 2);
      expect(p.pageOf(DocumentPosition(0, node, 60 * 50 - 1)), 1);
      expect(p.pageOf(const DocumentPosition(-1, 0, 0)), 0);
      expect(p.pageOf(const DocumentPosition(0, 0, 0)), 0);
      expect(p.pageOf(const DocumentPosition(9, 0, 0)), 3);
      for (var i = 0; i < p.index.length; i++) {
        expect(p.pageOf(p.positionOf(i)), i);
      }
    });

    test('páginas deslocadas pelas margens (F-08)', () async {
      final p = _paginator(_Book([_lines(3)]));
      await _finish(p);
      final page = await p.page(0);
      expect(page.clip, const LayoutRect(24, 24, 400, 576));
      final item = page.items.whereType<TextLinesItem>().single;
      expect(item.dx, 24);
      expect(item.dy, 24);
      expect(page.positions.first.rect.left, 24);
      expect(page.positions.first.rect.top, 24);
    });
  });

  group('prioridade', () {
    test('o capítulo do alvo vem antes; repetir termina o livro', () async {
      final book = _Book([_lines(100), _lines(1), _lines(45)]);
      final p = _paginator(book);
      const target = DocumentPosition(2, 0, 0);
      expect(
        await p.step(target: target, budgetMicros: 1 << 30),
        LayoutStep.targetReady,
      );
      expect(p.index.pageCountOf(2), 2);
      // Uma atrás: a última do capítulo 1; o capítulo 0 ainda não.
      expect(p.index.isComplete(1), isTrue);
      expect(p.index.isStarted(0), isFalse);
      expect(book.calls, [2, 1]);
      expect(p.pageOf(target), 1);
      await _finish(p, target: target);
      expect(p.index.length, 7);
      expect(p.pageOf(target), 5);
    });

    test('alvo no meio: página dele + 2 à frente + 1 atrás', () async {
      final c = _lines(300); // 10 páginas
      final p = _paginator(_Book([c, _lines(100)]));
      final node = _textNode(c.document.tree, 'aaaa');
      final target = DocumentPosition(0, node, 150 * 50); // página 5
      expect(
        await p.step(target: target, budgetMicros: 1 << 30),
        LayoutStep.targetReady,
      );
      expect(p.index.pageCountOf(0), 8);
      expect(p.index.isComplete(0), isFalse);
      expect(p.pageOf(target), 5);
      // Perto do fim: as 2 à frente atravessam para o capítulo seguinte.
      final end = DocumentPosition(0, node, 290 * 50);
      expect(
        await p.step(target: end, budgetMicros: 1 << 30),
        LayoutStep.targetReady,
      );
      expect(p.index.isComplete(0), isTrue);
      expect(p.index.pageCountOf(1), 2);
      expect(p.index.isComplete(1), isFalse);
    });

    test('pageOf é null enquanto a página não se sabe', () async {
      final c = _lines(300);
      final p = _paginator(_Book([c]));
      final node = _textNode(c.document.tree, 'aaaa');
      expect(p.pageOf(DocumentPosition(0, node, 0)), isNull);
      await p.step(target: DocumentPosition(0, node, 0), budgetMicros: 1 << 30);
      expect(p.pageOf(DocumentPosition(0, node, 0)), 0);
      expect(p.pageOf(DocumentPosition(0, node, 280 * 50)), isNull);
    });
  });

  group('orçamento', () {
    test('100 parágrafos de 500 caracteres: passos ≤ 4000 µs', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final body = List.filled(
        100,
        '<p>${List.filled(100, 'aaaa').join(' ')}</p>',
      ).join();
      final p = _paginator(
        _Book([chapter(body)]),
        measurer: measurer,
        clock: clock,
      );
      var steps = 0;
      while (true) {
        final before = clock.elapsedMicros;
        final r = await p.step(target: const DocumentPosition(0, 0, 0));
        steps++;
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000));
        if (r == LayoutStep.complete) break;
      }
      expect(p.budgetOverruns, 0);
      expect(steps, greaterThan(10));
      expect(p.index.length, greaterThan(0));
    });

    test('parágrafo de 50.000 caracteres: passos ≤ 4000 µs', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final text = List.filled(10000, 'aaaa').join(' ');
      final p = _paginator(
        _Book([chapter('<p>$text</p>')]),
        measurer: measurer,
        clock: clock,
      );
      var steps = 0;
      while (true) {
        final before = clock.elapsedMicros;
        final r = await p.step(target: const DocumentPosition(0, 0, 0));
        steps++;
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000));
        if (r == LayoutStep.complete) break;
      }
      expect(p.budgetOverruns, 0);
      expect(steps, greaterThan(10));
      expect(p.index.length, 34); // 1000 linhas / 30
    });

    test('orçamento 100 com blocos de 500: 1 pedaço por passo, '
        'cada um conta estouro', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final body = List.filled(
        20,
        '<p>${List.filled(100, 'aaaa').join(' ')}</p>',
      ).join();
      final p = _paginator(
        _Book([chapter(body)]),
        measurer: measurer,
        clock: clock,
      );
      var measuring = 0;
      var over = 0;
      while (true) {
        final before = clock.elapsedMicros;
        final calls = measurer.layoutCalls;
        final r = await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 100,
        );
        final dt = clock.elapsedMicros - before;
        if (dt > 100) over++;
        if (dt > 0) {
          measuring++;
          // Uma unidade só: um pedaço (até ~200 caracteres medidos).
          expect(dt, lessThanOrEqualTo(300));
          expect(measurer.layoutCalls - calls, 1);
        }
        if (r == LayoutStep.complete) break;
      }
      expect(measuring, greaterThan(20));
      // Todo passo que mede passa de 100 µs, salvo o resto de 99
      // caracteres de cada parágrafo (3 pedaços: 200 + 200 + 99).
      expect(over, 40);
      expect(p.budgetOverruns, over);
    });

    test('tabela grande (Carry T11): larguras e partição em unidades, '
        'passos ≤ 4000 µs', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final rows = List.generate(
        2000,
        (i) => '<tr><td>linha $i</td><td>bb cc</td><td>ddd</td></tr>',
      ).join();
      final p = _paginator(
        _Book([chapter('<table>$rows</table>')]),
        measurer: measurer,
        clock: clock,
      );
      var steps = 0;
      while (true) {
        final before = clock.elapsedMicros;
        final r = await p.step(target: const DocumentPosition(0, 0, 0));
        steps++;
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000));
        if (r == LayoutStep.complete) break;
      }
      expect(p.budgetOverruns, 0);
      expect(steps, greaterThan(5));
      expect(p.index.length, greaterThan(50));
    });

    test('pedaços: clamp(orçamento/2 ÷ µs por caractere, 200, 6000)', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final text = List.filled(10000, 'aaaa').join(' ');
      final p = _paginator(
        _Book([chapter('<p>$text</p>')]),
        measurer: measurer,
        clock: clock,
      );
      await p.step(target: const DocumentPosition(0, 0, 0), budgetMicros: 2000);
      // 1000 caracteres por pedaço: cada passo mede ~1 pedaço.
      final before = clock.elapsedMicros;
      await p.step(target: const DocumentPosition(0, 0, 0), budgetMicros: 2000);
      expect(clock.elapsedMicros - before, inInclusiveRange(900, 2000));
    });
  });

  group('capítulos que não dá para ler (Revisão 5)', () {
    test('provedor com GalleyException → 1 página indisponível, a posição '
        'cai nela, e diagnóstico', () async {
      final sink = CollectingDiagnosticSink();
      final p = _paginator(
        _Book([_lines(100), _lines(10), _lines(45)], failing: {1}),
        sink: sink,
      );
      await _finish(p);
      expect(p.index.pageCountOf(1), 1);
      expect(_count(sink, DiagnosticCodes.layoutChapterUnavailable), 1);
      expect(p.index.pageCountOf(0), 4);
      expect(p.index.pageCountOf(2), 2);
      expect(p.hadInternalError(1), isFalse);
      final n = p.index.firstPageOfChapter(1);
      expect(n, 4);
      expect(p.index.firstPageOfChapter(2), 5);
      for (final at in const [
        DocumentPosition(1, 0, 0),
        DocumentPosition(1, 5, 0),
        DocumentPosition(1, 1 << 20, 7),
      ]) {
        expect(p.pageOf(at), n, reason: '$at');
      }
      expect(p.positionOf(n), const DocumentPosition(1, 0, 0));
      final page = p.pageIfReady(n)!;
      expect(page.unavailable, isTrue);
      expect(page.unavailableSpine, 1);
      expect(page.start, const DocumentPosition(1, 0, 0));
      expect(page.clip, const LayoutRect(24, 24, 400, 576));
      expect(page.items, isEmpty);
      expect(page.paragraphs, isEmpty);
      expect(page.positions, isEmpty);
      // As vizinhas são páginas comuns.
      expect((await p.page(n - 1)).unavailable, isFalse);
      expect((await p.page(n + 1)).unavailable, isFalse);
    });

    test('indisponível: page e preparePage não pedem o capítulo de novo, '
        'mesmo longe da janela', () async {
      final book = _Book(
        [_lines(10), _lines(100), _lines(100), _lines(100)],
        failing: {0},
      );
      final p = _paginator(book);
      await _finish(p, target: const DocumentPosition(3, 0, 0));
      final before = book.calls.length;
      expect((await p.page(0)).unavailableSpine, 0);
      expect((await p.preparePage(0, budgetMicros: 1))?.unavailableSpine, 0);
      expect(book.calls.length, before);
      // Controle: um capítulo comum fora da memória é pedido.
      await p.page(p.index.firstPageOfChapter(1));
      expect(book.calls.length, before + 1);
    });

    test('indisponível conta 1 nos totais e no progresso', () async {
      final p = _paginator(
        _Book([_lines(100), _lines(10), _lines(45)], failing: {1}),
      )..setEstimates([4, 9, 2]);
      await _finish(p);
      expect(p.estimatedPagesOf(1), 1);
      expect(p.estimatedTotalPages, 7);
      expect(p.progressOf(const DocumentPosition(1, 5, 0)), 4 / 7);
      expect(p.progressOf(const DocumentPosition(2, 0, 0)), 5 / 7);
    });

    test('todos os capítulos indisponíveis: 1 página cada e o livro '
        'completa', () async {
      final p = _paginator(_Book([null, null, null], failing: {0, 1, 2}));
      await _finish(p);
      expect(p.index.length, 3);
      expect(
        [for (var n = 0; n < 3; n++) p.pageIfReady(n)?.unavailableSpine],
        [0, 1, 2],
      );
    });

    for (final sliced in [false, true]) {
      final how = sliced ? 'preparePage' : 'page';
      test('$how: capítulo já paginado que fica indisponível → cada página '
          'fora da memória sai com o aviso e o próprio início, sem '
          'renumerar; a falha passageira se cura', () async {
        final failing = <int>{};
        final sink = CollectingDiagnosticSink();
        final p = _paginator(
          _Book([
            _lines(100),
            _lines(100),
            _lines(100),
            _lines(100),
          ], failing: failing),
          sink: sink,
        );
        await _finish(p, target: const DocumentPosition(3, 0, 0));
        final total = p.index.length;
        final starts = [for (var n = 0; n < total; n++) p.positionOf(n)];
        expect(p.index.pageCountOf(0), 4);
        Future<PageContent?> get(int n) =>
            sliced ? p.preparePage(n, budgetMicros: 1 << 30) : p.page(n);

        failing.add(0);
        for (var n = 0; n < 4; n++) {
          expect(p.pageIfReady(n), isNull);
          final page = (await get(n))!;
          expect(page.unavailableSpine, 0, reason: 'página $n');
          expect(page.start, starts[n], reason: 'página $n');
          expect(page.clip, const LayoutRect(24, 24, 400, 576));
          expect(page.items, isEmpty);
          // Nada guardado: o próximo pedido tenta de novo.
          expect(p.pageIfReady(n), isNull);
        }
        expect(p.index.length, total);
        expect([for (var n = 0; n < total; n++) p.positionOf(n)], starts);
        expect(_count(sink, DiagnosticCodes.layoutChapterUnavailable), 1);

        failing.clear();
        for (var n = 0; n < 4; n++) {
          final page = (await get(n))!;
          expect(page.unavailable, isFalse, reason: 'página $n');
          expect(page.items, isNotEmpty, reason: 'página $n');
          expect(page.start, starts[n]);
        }
        expect(p.index.length, total);
      });

      test('$how: erro interno ao refazer um capítulo já paginado → página '
          'vazia comum', () async {
        var broken = false;
        final book = _Book([_lines(100), _lines(100), _lines(100)]);
        final p = BookPaginator(
          chapterCount: 3,
          provider: (s) =>
              broken ? throw StateError('interno') : book.provide(s),
          measurer: FakeTextMeasurer(),
          config: _config,
          resources: (_) async => null,
          imageSizes: resolveImageSizes,
        );
        await _finish(p, target: const DocumentPosition(2, 0, 0));
        expect(p.pageIfReady(1), isNull);
        broken = true;
        final page = sliced ? (await p.preparePage(1))! : await p.page(1);
        expect(page.unavailable, isFalse);
        expect(page.items, isEmpty);
        expect(page.start, p.positionOf(1));
      });
    }

    test('repaginação: o indisponível continua 1 página, com a área nova; '
        'se o provedor volta a entregar, o layout real', () async {
      final failing = {1};
      final book = _Book([
        _lines(100),
        _lines(45),
        _lines(10),
      ], failing: failing);
      final p = _paginator(book);
      await _finish(p);
      const keep = DocumentPosition(1, 5, 0);
      const small = LayoutConfig(viewportWidth: 448, viewportHeight: 336);
      await p.reconfigure(config: small, keep: keep);
      await _finish(p, target: keep);
      expect(p.index.pageCountOf(1), 1);
      final page = p.pageIfReady(p.pageOf(keep)!)!;
      expect(page.unavailableSpine, 1);
      expect(page.clip, const LayoutRect(24, 24, 400, 288));

      failing.clear();
      await p.reconfigure(config: _config, keep: keep);
      await _finish(p, target: keep);
      expect(p.index.pageCountOf(1), 2);
      expect((await p.page(p.pageOf(keep)!)).unavailable, isFalse);
    });

    test('repaginação sem orçamento com keep depois do indisponível: 1 '
        'página', () async {
      final book = _Book([_lines(10), _lines(45), _lines(10)], failing: {1});
      final p = _paginator(book);
      const keep = DocumentPosition(2, 0, 0);
      // Provedor novo sem resumos: os capítulos até o de keep são pedidos
      // já na repaginação.
      final n = await p.reconfigureNow(provider: book.provide, keep: keep);
      expect(p.index.pageCountOf(1), 1);
      expect(p.index.spineOf(n), 2);
      expect(p.pageIfReady(p.index.firstPageOfChapter(1))?.unavailableSpine, 1);
    });

    test('cache: a página do indisponível não entra no lugar do layout '
        'real, nem o layout real antigo no lugar dela', () async {
      final failing = <int>{};
      final book = _Book([_lines(10), _lines(100)], failing: failing);
      final p = _paginator(book);
      await _finish(p);
      expect(p.index.pageCountOf(1), 4);
      const keep = DocumentPosition(0, 0, 0);
      const small = LayoutConfig(viewportWidth: 448, viewportHeight: 336);
      // O capítulo deixa de poder ser lido numa configuração nova…
      failing.add(1);
      await p.reconfigure(config: small, keep: keep);
      await _finish(p);
      expect(p.index.pageCountOf(1), 1);
      // …e, de volta à antiga, as 4 páginas do cache sairiam vazias.
      await p.reconfigure(config: _config, keep: keep);
      await _finish(p);
      expect(p.index.pageCountOf(1), 1);
      expect((await p.page(1)).unavailableSpine, 1);
      // Legível de novo: o layout real, em ambas.
      failing.clear();
      await p.reconfigure(config: _config, keep: keep);
      await _finish(p);
      expect(p.index.pageCountOf(1), 4);
      expect((await p.page(1)).unavailable, isFalse);
      await p.reconfigure(config: small, keep: keep);
      await _finish(p);
      expect(p.index.pageCountOf(1), greaterThan(4));
    });

    test('lado a lado: o indisponível abre a própria vista', () async {
      final p = _paginator(
        _Book([_lines(10), _lines(10), _lines(10)], failing: {1}),
        config: const LayoutConfig(
          viewportWidth: 896,
          viewportHeight: 624,
          mode: ReadingMode.spread,
        ),
      );
      await _finish(p);
      expect(p.index.length, 3);
      final s = p.spreadOf(1);
      expect((s.left, s.right), (1, null));
    });

    test(
      'exceção não-Galley do provedor → internalError e 0 páginas',
      () async {
        final sink = CollectingDiagnosticSink();
        final book = _Book([_lines(10), _lines(10)]);
        final p = BookPaginator(
          chapterCount: 2,
          provider: (s) async {
            if (s == 0) throw StateError('defeito');
            return book.provide(s);
          },
          measurer: FakeTextMeasurer(),
          config: _config,
          resources: (_) async => null,
          imageSizes: resolveImageSizes,
          sink: sink,
        );
        await _finish(p);
        expect(p.index.pageCountOf(0), 0);
        expect(p.index.pageCountOf(1), 1);
        expect(_count(sink, DiagnosticCodes.layoutInternalError), 1);
        expect(p.hadInternalError(0), isTrue);
      },
    );

    test('body{display:none} → 0; capa SVG sem texto → 1', () async {
      final hidden = chapter(
        '<p>${wordsForLines(5)}</p>',
        css: 'body{display:none}',
      );
      final cover = chapterSource(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" version="1.1" '
        'width="100%" height="100%" viewBox="0 0 600 800">'
        '<image width="600" height="800" xlink:href="capa.jpg"/></svg>',
        path: 'OEBPS/capa.svg',
        mediaType: 'image/svg+xml',
      );
      final p = _paginator(_Book([hidden, cover, _lines(10)]));
      await _finish(p);
      expect(p.index.pageCountOf(0), 0);
      expect(p.index.pageCountOf(1), 1);
      expect(p.index.pageCountOf(2), 1);
      expect(p.pageOf(const DocumentPosition(0, 3, 0)), 0);
      final page = await p.page(0);
      expect(page.items.whereType<ImageItem>(), hasLength(1));
    });

    test('capítulo vazio no fim → pageOf dá a última página', () async {
      final p = _paginator(_Book([_lines(40), chapter('')]));
      await _finish(p);
      expect(p.index.length, 2);
      expect(p.index.pageCountOf(1), 0);
      expect(p.pageOf(const DocumentPosition(1, 0, 0)), 1);
      expect(p.pageOf(const DocumentPosition(1, 99, 3)), 1);
    });

    test('erro interno no layout → layout simples com o texto', () async {
      final sink = CollectingDiagnosticSink();
      final good = chapter('<p>primeiro parágrafo</p><p>segundo</p>');
      final s = good.styled;
      final broken = StyledDocument(
        styles: s.styles,
        elementStyles: Int32List(2), // curto demais: índice fora
        pseudoElements: Int32List(0),
        pseudoKinds: Uint8List(0),
        pseudoStyles: Int32List(0),
        generatedTexts: const [],
        fontFaces: const [],
        pageMargins: null,
      );
      final p = _paginator(
        _Book(
          [_lines(10), good, _lines(10)],
          override: {1: ChapterInput(document: good.document, styled: broken)},
        ),
        sink: sink,
      );
      await _finish(p);
      expect(_count(sink, DiagnosticCodes.layoutInternalError), 1);
      expect(p.hadInternalError(1), isTrue);
      expect(p.index.pageCountOf(1), 1);
      final page = await p.page(p.index.firstPageOfChapter(1));
      final texts = [
        for (final s in page.positions)
          good.document.tree.textOf(s.node).substring(s.start, s.end),
      ];
      expect(texts, ['primeiro parágrafo', 'segundo']);
      expect(page.items.whereType<TextLinesItem>(), hasLength(2));
      expect(page.clip, const LayoutRect(24, 24, 400, 576));
      // Vizinhos intactos.
      expect(p.index.pageCountOf(0), 1);
      expect(p.index.pageCountOf(2), 1);
    });
  });

  group('página degenerada (Revisão 3)', () {
    for (final (w, h) in [(0.0, -10.0), (1.0, 1.0), (double.nan, 600.0)]) {
      test('viewport $w × $h termina sem exceção', () async {
        final c = LayoutConfig(viewportWidth: w, viewportHeight: h);
        expect(c.pageWidth, greaterThanOrEqualTo(1));
        expect(c.pageHeight, greaterThanOrEqualTo(1));
        final p = _paginator(
          _Book([chapter('<p>aaaa bbbb</p><img src="x.png"/>'), _lines(1)]),
          config: c,
        );
        await _finish(p);
        expect(p.complete, isTrue);
        expect(p.index.length, greaterThan(0));
      });
    }
  });

  group('posição em conteúdo que muda de forma (Revisão 4)', () {
    test('nó display:none na fronteira → página do visível seguinte', () async {
      final c = chapter(
        '<p>${wordsForLines(30)}</p>'
        '<p style="display:none">escondido</p>'
        '<p>${wordsForLines(5)}</p>',
      );
      final p = _paginator(_Book([c]));
      await _finish(p);
      expect(p.index.length, 2);
      final hidden = _textNode(c.document.tree, 'escondido');
      expect(p.pageOf(DocumentPosition(0, hidden, 3)), 1);
      expect(p.pageOf(DocumentPosition(0, hidden - 1, 0)), 1);
      final first = _textNode(c.document.tree, 'aaaa');
      expect(p.pageOf(DocumentPosition(0, first, 30 * 50 - 2)), 0);
    });

    test('deslocamento dentro de palavra hifenizada → página da linha '
        'dela', () async {
      final word = 'extraordinarily';
      final text = List.generate(
        800,
        (i) => i % 3 == 0 ? word : 'ab',
      ).join(' ');
      final c = chapter(
        '<p lang="en">$text</p>',
        css: 'body{margin:0} p{margin:0; hyphens:auto}',
      );
      final p = _paginator(_Book([c]), hyphenate: true);
      await _finish(p);
      final tree = c.document.tree;
      var splitWords = 0;
      for (var i = 0; i < p.index.length; i++) {
        final page = await p.page(i);
        for (final s in page.positions) {
          if (tree.kindOf(s.node) != NodeKind.text) continue;
          for (var o = s.start; o < s.end; o++) {
            expect(
              p.pageOf(DocumentPosition(0, s.node, o)),
              i,
              reason: 'offset $o',
            );
          }
          final t = tree.textOf(s.node);
          if (i > 0 &&
              identical(s, page.positions.first) &&
              s.start > 0 &&
              t.codeUnitAt(s.start - 1) != 0x20) {
            splitWords++;
          }
        }
      }
      expect(
        splitWords,
        greaterThan(0),
        reason: 'nenhuma página partiu palavra',
      );
    });
  });

  group('memória e provedor', () {
    test('page(n) de capítulo descarregado pede o capítulo de novo', () async {
      final book = _Book([_lines(100), _lines(100), _lines(100)]);
      final p = _paginator(book);
      await _finish(p, target: const DocumentPosition(2, 0, 0));
      final before = book.calls.length;
      final page = await p.page(1);
      expect(book.calls.length, before + 1);
      expect(book.calls.last, 0);
      expect(page.start, p.positionOf(1));
      expect(page.items.whereType<TextLinesItem>(), isNotEmpty);
      // Já guardado: não pede de novo.
      await p.page(2);
      expect(book.calls.length, before + 1);
    });

    test('retarget: devolve false antes da janela posta e true depois; move '
        'memory.current sem layout', () async {
      final c = _lines(300); // 10 páginas
      final p = _paginator(_Book([c, _lines(100)]));
      final node = _textNode(c.document.tree, 'aaaa');
      expect(
        await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ),
        isNot(LayoutStep.progressed),
      );
      final far = DocumentPosition(0, node, 150 * 50); // página 5
      var pages = p.index.length;
      expect(await p.retarget(far), isFalse, reason: 'janela por paginar');
      expect(p.index.length, pages, reason: 'nenhuma unidade de layout');
      for (var i = 0; ; i++) {
        if (i > 10000) fail('o alvo não ficou pronto');
        if (await p.step(target: far) != LayoutStep.progressed) break;
      }
      expect(p.memory.current, 5);
      pages = p.index.length;
      final near = p.positionOf(1);
      expect(await p.retarget(near), isTrue);
      expect(p.index.length, pages, reason: 'nenhuma unidade de layout');
      expect(p.memory.current, p.pageOf(near));
      expect(p.memory.current, 1);
    });
  });

  group('margens efetivas (F-09)', () {
    test('max(app, min(@page, 12,5%))', () {
      const c = LayoutConfig(viewportWidth: 400, viewportHeight: 800);
      final m = c.effectiveMargins(
        const PageMargins(
          top: CssLengthSpec(px: 200), // 12,5% de 800 = 100
          right: CssLengthSpec(px: 10), // menor que o app (24)
          bottom: CssLengthSpec(em: 3), // 48
          left: CssLengthSpec(percent: 10), // 40
        ),
      );
      expect(m, const PageInsets(top: 100, right: 24, bottom: 48, left: 40));
      expect(c.effectiveMargins(null), const PageInsets.all(24));
    });

    test('o @page do capítulo desloca o conteúdo', () async {
      final c = chapter(
        '<p>${wordsForLines(2)}</p>',
        css:
            '@page{margin-left:60px; margin-top:40px} body{margin:0} '
            'p{margin:0}',
      );
      final p = _paginator(_Book([c]));
      await _finish(p);
      expect(p.marginsOf(0)!.left, 56); // 12,5% de 448
      expect(p.marginsOf(0)!.top, 40);
      final page = await p.page(0);
      expect(page.clip.left, 56);
      expect(page.clip.top, 40);
      expect(page.clip.width, 448 - 56 - 24);
    });

    test('spread: (largura − gap) / 2; layoutHash muda com o modo', () {
      const a = LayoutConfig(
        viewportWidth: 900,
        viewportHeight: 600,
        mode: ReadingMode.spread,
        spreadGap: 4,
      );
      expect(a.pageWidth, 448);
      const b = LayoutConfig(viewportWidth: 900, viewportHeight: 600);
      expect(a.layoutHash, isNot(b.layoutHash));
      expect(
        b.layoutHash,
        const LayoutConfig(viewportWidth: 900, viewportHeight: 600).layoutHash,
      );
    });
  });

  group('fontes do livro', () {
    test('registra as @font-face usadas antes do layout', () async {
      final loaded = <String>[];
      final read = <String>[];
      final registry = FontRegistry(_Loader(loaded), (path) async {
        read.add(path);
        return Uint8List.fromList([...'true'.codeUnits, 0, 1, 2, 3]);
      });
      final c = chapter(
        '<p class="a">texto</p>',
        css:
            '@font-face{font-family:Corpo; src:url(corpo.ttf)} '
            '@font-face{font-family:Outra; src:url(outra.ttf)} '
            'body{margin:0} p.a{margin:0; font-family:Corpo}',
      );
      final p = _paginator(_Book([c]), fonts: registry);
      await _finish(p);
      expect(read, ['OEBPS/text/corpo.ttf']);
      expect(loaded, hasLength(1));
      expect(loaded.single, contains('corpo'));
    });
  });

  group('Fix round 1', () {
    test('I-1: tabela partida — ida e volta posição ↔ página em todas as '
        'páginas', () async {
      final rows = List.generate(
        400,
        (i) => '<tr><td>linha $i</td><td>${wordsForLines(1)}</td></tr>',
      ).join();
      final c = chapter('<p>antes</p><table>$rows</table><p>depois</p>');
      final p = _paginator(_Book([c]));
      await _finish(p);
      expect(p.index.length, greaterThan(20));
      final tree = c.document.tree;
      for (var i = 0; i < p.index.length; i++) {
        expect(p.pageOf(p.positionOf(i)), i, reason: 'página $i');
        if (i > 0) expect(p.positionOf(i) > p.positionOf(i - 1), isTrue);
        final page = await p.page(i);
        for (final sp in page.positions) {
          if (tree.kindOf(sp.node) != NodeKind.text || sp.end <= sp.start) {
            continue;
          }
          expect(
            p.pageOf(DocumentPosition(0, sp.node, sp.start)),
            i,
            reason: 'página $i, nó ${sp.node}',
          );
        }
      }
    });

    for (final (name, body) in [
      (
        'célula alta partida ao lado de uma curta',
        '<p>${wordsForLines(10)}</p><table><tr>'
            '<td>${List.filled(80, wordsForLines(1)).join('<br/>')}</td>'
            '<td>curto</td></tr></table><p>${wordsForLines(40)}</p>',
      ),
      (
        'float alto que continua sozinho depois do texto',
        '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
            '${List.filled(240, 'aaaa').join(' ')}</div>'
            '<p>${wordsForLines(5)}</p>',
      ),
      (
        'float adiado para a página seguinte',
        '<p>${wordsForLines(10)}</p><div style="float:left;width:100px">'
            '${List.filled(240, 'aaaa').join(' ')}</div>'
            '<p>${wordsForLines(200)}</p>',
      ),
      (
        'float mais alto que a página ao lado de texto',
        '<div style="float:left;width:100px">'
            '${List.filled(240, 'aaaa').join(' ')}</div>'
            '<p>${wordsForLines(200)}</p>',
      ),
    ]) {
      test('I-1 (round 2): $name — ida e volta em todas as páginas', () async {
        final c = chapter(body);
        final p = _paginator(_Book([c]));
        await _finish(p);
        // O texto corrido (o maior nó de texto, fora do float/da célula
        // curta) sempre mapeia para a página que o mostra.
        final tree = c.document.tree;
        var main = -1;
        for (var n = 0; n < tree.nodeCount; n++) {
          if (tree.kindOf(n) == NodeKind.text &&
              (main < 0 || tree.textOf(n).length > tree.textOf(main).length)) {
            main = n;
          }
        }
        for (var i = 0; i < p.index.length; i++) {
          final page = await p.page(i);
          for (final sp in page.positions) {
            // Só linhas inteiras na página (a cortada na borda aparece nas
            // duas).
            if (sp.node != main ||
                sp.rect.top < page.clip.top - 0.01 ||
                sp.rect.bottom > page.clip.bottom + 0.01) {
              continue;
            }
            expect(
              p.pageOf(DocumentPosition(0, sp.node, sp.start)),
              i,
              reason: 'página $i, ${sp.start}',
            );
          }
        }
        expect(p.index.length, greaterThan(4));
        for (var i = 0; i < p.index.length; i++) {
          expect(p.pageOf(p.positionOf(i)), i, reason: 'página $i');
          if (i > 0) {
            expect(
              p.positionOf(i) > p.positionOf(i - 1),
              isTrue,
              reason: 'início da página $i: ${p.positionOf(i)}',
            );
          }
        }
      });
    }

    test('I-2: capítulo com erro interno é refeito pelo layout simples, '
        'uma vez', () async {
      final body = List.filled(10, '<p>${wordsForLines(20)}</p>').join();
      final book = _Book([chapter(body), _lines(10), _lines(10)]);
      final measurer = _ThrowingMeasurer(throwAt: 5);
      final sink = CollectingDiagnosticSink();
      final p = BookPaginator(
        chapterCount: 3,
        provider: book.provide,
        measurer: measurer,
        config: _config,
        resources: (_) async => null,
        imageSizes: resolveImageSizes,
        sink: sink,
      );
      await _finish(p);
      expect(p.hadInternalError(0), isTrue);
      final count = p.index.pageCountOf(0);
      expect(count, greaterThan(1));
      List<int> linesOf(PageContent page) => [
        for (final i in page.items.whereType<TextLinesItem>()) i.lineCount,
      ];
      final before = [for (var i = 0; i < count; i++) linesOf(await p.page(i))];
      // Sai da janela: o capítulo 0 é descarregado.
      await p.step(target: const DocumentPosition(2, 0, 0));
      final calls = book.calls.length;
      final after = [for (var i = 0; i < count; i++) linesOf(await p.page(i))];
      expect(after, before);
      expect(book.calls.length, calls + 1);
      expect(after.every((l) => l.isNotEmpty), isTrue);
    });

    test('I-3: capítulo grande de fundo não recomeça com viradas de '
        'página', () async {
      final clock = FakeClock();
      final measurer = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      final book = _Book([
        _lines(3000),
        for (var i = 0; i < 20; i++) _lines(40),
      ]);
      final p = _paginator(book, measurer: measurer, clock: clock);
      var steps = 0;
      for (; steps < 100000 && !p.complete; steps++) {
        final target = DocumentPosition(1 + (steps ~/ 3) % 20, 0, 0);
        await p.step(target: target);
      }
      expect(p.complete, isTrue);
      expect(book.calls.where((c) => c == 0), hasLength(1));
      expect(p.index.pageCountOf(0), 100);
    });

    test('(b) página menor que as margens: área 1×1 dentro da página', () {
      for (final (w, h) in [(10.0, 10.0), (1.0, 1.0), (30.0, 47.0)]) {
        final c = LayoutConfig(viewportWidth: w, viewportHeight: h);
        final a = c.contentAreaFor(c.margins);
        expect(a.width, greaterThanOrEqualTo(1));
        expect(a.height, greaterThanOrEqualTo(1));
        expect(a.left, greaterThanOrEqualTo(0));
        expect(a.top, greaterThanOrEqualTo(0));
        expect(a.right, lessThanOrEqualTo(c.pageWidth + 1e-9));
        expect(a.bottom, lessThanOrEqualTo(c.pageHeight + 1e-9));
      }
      const big = LayoutConfig(viewportWidth: 448, viewportHeight: 624);
      expect(
        big.contentAreaFor(big.margins),
        const LayoutRect(24, 24, 400, 576),
      );
    });

    test('(c) GalleyException na leitura das imagens → capítulo '
        'indisponível', () async {
      final sink = CollectingDiagnosticSink();
      final book = _Book([chapter('<img src="a.png"/>'), _lines(3)]);
      final p = BookPaginator(
        chapterCount: 2,
        provider: book.provide,
        measurer: FakeTextMeasurer(),
        config: _config,
        resources: (_) async => throw const BookClosedException(),
        imageSizes: resolveImageSizes,
        sink: sink,
      );
      await _finish(p);
      expect(p.index.pageCountOf(0), 0);
      expect(p.index.pageCountOf(1), 1);
      expect(_count(sink, DiagnosticCodes.layoutChapterUnavailable), 1);
    });
  });

  group('entrada pré-montada, época de estilo e numeração', () {
    test(
      'styleEpoch da entrada vai para todas as páginas do capítulo',
      () async {
        final c = _lines(100);
        final book = _Book(
          [c, _lines(10)],
          override: {
            0: ChapterInput(
              document: c.document,
              styled: c.styled,
              styleEpoch: 7,
            ),
          },
        );
        final p = _paginator(book);
        await _finish(p);
        expect(p.index.pageCountOf(0), greaterThan(1));
        for (var i = 0; i < p.index.length; i++) {
          final page = await p.page(i);
          expect(page.styleEpoch, i < p.index.pageCountOf(0) ? 7 : 0);
        }
        // Página refeita (fora da janela de memória) também leva a época.
        final far = await p.page(0);
        expect(far.styleEpoch, 7);
      },
    );

    test('com boxes e summary prontos não monta árvore nem hash; páginas '
        'iguais', () async {
      final cs = [_lines(100), _lines(45)];
      final plain = _paginator(_Book(cs));
      final built = BookPaginator.debugBoxTreeBuilds;
      final hashed = BookPaginator.debugSummaryBuilds;
      await _finish(plain);
      expect(BookPaginator.debugBoxTreeBuilds - built, 2);
      expect(BookPaginator.debugSummaryBuilds - hashed, 2);

      final ready = _Book(
        cs,
        override: {
          for (var i = 0; i < cs.length; i++)
            i: ChapterInput(
              document: cs[i].document,
              styled: cs[i].styled,
              boxes: buildBoxTree(
                cs[i].document,
                cs[i].styled,
                sink: const NullDiagnosticSink(),
              ),
              summary: ChapterSummary(
                styleHash: layoutStyleHash(cs[i].styled),
                nodeCount: cs[i].document.tree.nodeCount,
                pageMargins: cs[i].styled.pageMargins,
                rootFontSize: 16,
              ),
            ),
        },
      );
      final pre = _paginator(ready);
      final built2 = BookPaginator.debugBoxTreeBuilds;
      final hashed2 = BookPaginator.debugSummaryBuilds;
      await _finish(pre);
      expect(BookPaginator.debugBoxTreeBuilds, built2);
      expect(BookPaginator.debugSummaryBuilds, hashed2);
      expect(pre.index.length, plain.index.length);
      for (var i = 0; i < plain.index.length; i++) {
        expect(pre.index.startOf(i), plain.index.startOf(i));
        final a = await plain.page(i);
        final b = await pre.page(i);
        expect(b.items.length, a.items.length, reason: 'página $i');
        expect(b.positions.length, a.positions.length, reason: 'página $i');
      }
    });

    test('ChapterSummary.of bate com o que o paginador calcula', () {
      final c = _lines(10);
      final sum = ChapterSummary.of(_input(c));
      expect(sum.styleHash, layoutStyleHash(c.styled));
      expect(sum.nodeCount, c.document.tree.nodeCount);
      expect(sum.rootFontSize, greaterThan(0));
    });

    test('estimatedPageNumberOf: páginas antes do capítulo (estimadas) + '
        'página local', () async {
      final clock = FakeClock();
      final p = _paginator(
        _Book([_lines(360), _lines(301), _lines(300)]),
        measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
        clock: clock,
      );
      p.setEstimates(const [10, 10, 10]);
      for (var i = 0; i < 100000 && !p.index.isComplete(0); i++) {
        await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 2000,
        );
      }
      expect(p.index.pageCountOf(0), 12);
      // Capítulo 1 ainda sem páginas: estimativa 10 e as 12 do capítulo 0.
      await _finish(p);
      expect(p.estimatedPageNumberOf(0), 0);
      expect(p.estimatedPageNumberOf(5), 5);
      expect(p.estimatedPageNumberOf(p.index.firstPageOfChapter(1)), 12);
      expect(
        p.estimatedPageNumberOf(p.index.firstPageOfChapter(2) + 3),
        p.index.firstPageOfChapter(2) + 3,
      );
    });
  });
}

/// Medidor falso que lança uma vez, na chamada [throwAt].
final class _ThrowingMeasurer implements TextMeasurer {
  _ThrowingMeasurer({required this.throwAt});

  final int throwAt;
  final FakeTextMeasurer _inner = FakeTextMeasurer();
  int _calls = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    if (++_calls == throwAt) throw StateError('defeito simulado');
    return _inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _inner.relayout(previous, width);
}

/// Mede mais estreito (linhas mais curtas) depois que a fonte carrega.
final class _FontAwareMeasurer implements TextMeasurer {
  _FontAwareMeasurer(this.loaded);

  final List<String> loaded;
  final FakeTextMeasurer _inner = FakeTextMeasurer();

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      _inner.layout(spec, loaded.isEmpty ? width : width * 0.75);

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _inner.relayout(previous, loaded.isEmpty ? width : width * 0.75);
}

final class _Loader implements FontLoader {
  _Loader(this.loaded);

  final List<String> loaded;

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    loaded.add(internalFamily);
    return true;
  }
}
