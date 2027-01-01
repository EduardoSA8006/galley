// Âncoras de texto no controller (issue #18, Tasks 6 e 7): `anchorBetween`
// (citação com contexto, corte no capítulo do início), `positionAfter`
// (contagem sem U+FFFC, fronteira de capítulo valendo 0) e a re-ancoragem
// por etapas (`resolveAnchor`/`resolveAnchors`).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/core/text/windows_1252.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/windows_1252_encode.dart';
import '../../../support/worker_faults.dart';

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
  expect(
    await crashUntilFailed(h.inners.single, h.settle),
    kSessionDeathBudget + 1,
  );
  await h.drain();
  expect(h.state.status, isA<ReaderFailed>());
  return h;
}

void main() {
  _resolverTests();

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

// ------------------------------------------------- re-ancoragem (Task 7)

const String _unique = 'O trecho único que vamos ancorar aqui mesmo.';
const String _moon = 'lua cheia brilha sobre o rio';
const String _song = 'Uma canção suave ecoa pela incrível sala.';

/// Parágrafo [i] do capítulo 1, com exatamente 150 unidades.
String _para150(int i) {
  final s = StringBuffer('Parágrafo $i do capítulo um,');
  for (var w = 0; s.length < 160; w++) {
    s.write(' termo${i}x$w');
  }
  return '${s.toString().substring(0, 149)}.';
}

/// O livro de 6 capítulos. [edition] 1: o original; 2: um parágrafo
/// inserido no começo do capítulo 2; 3: o parágrafo de [_unique] oculto
/// (`display: none`) no lugar de antes, e uma cópia visível depois dele.
///
/// Os capítulos de [unreadable] passam do teto de tamanho do livro: o texto
/// continua no arquivo, mas não abre.
Future<EpubBook> _sixBook({int edition = 1, Set<int> unreadable = const {}}) =>
    readerBook(
      chapters: 6,
      limits: unreadable.isEmpty
          ? const ZipLimits()
          : const ZipLimits(maxContentDocumentSize: 8 << 10),
      body: (spine) =>
          _sixBody(spine, edition) +
          (unreadable.contains(spine) ? '<p>${wordsForLines(320)}</p>' : ''),
    );

String _sixBody(int spine, int edition) => switch (spine) {
  0 =>
    '<p>No telhado mora um gato preto e calmo.</p>'
        '<p>Zero termina aqui.</p>',
  1 => [for (var i = 0; i < 5; i++) '<p>${_para150(i)}</p>'].join(),
  2 => switch (edition) {
    2 =>
      '<p>Parágrafo novo inserido na segunda edição.</p>'
          '<p>Abertura do capítulo dois.</p><p>$_unique</p>'
          '<p>A $_moon.</p>',
    3 =>
      '<p>Abertura do capítulo dois.</p>'
          '<p style="display: none">$_unique</p><p>$_unique</p>'
          '<p>A $_moon.</p>',
    _ =>
      '<p>Abertura do capítulo dois.</p><p>$_unique</p>'
          '<p>A $_moon.</p>',
  },
  3 => '<p>Pelo quintal passeia outro gato curioso.</p>',
  4 => '<p>$_song</p>',
  _ => '<p>Também aqui: a $_moon.</p><p>Fim do livro.</p>',
};

Future<ControllerHarness> _openSix({
  int edition = 1,
  Set<int> unreadable = const {},
}) async {
  final book = await _sixBook(edition: edition, unreadable: unreadable);
  _book = book;
  final h = ControllerHarness();
  addTearDown(h.close);
  await h.openReady(book);
  await h.drain();
  return h;
}

/// A âncora de [needle] no capítulo [spine], feita pelo controller.
Future<TextAnchor> _anchorOf(
  ControllerHarness h,
  int spine,
  String needle,
) async {
  final t = await _text(h, spine);
  return h.controller.anchorBetween(_at(t, needle), _after(t, needle));
}

/// Todos os resultados de [stream] (com fatias até ele fechar).
Future<List<AnchorResolution>> _collect(
  ControllerHarness h,
  Stream<AnchorResolution> stream,
) async {
  final out = <AnchorResolution>[];
  Object? error;
  var done = false;
  stream.listen(
    out.add,
    onError: (Object e) => error = e,
    onDone: () => done = true,
  );
  await h.until(() => done);
  if (error != null) throw error!;
  return out;
}

Future<AnchorResolution> _resolve(ControllerHarness h, TextAnchor a) async =>
    (await _collect(h, h.controller.resolveAnchors([a]))).single;

void _resolverTests() {
  group('resolveAnchors', () {
    test('mesma edição → exact', () async {
      final h = await _openSix();
      final anchor = await _anchorOf(h, 2, _unique);
      final r = await _resolve(h, anchor);
      expect(r.status, AnchorStatus.exact);
      expect(r.anchor, anchor);
      expect(r.start, anchor.start);
      expect(r.end, anchor.end);
      expect(r.start!.href, _href(2));
      expect(r.end!.href, _href(2));
      // Só a etapa A, só o capítulo da dica.
      expect(h.source.matchQuotesCalls, hasLength(1));
      expect(h.source.matchQuotesCalls.single.keys, [2]);
      // resolveAnchor é o primeiro (e único) do fluxo.
      var single = false;
      final f = h.controller
          .resolveAnchor(anchor)
          .whenComplete(() => single = true);
      await h.until(() => single);
      expect(await f, r);
    });

    test(
      'parágrafo inserido antes → relocated com as posições certas',
      () async {
        final h1 = await _openSix();
        final anchor = await _anchorOf(h1, 2, _unique);
        final h2 = await _openSix(edition: 2);
        final r = await _resolve(h2, anchor);
        expect(r.status, AnchorStatus.relocated);
        expect(r.start, isNot(anchor.start));
        expect(r.start!.href, _href(2));
        expect(r.end!.href, _href(2));
        expect(
          await h2.controller.textBetween(r.start!, r.end!),
          anchor.quote.exact,
        );
      },
    );

    test('{spineIndex ± 1, trecho} → relocated (etapa B)', () async {
      final h = await _openSix();
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote('canção suave'), spineIndex: 3),
      );
      expect(r.status, AnchorStatus.relocated);
      expect(r.start!.spineIndex, 4);
      expect(r.start!.href, _href(4));
      expect(await h.controller.textBetween(r.start!, r.end!), 'canção suave');
      final calls = h.source.matchQuotesCalls;
      expect(calls, hasLength(2));
      expect(calls[0].keys, [3]);
      expect(calls[1].keys.toSet(), {1, 2, 4, 5});
    });

    test('trecho inexistente → notFound depois das três etapas', () async {
      final h = await _openSix();
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(
          TextQuote('frase que não existe em lugar nenhum'),
          spineIndex: 2,
        ),
      );
      expect(r.status, AnchorStatus.notFound);
      expect(r.start, isNull);
      expect(r.end, isNull);
      final calls = h.source.matchQuotesCalls;
      expect(
        [for (final c in calls) c.keys.toSet()],
        [
          {2},
          {0, 1, 3, 4},
          {5},
        ],
      );
    });

    test('critério de aceite: fromQuote único → relocated', () async {
      final h = await _openSix();
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote(_unique), spineIndex: 2),
      );
      expect(r.status, AnchorStatus.relocated);
      expect(r.start!.spineIndex, 2);
      expect(await h.controller.textBetween(r.start!, r.end!), _unique);
    });

    test('critério de aceite: repetido sem contexto → ambiguous, o mais '
        'perto da dica', () async {
      final h = await _openSix();
      // `gato` nos capítulos 0 e 3; a dica 2 fica mais perto do 3.
      final near = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote('gato'), spineIndex: 2),
      );
      expect(near.status, AnchorStatus.ambiguous);
      expect(near.start!.spineIndex, 3);
      expect(near.start!.href, _href(3));
      // Sem dica: ambiguous, o primeiro do livro.
      final none = await _resolve(h, TextAnchor.fromQuote(TextQuote('gato')));
      expect(none.status, AnchorStatus.ambiguous);
      expect(none.start!.spineIndex, 0);
    });

    test('com dica, a primeira etapa com candidato decide (F13): único no '
        'capítulo da dica → relocated, mesmo repetido em outro', () async {
      final h = await _openSix();
      final hinted = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote(_moon), spineIndex: 2),
      );
      expect(hinted.status, AnchorStatus.relocated);
      expect(hinted.start!.spineIndex, 2);
      // Sem dica, as duas ocorrências contam.
      final none = await _resolve(h, TextAnchor.fromQuote(TextQuote(_moon)));
      expect(none.status, AnchorStatus.ambiguous);
    });

    test('a dica pelo href vem antes do spineIndex', () async {
      final h = await _openSix();
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote(_unique), href: _href(2), spineIndex: 5),
      );
      expect(r.status, AnchorStatus.relocated);
      expect(h.source.matchQuotesCalls.single.keys, [2]);
    });

    test('arquivo repetido no spine: a dica é o item da âncora', () async {
      const item = 'media-type="application/xhtml+xml"';
      final book = await EpubBook.fromBytes(
        buildEpub({
          readerChapterPath(0): readerChapter('<p>$_unique</p>'),
          readerChapterPath(1): readerChapter('<p>Outro capítulo.</p>'),
          'OEBPS/content.opf': opf3(
            manifest:
                '<item id="c0" href="ch0.xhtml" $item/>'
                '<item id="c1" href="ch1.xhtml" $item/>',
            spine: [
              for (final i in [0, 1, 1, 1, 0]) '<itemref idref="c$i"/>',
            ].join(),
          ),
        }),
      );
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(book);
      for (final spine in [0, 4]) {
        final saved = await _anchorOf(h, spine, _unique);
        final r = await _resolve(h, saved);
        expect(r.status, AnchorStatus.exact, reason: 'item $spine');
        expect(r.start, saved.start);
        expect(r.end, saved.end);
        // Sem posições, só com as dicas.
        final quote = await _resolve(
          h,
          TextAnchor.fromQuote(
            saved.quote,
            href: saved.href,
            spineIndex: spine,
          ),
        );
        expect(quote.start!.spineIndex, spine);
      }
      // O índice de outro arquivo, ou nenhum: a primeira vez do `href`.
      for (final spine in [1, null]) {
        final r = await _resolve(
          h,
          TextAnchor.fromQuote(
            TextQuote(_unique),
            href: readerChapterPath(0),
            spineIndex: spine,
          ),
        );
        expect(r.start!.spineIndex, 0, reason: 'índice $spine');
      }
      // `href` que não é do livro: vale o índice.
      final renamed = await _resolve(
        h,
        TextAnchor.fromQuote(
          TextQuote(_unique),
          href: 'OEBPS/renomeado.xhtml',
          spineIndex: 4,
        ),
      );
      expect(renamed.start!.spineIndex, 4);
    });

    test('critério de aceite: prefixo de 160 + positionAfter(start, 400) '
        'atravessa parágrafos', () async {
      final h = await _openSix();
      final texto = (await _text(h, 1)).text;
      expect(texto.indexOf('\n'), 150);
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(TextQuote(texto.substring(0, 160)), spineIndex: 1),
      );
      expect(r.start, isNotNull);
      expect(r.status, AnchorStatus.relocated);
      final end = await h.controller.positionAfter(r.start!, 400);
      final passage = await h.controller.textBetween(r.start!, end);
      expect(passage, hasLength(400));
      expect(passage, contains('\n'));
      final anchor = await h.controller.anchorBetween(r.start!, end);
      expect(anchor.quote.exact, hasLength(400));
    });

    test('tolerância: brancos, NFD, U+00AD, caixa e acentos', () async {
      final h = await _openSix();
      final saved = await _anchorOf(h, 4, 'canção suave ecoa pela incrível');
      // (citação, status com as posições salvas, status sem posições)
      const exact = AnchorStatus.exact;
      const relocated = AnchorStatus.relocated;
      final cases = <String, (String, AnchorStatus, AnchorStatus)>{
        'brancos a mais': (
          ' canção   suave \n\t ecoa pela  incrível ',
          exact,
          relocated,
        ),
        'NFD × NFC': ('canção suave ecoa pela incrível', exact, relocated),
        'U+00AD': ('can­ção suave ecoa pela in­crível', exact, relocated),
        'caixa e acentos (dobrado)': (
          'CANCAO SUAVE ECOA PELA INCRIVEL',
          relocated,
          relocated,
        ),
      };
      for (final MapEntry(key: name, value: (quote, withPositions, bare))
          in cases.entries) {
        final positioned = TextAnchor(
          start: saved.start!,
          end: saved.end!,
          quote: TextQuote(quote),
        );
        final r1 = await _resolve(h, positioned);
        expect(r1.status, withPositions, reason: name);
        expect(r1.start, saved.start, reason: name);
        expect(r1.end, saved.end, reason: name);
        final r2 = await _resolve(
          h,
          TextAnchor.fromQuote(TextQuote(quote), spineIndex: 4),
        );
        expect(r2.status, bare, reason: name);
        expect(r2.start, saved.start, reason: name);
        expect(r2.end, saved.end, reason: name);
      }
    });

    test('âncora salva com aspas curvas volta à ocorrência dela, mesmo '
        'depois de a busca achar todas', () async {
      const variants = ['"sim"', '\u00ABsim\u00BB', '\u201Csim\u201D'];
      _book = await readerBook(
        chapters: 1,
        body: (_) => [for (final v in variants) '<p>x $v y</p>'].join(),
      );
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(_book);
      // A busca guarda o texto normalizado dela no cache do capítulo.
      final search = h.controller.search('"sim"');
      expect((await search.done).total, 3);
      final t = await _text(h, 0);
      for (final v in variants) {
        // Como o app a guarda, com a grafia de uma versão anterior.
        final saved = TextAnchor.fromJson(
          jsonDecode(
            jsonEncode(
              TextAnchor(
                start: _at(t, v),
                end: _after(t, v),
                quote: TextQuote(v, prefix: 'x ', suffix: ' y'),
              ).toJson(),
            ),
          ),
        );
        final byPosition = await _resolve(h, saved);
        expect(byPosition.status, AnchorStatus.exact);
        expect((byPosition.start, byPosition.end), (saved.start, saved.end));
        final byQuote = await _resolve(h, TextAnchor.fromQuote(saved.quote));
        expect(byQuote.status, AnchorStatus.relocated);
        expect((byQuote.start, byQuote.end), (saved.start, saved.end));
      }
    });

    group('âncora salva até a 0.2.3 (controles U+0080–U+009F)', () {
      // O capítulo 0 repete a frase com outro contexto: só o prefixo e o
      // sufixo dizem qual é.
      const phrase = '“Olá…” — disse o Šimon, ‘já’ por 3 €';
      const inside = 'antes • $phrase… depois™';
      String chapter(String label, String body) =>
          readerChapter(body)
              .replaceFirst('encoding="UTF-8"', 'encoding="$label"');

      for (final label in ['iso-8859-1', 'windows-1252']) {
        test('capítulo $label: exact pelas posições, relocated pela '
            'citação', () async {
          _book = await readerBook(
            chapters: 2,
            extra: {
              readerChapterPath(0): encodeWindows1252(
                chapter(
                  label,
                  '<p>Começo – um.</p><p>outro ‹ $phrase › lugar</p>'
                  '<p>$inside</p>',
                ),
              ),
            },
          );
          final h = ControllerHarness();
          addTearDown(h.close);
          await h.openReady(_book);
          final t = await _text(h, 0);
          final at = t.text.lastIndexOf(phrase);
          final now = await h.controller.anchorBetween(
            t.positionAt(at),
            t.endPositionAt(at + phrase.length),
          );
          expect(now.quote.exact, phrase);

          // A mesma âncora como a 0.2.3 a gravou, lida do JSON do app.
          final json = now.toJson()
            ..['quote'] = {
              'exact': asReadUntil023(now.quote.exact),
              'prefix': asReadUntil023(now.quote.prefix),
              'suffix': asReadUntil023(now.quote.suffix),
            };
          final old = TextAnchor.fromJson(jsonDecode(jsonEncode(json)));
          expect(old.quote.exact, startsWith('\u0093Olá\u0085\u0094 \u0097'));
          expect(old.quote.exact, hasLength(phrase.length));

          for (final (anchor, status) in [
            (old, AnchorStatus.exact),
            (TextAnchor.fromQuote(old.quote), AnchorStatus.relocated),
            (
              TextAnchor.fromQuote(old.quote, spineIndex: 1),
              AnchorStatus.relocated,
            ),
            // As âncoras novas não mudam.
            (now, AnchorStatus.exact),
            (TextAnchor.fromQuote(now.quote), AnchorStatus.relocated),
          ]) {
            final r = await _resolve(h, anchor);
            expect(r.status, status, reason: '$anchor');
            expect((r.start, r.end), (now.start, now.end));
          }
        });
      }
    });

    test('capítulo us-ascii com bytes UTF-8: a âncora da 0.2.3 resolve; a '
        'da 0.2.4, com o texto trocado, só se a citação for ASCII', () async {
      const phrase = '“Olá” — disse';
      final chapter = readerChapter('<p>É aqui: $phrase o Simon calmo.</p>')
          .replaceFirst('encoding="UTF-8"', 'encoding="us-ascii"');
      _book = await readerBook(
        chapters: 1,
        extra: {readerChapterPath(0): utf8.encode(chapter)},
      );
      final h = ControllerHarness();
      addTearDown(h.close);
      await h.openReady(_book);
      final t = await _text(h, 0);
      expect(t.text.trim(), 'É aqui: $phrase o Simon calmo.');

      // Até a 0.2.3 o texto era o de agora.
      final old = await _anchorOf(h, 0, phrase);
      expect((await _resolve(h, old)).status, AnchorStatus.exact);
      final bare = await _resolve(h, TextAnchor.fromQuote(old.quote));
      expect(bare.status, AnchorStatus.relocated);
      expect((bare.start, bare.end), (old.start, old.end));

      // Como a 0.2.4 o lia: um caractere por byte.
      String mojibake(String s) =>
          decodeWindows1252(Uint8List.fromList(utf8.encode(s)));
      final swapped = mojibake(t.text);
      TextAnchor from024(String quote) {
        final at = swapped.indexOf(quote);
        expect(at, isNot(-1));
        final node = t.positionAt(t.text.indexOf('aqui'));
        final shift = at - t.text.indexOf('aqui') + node.offset;
        return TextAnchor(
          start: DocumentPosition(0, node.node, shift),
          end: DocumentPosition(0, node.node, shift + quote.length),
          quote: TextQuote(quote),
        );
      }

      final plain = await _resolve(h, from024('Simon'));
      expect(plain.status, AnchorStatus.relocated);
      expect(plain.start, _at(t, 'Simon'));
      final lost = await _resolve(h, from024(mojibake(phrase)));
      expect(lost.status, AnchorStatus.notFound);
    });

    test('Review Focus 1: href renomeado e spineIndex 99 → livro todo, '
        'relocated', () async {
      final h = await _openSix();
      final r = await _resolve(
        h,
        TextAnchor.fromQuote(
          TextQuote(_unique),
          href: 'OEBPS/renomeado.xhtml',
          spineIndex: 99,
        ),
      );
      expect(r.status, AnchorStatus.relocated);
      expect(r.start!.spineIndex, 2);
      expect(r.start!.href, _href(2));
      // Só a etapa C, com os 6 capítulos.
      expect(h.source.matchQuotesCalls.single.keys.toSet(), {0, 1, 2, 3, 4, 5});
    });

    test('Review Focus 5: nó salvo oculto na edição nova → relocated, sem '
        'reading.positionOutOfText', () async {
      final h1 = await _openSix();
      final anchor = await _anchorOf(h1, 2, _unique);
      final h3 = await _openSix(edition: 3);
      final r = await _resolve(h3, anchor);
      await h3.drain();
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, isNot(anchor.start));
      expect(await h3.controller.textBetween(r.start!, r.end!), _unique);
      expect(h3.diagnostics(DiagnosticCodes.readingPositionOutOfText), isEmpty);
    });

    test('lote: 500 âncoras sobre 6 capítulos → no máximo 6 QuoteRequest por '
        'etapa, cada âncora uma vez', () async {
      final h = await _openSix();
      final anchors = [
        for (var i = 0; i < 500; i++)
          switch (i % 4) {
            0 => TextAnchor.fromQuote(TextQuote(_unique), spineIndex: 2),
            1 => TextAnchor.fromQuote(TextQuote('canção suave'), spineIndex: 3),
            2 => TextAnchor.fromQuote(TextQuote('gato')),
            _ => TextAnchor.fromQuote(
              TextQuote('inexistente $i'),
              spineIndex: i % 6,
            ),
          },
      ];
      final results = await _collect(h, h.controller.resolveAnchors(anchors));
      expect(results, hasLength(500));
      final seen = Set<TextAnchor>.identity();
      for (final r in results) {
        expect(seen.add(r.anchor), isTrue);
      }
      expect(seen.containsAll(anchors), isTrue);
      final calls = h.source.matchQuotesCalls;
      expect(calls.length, lessThanOrEqualTo(3));
      for (final c in calls) {
        expect(c.length, lessThanOrEqualTo(6));
      }
      for (final r in results) {
        final i = anchors.indexWhere((a) => identical(a, r.anchor));
        expect(r.status, switch (i % 4) {
          0 || 1 => AnchorStatus.relocated,
          2 => AnchorStatus.ambiguous,
          _ => AnchorStatus.notFound,
        }, reason: '$i');
        expect(r.skippedChapters, isEmpty, reason: '$i');
      }
    });

    test('capítulo ilegível: notFound e relocated com ele na lista; de '
        'novo, sem pedido dele ao worker (#40)', () async {
      final healthy = await _openSix();
      final lost = await _anchorOf(healthy, 2, _unique);
      final moved = await _anchorOf(healthy, 2, _moon);
      final exact = await _anchorOf(healthy, 4, _song);
      final h = await _openSix(unreadable: {2});
      for (var round = 0; round < 2; round++) {
        final sent = <int>[];
        h.inners.last.onSendForTest = (request) {
          if (request is QuoteRequest) sent.add(request.spine);
        };
        final results = await _collect(
          h,
          h.controller.resolveAnchors([lost, moved, exact]),
        );
        final by = {for (final r in results) r.anchor: r};
        expect(by[lost]!.status, AnchorStatus.notFound);
        expect(by[lost]!.skippedChapters, [2]);
        // A cópia do capítulo 5: o lugar sai, com o aviso.
        expect(by[moved]!.status, AnchorStatus.relocated);
        expect(by[moved]!.start!.spineIndex, 5);
        expect(by[moved]!.start!.href, _href(5));
        expect(by[moved]!.skippedChapters, [2]);
        expect(by[exact]!.status, AnchorStatus.exact);
        expect(by[exact]!.skippedChapters, isEmpty);
        if (round == 1) expect(sent, isNot(contains(2)));
        expect(sent, contains(4));
      }
    });

    test('cancelar a assinatura tira os pedidos da fila', () async {
      final h = await _openSix();
      expect(h.inners.last.queuedRequests, 0);
      final sub = h.controller
          .resolveAnchors([TextAnchor.fromQuote(TextQuote('gato'))])
          .listen((_) => fail('nada sai depois do cancelamento'));
      // A etapa C (6 capítulos) foi à fila na assinatura.
      expect(h.source.matchQuotesActive, 1);
      expect(h.inners.last.queuedRequests, greaterThan(0));
      await sub.cancel();
      expect(h.source.matchQuotesActive, 0);
      expect(h.source.matchQuotesCancelled, 1);
      expect(h.inners.last.queuedRequests, 0);
      await h.drain();
      expect(h.source.matchQuotesCalls, hasLength(1));
    });

    test('Review Focus 3: dispose no meio de 200 âncoras → '
        'BookClosedException e fecha, fila sem QuoteRequest', () async {
      final h = await _openSix();
      final probe = h.source;
      final inner = h.inners.last;
      // Metade sai na etapa A; a outra metade segue para a B.
      final anchors = [
        for (var i = 0; i < 200; i++)
          i.isEven
              ? TextAnchor.fromQuote(TextQuote(_unique), spineIndex: 2)
              : TextAnchor.fromQuote(
                  TextQuote('inexistente $i'),
                  spineIndex: i % 6,
                ),
      ];
      final errors = <Object>[];
      var done = false;
      final results = <AnchorResolution>[];
      var queuedAtDispose = -1;
      h.controller
          .resolveAnchors(anchors)
          .listen(
            (r) {
              // No primeiro resultado da etapa A, a B já está na fila.
              if (results.isEmpty) {
                expect(probe.matchQuotesCalls, hasLength(2));
                expect(probe.matchQuotesActive, 1);
                queuedAtDispose = inner.queuedRequests;
                h.controller.dispose();
              }
              results.add(r);
            },
            onError: errors.add,
            onDone: () => done = true,
          );
      await h.until(() => done);
      expect(queuedAtDispose, greaterThan(0));
      expect(errors, hasLength(1));
      expect(errors.single, isA<BookClosedException>());
      // Os da etapa A, emitidos antes do fechamento, chegam; nada mais.
      expect(results, hasLength(100));
      expect(results.every((r) => r.status == AnchorStatus.relocated), isTrue);
      expect(inner.queuedRequests, 0);
      expect(probe.matchQuotesActive, 0);
      await h.settle();
      expect(probe.matchQuotesCalls, hasLength(2));
    });

    test('livro trocado no meio → BookClosedException e fecha', () async {
      final h = await _openSix();
      final probe = h.source;
      final inner = h.inners.last;
      final other = await _sixBook(edition: 2);
      final errors = <Object>[];
      var done = false;
      final results = <AnchorResolution>[];
      h.controller
          .resolveAnchors([
            for (var i = 0; i < 50; i++)
              TextAnchor.fromQuote(TextQuote('inexistente $i')),
          ])
          .listen(results.add, onError: errors.add, onDone: () => done = true);
      // A etapa C está na fila quando o livro troca.
      expect(probe.matchQuotesActive, 1);
      expect(inner.queuedRequests, greaterThan(0));
      final opening = h.controller.open(other);
      await h.until(() => done);
      expect(errors.single, isA<BookClosedException>());
      expect(results, isEmpty);
      expect(probe.matchQuotesActive, 0);
      await h.untilReady();
      await opening;
    });

    test('queda fatal do worker com a etapa C na fila → '
        'WorkerFailedException fatal e fecha', () async {
      final h = await _openSix();
      final inner = h.inners.single;
      // As quedas ociosas gastam o orçamento da sessão sem derrubar o
      // leitor; a próxima sem culpado, armada abaixo, é fatal.
      await spendBlamelessBudget(inner, h.drain);
      expect(h.state.status, isA<ReaderReady>());
      final stream = h.controller.resolveAnchors([
        for (var i = 0; i < 50; i++)
          TextAnchor.fromQuote(TextQuote('inexistente $i')),
      ]);
      final expectation = expectLater(
        stream,
        emitsInOrder([
          emitsError(
            isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
          ),
          emitsDone,
        ]),
      );
      // A etapa C (6 capítulos) foi à fila na assinatura: o primeiro pedido
      // derruba o worker com o resto ainda na fila.
      expect(h.source.matchQuotesCalls.single.keys, hasLength(6));
      expect(inner.queuedRequests, greaterThan(0));
      // Um restyle (sem capítulo, à frente da etapa C) cai ao chegar.
      crashBlamelessNext(inner);
      await h.drain();
      await expectation;
      expect(h.state.status, isA<ReaderFailed>());
      expect(h.source.matchQuotesActive, 0);
      expect(inner.queuedRequests, 0);
    });

    test('sem livro, descartado ou falho → erro no fluxo', () async {
      final fresh = ControllerHarness();
      addTearDown(fresh.close);
      final a = TextAnchor.fromQuote(TextQuote('gato'));
      await expectLater(
        fresh.controller.resolveAnchors([a]),
        emitsError(isA<BookClosedException>()),
      );
      await expectLater(
        fresh.controller.resolveAnchor(a),
        throwsA(isA<BookClosedException>()),
      );
      final failed = await _failed();
      final error = (failed.state.status as ReaderFailed).error;
      await expectLater(
        failed.controller.resolveAnchors([a]),
        emitsError(same(error)),
      );
      final h = await _openSix();
      h.controller.dispose();
      await expectLater(
        h.controller.resolveAnchor(a),
        throwsA(isA<BookClosedException>()),
      );
    });

    test('lista vazia → fecha sem nada', () async {
      final h = await _openSix();
      expect(await _collect(h, h.controller.resolveAnchors(const [])), isEmpty);
      expect(h.source.matchQuotesCalls, isEmpty);
    });
  });
}
