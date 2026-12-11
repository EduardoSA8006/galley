// Âncoras de texto no controller (issue #18, Task 6): `anchorBetween`
// (citação com contexto, corte no capítulo do início) e `positionAfter`
// (contagem sem U+FFFC, fronteira de capítulo valendo 0).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';

const String _first =
    'Alfa beta gama delta, um começo longo o bastante para o contexto.';

/// Capítulo 0: dois parágrafos com uma imagem no meio do segundo e um
/// terceiro que fecha o capítulo; 1: curto; 2: um emoji antes do alvo,
/// para o contexto não partir o par substituto.
String _body(int spine) => switch (spine) {
  0 =>
    '<p>$_first</p>'
        '<p>Épsilon <img src="nada.png"/>zeta eta.</p>'
        '<aside style="display: none">oculto aqui</aside>'
        '<p>Teta iota capa lambda sigma tau.</p>',
  1 => '<p>Um dois três.</p>',
  _ => '<p>😀${'a' * 31}ALVO fim.</p>',
};

late EpubBook _book;

/// O href do item [spine] do spine do último livro aberto.
String _href(int spine) => _book.spine.items[spine].item.path;

Future<ControllerHarness> _open({int chapters = 3}) async {
  final EpubBook book = await readerBook(
    chapters: chapters,
    body: chapters == 3 ? _body : null,
  );
  _book = book;
  final h = ControllerHarness();
  addTearDown(h.close);
  await h.openReady(book);
  return h;
}

Future<ReadingText> _text(ControllerHarness h, int spine) async =>
    (await h.engine.readings!.get(spine)).text;

/// A posição do começo de [needle] no capítulo.
DocumentPosition _at(ReadingText t, String needle) {
  final i = t.text.indexOf(needle);
  expect(i, isNot(-1), reason: needle);
  return t.positionAt(i);
}

/// A posição logo depois de [needle] no capítulo.
DocumentPosition _after(ReadingText t, String needle) {
  final i = t.text.indexOf(needle);
  expect(i, isNot(-1), reason: needle);
  return t.endPositionAt(i + needle.length);
}

/// [anchor] casado de volta no texto do capítulo dele com `matchQuotes`:
/// a conferência das posições salvas tem de dar `exact` nas mesmas
/// posições.
Future<void> _roundTrip(ControllerHarness h, TextAnchor anchor) async {
  final t = await _text(h, anchor.spineIndex!);
  final m = matchQuotes(
    t,
    (folded) => normalizeForQuote(
      t.text,
      kFoldTable,
      foldCase: folded,
      foldDiacritics: folded,
    ),
    [QuoteQuery(anchor.quote, start: anchor.start, end: anchor.end)],
    table: kFoldTable,
  ).single;
  expect(m, isNotNull);
  expect(m!.exact, isTrue, reason: '$anchor');
  expect(m.start, anchor.start);
  expect(m.end, anchor.end);
}

/// O leitor aberto e depois falho (`ReaderFailed`), como no teste do
/// `reportInteraction`.
Future<ControllerHarness> _failed() async {
  final h = await _open();
  h.inners.single.crashForTest();
  await h.settle();
  h.inners.single.crashForTest();
  await h.settle();
  await h.drain();
  expect(h.state.status, isA<ReaderFailed>());
  return h;
}

