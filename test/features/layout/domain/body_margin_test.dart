// Margem e padding horizontais do `body` (#111 e #109).
//
// #111: a 1ª página não pode esperar a medida do capítulo inteiro. Os testes
// contam medições de texto e fatias do paginador no relógio falso, nunca tempo
// de parede.
// #109: o conteúdo largo de um bloco não pode tirar a margem dos outros. O
// texto fica sempre entre as margens (a palavra larga quebra); só a tabela
// avança sobre elas.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/counting_measurer.dart';
import '../../../support/layout_fixture.dart'
    show kLayoutTestEnvironment, wordsForLines;
import '../../../support/reader_fixture.dart';

/// Margem do app dos testes; a área de conteúdo tem 400 px.
const double _app = 24;

/// Um livro de um capítulo com o paginador montado sobre ele.
final class _Book {
  _Book._(this.source, this.measurer, this.paginator);

  final InProcessChapterSource source;
  final CountingMeasurer measurer;
  final BookPaginator paginator;

  static Future<_Book> open(String css, String body) async {
    final book = await readerBook(chapters: 1, css: css, body: (_) => body);
    addTearDown(book.close);
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    addTearDown(source.dispose);
    final clock = FakeClock();
    // 20 µs por caractere: um parágrafo de 3 linhas enche uma fatia de 4 ms,
    // como no aparelho.
    final measurer = CountingMeasurer(clock: clock, microsPerChar: 20);
    return _Book._(
      source,
      measurer,
      buildPaginator(
        book: book,
        source: source,
        pool: HyphenatorPool(
          build: (key) async => HyphenationCatalog.buildForKey(key),
        ),
        config: const LayoutConfig(viewportWidth: 448, viewportHeight: 624),
        measurer: measurer,
        priorityOf: (_) => ChapterPriority.target,
        clock: clock,
      ),
    );
  }

  /// Medições e fatias de 4 ms até [target] ter página.
  Future<({int calls, int slices})> until(DocumentPosition target) async {
    var slices = 0;
    while (paginator.pageOf(target) == null) {
      if (slices++ > 5000) fail('sem página para $target em 5.000 fatias');
      await paginator.step(target: target, budgetMicros: 4000);
    }
    return (calls: measurer.calls, slices: slices);
  }

  Future<void> complete() async {
    for (var i = 0; !paginator.index.isComplete(0); i++) {
      if (i > 5000) fail('o capítulo não termina');
      await paginator.step(
        target: const DocumentPosition(0, 0, 0),
        budgetMicros: 1000000,
      );
    }
  }

  /// Os trechos de texto de cada página: (página, 1ª linha, linhas, x, y).
  Future<List<(int, int, int, double, double)>> lines() async {
    await complete();
    return [
      for (var i = 0; i < paginator.index.pageCountOf(0); i++)
        for (final t in (await paginator.page(
          i,
        )).items.whereType<TextLinesItem>())
          (i, t.firstLine, t.lineCount, t.dx, t.dy),
    ];
  }

  /// x do primeiro texto do capítulo, contado da borda da área do app.
  Future<double> left() async => (await lines()).first.$4 - _app;
}

String _paragraphs(int n) => '<p>${wordsForLines(3)}</p>' * n;

void main() {
  const start = DocumentPosition(0, 0, 0);

  group('1ª página com margem horizontal (#111)', () {
    for (final (name, css, wrap) in [
      ('body{margin:0 5%}', 'body{margin:0 5%}', false),
      ('body{padding:0 1em}', 'body{margin:0;padding:0 1em}', false),
      ('margem padrão do body', '', false),
      ('div com margem', 'body{margin:0} div{margin:0 1em}', true),
      (
        'body mais largo que a página',
        'body{width:100%;margin:0;padding:0 5%}',
        false,
      ),
    ]) {
      for (final n in [100, 400]) {
        test('$name, $n parágrafos: custa o mesmo que sem margem', () async {
          final body = _paragraphs(n);
          final plain = await _Book.open('body{margin:0}', body);
          final base = await plain.until(start);
          final book = await _Book.open(css, wrap ? '<div>$body</div>' : body);
          final r = await book.until(start);
          expect(
            r.calls,
            lessThanOrEqualTo(2 * base.calls),
            reason: 'medições (sem margem: ${base.calls})',
          );
          expect(
            r.slices,
            lessThanOrEqualTo(2 * base.slices),
            reason: 'fatias (sem margem: ${base.slices})',
          );
        });
      }
    }
  });

  group('conteúdo largo de um bloco (#109)', () {
    for (final (name, wide) in [
      ('uma palavra larga', '<p>${'b' * 60}</p>'),
      (
        'uma tabela larga',
        '<table><tr><td>${'b' * 30}</td><td>${'b' * 30}</td></tr></table>',
      ),
    ]) {
      for (final (css, left) in [
        ('body{margin:0 40px}', 40.0),
        ('body{margin:0;padding:0 40px}', 40.0),
      ]) {
        test('$name no fim não tira a margem do começo: $css', () async {
          final book = await _Book.open(css, _paragraphs(12) + wide);
          expect(await book.left(), closeTo(left, 1e-6));
        });
      }
    }
  });

  group('garantias', () {
    for (final (css, left) in [
      ('body{margin:0 40px}', 40.0),
      ('body{margin:0;padding:0 40px}', 40.0),
      ('body{margin:0 5%}', 20.0),
    ]) {
      test('$css soma com a margem do app', () async {
        final book = await _Book.open(css, _paragraphs(12));
        expect(await book.left(), closeTo(left, 1e-6));
      });
    }

    // Conteúdo que não cabe entre as margens (320 px), mas cabe na página
    // (400 px).
    for (final (name, body) in [
      ('palavra', '<p>${'b' * 45}</p>'),
      ('palavra solta no body, ao lado de um bloco', '${'b' * 45}<p>c</p>'),
    ]) {
      test('$name que só cabe sem a margem quebra na coluna', () async {
        final book = await _Book.open('body{margin:0 40px}', body);
        final lines = await book.lines();
        expect(lines.first.$3, 2);
        expect([
          for (final l in lines) l.$4 - _app,
        ], everyElement(closeTo(40, 1e-6)));
      });
    }

    test('tabela que só cabe sem a margem fica inteira', () async {
      final book = await _Book.open(
        'body{margin:0 40px}',
        '<table><tr><td>${'b' * 22}</td><td>${'b' * 22}</td></tr></table>',
      );
      expect([for (final l in await book.lines()) l.$3], everyElement(1));
    });

    test('@page: vale a maior entre a do app e a do livro', () async {
      final book = await _Book.open(
        '@page{margin:40px} body{margin:0}',
        _paragraphs(12),
      );
      expect(await book.left(), closeTo(40 - _app, 1e-6));
    });

    for (final (name, wide) in [
      ('sem conteúdo largo', ''),
      ('com palavra larga', '<p>${'b' * 60}</p>'),
      (
        'com tabela larga',
        '<table><tr><td>${'b' * 22}</td><td>${'b' * 22}</td></tr></table>',
      ),
    ]) {
      test('as mesmas páginas entrando pelo começo e pelo meio, '
          '$name', () async {
        final body = _paragraphs(60) + wide + _paragraphs(60);
        final a = await _Book.open('body{margin:0 5%}', body);
        await a.until(start);
        final b = await _Book.open('body{margin:0 5%}', body);
        final tree = (await b.source.chapter(0)).document.tree;
        await b.until(DocumentPosition(0, tree.nodeCount ~/ 2, 0));
        expect(await b.lines(), await a.lines());
      });
    }
  });
}