void main() {
  group('anchorBetween', () {
    test('anchorBetween.quote.exact == textBetween', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'beta');
      final end = _after(t, 'zeta');
      final anchor = await h.controller.anchorBetween(start, end);
      expect(anchor.quote.exact, await h.controller.textBetween(start, end));
      expect(anchor.quote.exact, startsWith('beta gama'));
      expect(anchor.quote.exact, endsWith('contexto.\nÉpsilon zeta'));
      expect(anchor.start, start);
      expect(anchor.end, end);
      // Pontas em qualquer ordem.
      final reversed = await h.controller.anchorBetween(end, start);
      expect(reversed, anchor);
    });

    test('contexto de 32 sem atravessar o capítulo', () async {
      final h = await _open();
      final t1 = await _text(h, 1);
      // No início do capítulo: prefixo vazio; o sufixo para no fim dele.
      final first = await h.controller.anchorBetween(
        _at(t1, 'Um'),
        _after(t1, 'Um'),
      );
      expect(first.quote.exact, 'Um');
      expect(first.quote.prefix, '');
      expect(first.quote.suffix, ' dois três.');

      // 32 unidades antes, sem o U+FFFC da imagem; o fim do capítulo corta
      // o sufixo.
      final t0 = await _text(h, 0);
      final zeta = await h.controller.anchorBetween(
        _at(t0, 'zeta'),
        _after(t0, 'zeta'),
      );
      expect(zeta.quote.prefix, hasLength(32));
      expect(zeta.quote.prefix, endsWith('contexto.\nÉpsilon '));
      expect(zeta.quote.prefix, isNot(contains('\uFFFC')));
      expect(zeta.quote.suffix, hasLength(32));
      expect(zeta.quote.suffix, startsWith(' eta.\nTeta'));
      final tau = await h.controller.anchorBetween(
        _at(t0, 'tau'),
        _after(t0, 'tau'),
      );
      expect(tau.quote.suffix, '.');

      // O emoji (par substituto) na borda da janela fica de fora inteiro.
      final t2 = await _text(h, 2);
      final alvo = await h.controller.anchorBetween(
        _at(t2, 'ALVO'),
        _after(t2, 'ALVO'),
      );
      expect(alvo.quote.prefix, 'a' * 31);
    });

    test('progression e href preenchidos', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'zeta');
      final anchor = await h.controller.anchorBetween(start, _after(t, 'zeta'));
      final href = _href(0);
      expect(anchor.spineIndex, 0);
      expect(anchor.href, href);
      expect(anchor.start!.href, href);
      expect(anchor.end!.href, href);
      expect(anchor.progression, t.offsetOf(start) / t.text.length);
      expect(anchor.progression, greaterThan(0));
    });

    test('fim em outro capítulo é cortado no capítulo do início', () async {
      final h = await _open();
      final t0 = await _text(h, 0);
      final t1 = await _text(h, 1);
      final start = _at(t0, 'Teta');
      final end = _at(t1, 'dois');
      final anchor = await h.controller.anchorBetween(start, end);
      expect(anchor.quote.exact, 'Teta iota capa lambda sigma tau.');
      expect(anchor.start, start);
      expect(anchor.end, t0.end);
      expect(anchor.end!.href, anchor.href);
      // Invertidas: o início é a menor, e o fim é cortado no capítulo dela.
      expect(await h.controller.anchorBetween(end, start), anchor);
      await h.drain();
      // O corte é esperado: sem aviso.
      expect(h.diagnostics(DiagnosticCodes.readingPositionOutOfText), isEmpty);
    });

    test('intervalo vazio lança ArgumentError', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final p = _at(t, 'beta');
      await expectLater(
        h.controller.anchorBetween(p, p),
        throwsA(isA<ArgumentError>()),
      );
      // Só a imagem (U+FFFC) e o espaço antes dela: sem texto.
      final img = t.text.indexOf('\uFFFC');
      await expectLater(
        h.controller.anchorBetween(
          t.positionAt(img - 1),
          t.endPositionAt(img + 1),
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => h.controller.anchorBetween(
          const DocumentPosition(9, 0, 0),
          const DocumentPosition(9, 1, 0),
        ),
        throwsArgumentError,
      );
    });

    test('ida e volta: anchorBetween casa exact com matchQuotes nas mesmas '
        'posições', () async {
      final h = await _open();
      final t0 = await _text(h, 0);
      final t1 = await _text(h, 1);
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      var aside = -1;
      for (var n = 0; n < tree.nodeCount; n++) {
        if (tree.kindOf(n) == NodeKind.text &&
            tree.textOf(n).startsWith('oculto')) {
          aside = n;
        }
      }
      expect(aside, isNot(-1));
      final cases = <String, (DocumentPosition, DocumentPosition)>{
        'simples': (_at(t0, 'beta'), _after(t0, 'delta')),
        'fim cortado no capítulo (D2)': (_at(t0, 'Teta'), _at(t1, 'dois')),
        'início oculto': (DocumentPosition(0, aside, 2), _after(t0, 'lambda')),
        'sobre a imagem em linha': (_at(t0, 'Épsilon'), _after(t0, 'zeta')),
        'fim logo depois de quebra de bloco': (
          _at(t0, 'contexto'),
          _at(t0, 'Épsilon'),
        ),
      };
      for (final MapEntry(key: name, value: (a, b)) in cases.entries) {
        final anchor = await h.controller.anchorBetween(a, b);
        expect(anchor.quote.exact, isNotEmpty, reason: name);
        await _roundTrip(h, anchor);
      }
    });

    test(
      'leitor falho: falha com o erro do ReaderFailed, como o search',
      () async {
        final h = await _failed();
        final error = (h.state.status as ReaderFailed).error;
        await expectLater(
          h.controller.anchorBetween(
            const DocumentPosition(0, 0, 0),
            const DocumentPosition(0, 9, 0),
          ),
          throwsA(same(error)),
        );
      },
    );

    test('livro fechado no meio → BookClosedException', () async {
      final h = await _open(chapters: 12);
      // O livro inteiro foi paginado; o raiz guarda só os últimos.
      expect(h.engine.readings!.peek(3), isNull);
      final pending = h.controller.anchorBetween(
        const DocumentPosition(3, 0, 0),
        const DocumentPosition(3, 9, 0),
      );
      h.controller.dispose();
      await expectLater(pending, throwsA(isA<BookClosedException>()));
      await expectLater(
        h.controller.anchorBetween(
          const DocumentPosition(0, 0, 0),
          const DocumentPosition(0, 1, 0),
        ),
        throwsA(isA<BookClosedException>()),
      );
    });
  });

  group('positionAfter', () {
    test('dentro do capítulo, textBetween(start, positionAfter(start, n))'
        '.length == n', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'Alfa');
      for (var n = 1; n <= 20; n++) {
        final end = await h.controller.positionAfter(start, n);
        expect(
          (await h.controller.textBetween(start, end)).length,
          n,
          reason: '$n',
        );
        expect(end.href, _href(0));
      }
      expect(await h.controller.positionAfter(start, 4), _after(t, 'Alfa'));
    });

    test('atravessa parágrafos', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'contexto');
      const passage = 'contexto.\nÉps';
      final end = await h.controller.positionAfter(start, passage.length);
      expect(end, _after(t, passage));
      expect(await h.controller.textBetween(start, end), passage);
    });

    test('atravessa capítulos, fronteira vale 0', () async {
      final h = await _open();
      final t0 = await _text(h, 0);
      final t1 = await _text(h, 1);
      final start = _at(t0, 'sigma tau.');
      final end = await h.controller.positionAfter(
        start,
        'sigma tau.'.length + 'Um'.length,
      );
      expect(end, _after(t1, 'Um'));
      expect(end.href, _href(1));
      // Exatamente no fim do capítulo: o fim dele, sem entrar no seguinte.
      final edge = await h.controller.positionAfter(start, 'sigma tau.'.length);
      expect(edge.spineIndex, 0);
      expect(await h.controller.textBetween(start, edge), 'sigma tau.');
    });

    test('para no fim do livro', () async {
      final h = await _open();
      final t0 = await _text(h, 0);
      final t2 = await _text(h, 2);
      final end = await h.controller.positionAfter(_at(t0, 'Alfa'), 100000);
      expect(end, t2.end);
      expect(end.href, _href(2));
    });

    test('imagem (U+FFFC) não conta', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'Épsilon');
      const visible = 'Épsilon zeta';
      final end = await h.controller.positionAfter(start, visible.length);
      expect(end, _after(t, 'zeta'));
      expect(await h.controller.textBetween(start, end), visible);
    });

    test('fim logo depois de quebra de bloco cai no início do bloco '
        'seguinte', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'contexto');
      // 'contexto.\n': o `\n` entre blocos conta, e o fim vai para o
      // começo do bloco seguinte; o textBetween não leva o `\n` (n − 1).
      final end = await h.controller.positionAfter(start, 'contexto.\n'.length);
      expect(end, _at(t, 'Épsilon'));
      expect(await h.controller.textBetween(start, end), 'contexto.');
    });

    test('length negativo lança', () async {
      final h = await _open();
      final t = await _text(h, 0);
      final start = _at(t, 'beta');
      expect(() => h.controller.positionAfter(start, -1), throwsArgumentError);
      // 0: o próprio ponto visível (num nó oculto, o seguinte).
      expect(await h.controller.positionAfter(start, 0), start);
      final hidden = t.text.indexOf('Teta');
      final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
      var aside = -1;
      for (var n = 0; n < tree.nodeCount; n++) {
        if (tree.kindOf(n) == NodeKind.text &&
            tree.textOf(n).startsWith('oculto')) {
          aside = n;
        }
      }
      expect(aside, isNot(-1));
      expect(
        await h.controller.positionAfter(DocumentPosition(0, aside, 2), 0),
        t.positionAt(hidden),
      );
    });

    test(
      'nunca termina no meio de um caractere: par substituto inteiro',
      () async {
        final h = await _open();
        final t2 = await _text(h, 2);
        final start = _at(t2, '😀');
        final end = await h.controller.positionAfter(start, 1);
        expect(end, _after(t2, '😀'));
        expect(await h.controller.textBetween(start, end), '😀');
        // A unidade baixa conta: 2 também fecha o emoji, 3 pega um `a`.
        expect(await h.controller.positionAfter(start, 2), end);
        expect(
          await h.controller.textBetween(
            start,
            await h.controller.positionAfter(start, 3),
          ),
          '😀a',
        );
      },
    );

    test(
      'leitor falho: falha com o erro do ReaderFailed, como o search',
      () async {
        final h = await _failed();
        final error = (h.state.status as ReaderFailed).error;
        await expectLater(
          h.controller.positionAfter(const DocumentPosition(0, 0, 0), 3),
          throwsA(same(error)),
        );
      },
    );

    test('livro fechado durante a chamada → BookClosedException', () async {
      final h = await _open(chapters: 12);
      expect(h.engine.readings!.peek(3), isNull);
      final pending = h.controller.positionAfter(
        const DocumentPosition(3, 0, 0),
        5,
      );
      h.controller.dispose();
      await expectLater(pending, throwsA(isA<BookClosedException>()));
    });

    test('livro fechado → BookClosedException', () async {
      final h = await _open();
      h.controller.dispose();
      await expectLater(
        h.controller.positionAfter(const DocumentPosition(0, 0, 0), 3),
        throwsA(isA<BookClosedException>()),
      );
    });
  });
}
