import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/text/windows_1252.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/sentence.dart'
    show searchSkipRanges;
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';
import '../../../support/windows_1252_encode.dart';

/// Capítulo (spine 0) montado do corpo [body], com a folha padrão.
({DocumentTree tree, ReadingText text}) _rt(String body) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return (
    tree: matched.tree,
    text: buildReadingText(0, matched.tree, styled, links),
  );
}

/// O primeiro nó de texto que contém [part].
int _textNode(DocumentTree tree, String part) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).contains(part)) {
      return n;
    }
  }
  throw StateError('sem texto "$part"');
}

NormalizedText _norm(
  ReadingText t, {
  bool foldCase = true,
  bool foldDiacritics = true,
}) => normalizeForSearch(
  t.text,
  kFoldTable,
  foldCase: foldCase,
  foldDiacritics: foldDiacritics,
  isBlockBreak: t.isBlockBreak,
);

/// Busca [query] no capítulo [body] com a dobra pedida.
List<ChapterMatch> _search(
  String body,
  String query, {
  bool foldCase = true,
  bool foldDiacritics = true,
  int limit = 100,
}) {
  final t = _rt(body).text;
  return searchChapter(
    t,
    _norm(t, foldCase: foldCase, foldDiacritics: foldDiacritics),
    normalizeQuery(
      query,
      kFoldTable,
      foldCase: foldCase,
      foldDiacritics: foldDiacritics,
    ),
    limit: limit,
  ).matches;
}

/// `[início, fim)` dos deslocamentos de cada resultado (mesmo nó).
List<(int, int)> _offsets(List<ChapterMatch> ms) => [
  for (final m in ms) (m.start.offset, m.end.offset),
];

/// [s] com as unidades fora do ASCII como `U+XXXX`, para o nome do teste.
String _escaped(String s) => [
  for (final c in s.codeUnits)
    c < 0x7F
        ? String.fromCharCode(c)
        : '<U+${c.toRadixString(16).toUpperCase().padLeft(4, '0')}>',
].join();

void main() {
  group('modo citação', () {
    NormalizedText quoteNorm(
      ReadingText t, {
      bool foldCase = true,
      bool foldDiacritics = true,
    }) => normalizeForQuote(
      t.text,
      kFoldTable,
      foldCase: foldCase,
      foldDiacritics: foldDiacritics,
    );

    String q(String s, {bool foldCase = true, bool foldDiacritics = true}) =>
        normalizeQuote(
          s,
          kFoldTable,
          foldCase: foldCase,
          foldDiacritics: foldDiacritics,
        );

    test('casa através de parágrafos', () {
      final t = _rt('<p>fim do um.</p><p>Começo do dois</p>').text;
      final n = quoteNorm(t);
      final query = q('um.\nComeço');
      expect(query, 'um. comeco');
      final at = n.text.indexOf(query);
      expect(at, greaterThanOrEqualTo(0));
      final start = n.originalStart(at);
      final end = n.originalEnd(at + query.length);
      expect(t.text.substring(start, end), 'um.\nComeço');
      // Contraprova: o modo de busca separa os blocos com U+0000.
      expect(_norm(t).text.contains(query), isFalse);
    });

    test('imagem em linha some', () {
      String of(String body) => quoteNorm(_rt(body).text).text.trim();
      expect(of('<p>a<img src="x.png" alt=""/>b</p>'), 'ab');
      expect(of('<p>a <img src="x.png" alt=""/> b</p>'), 'a b');
      expect(of('<p>x</p><img src="x.png" alt=""/><p>y</p>'), 'x y');
      // O intervalo original de um casamento através da imagem a inclui.
      const raw = 'a\uFFFCb';
      final n = normalizeForQuote(
        raw,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'ab');
      expect(n.originalStart(0), 0);
      final end = n.originalEnd(2);
      expect(end, 3);
      expect(raw.substring(n.originalStart(0), end), 'a\uFFFCb');
    });

    test('NFD no texto × NFC na citação: casa com e sem dobra', () {
      const nfdText = 'cafe\u0301 quente';
      const nfcQuery = 'caf\u00E9';
      final folded = normalizeForQuote(
        nfdText,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      final foldedQuery = q(nfcQuery);
      expect(foldedQuery, 'cafe');
      final at = folded.text.indexOf(foldedQuery);
      expect(at, 0);
      expect(
        nfdText.substring(
          folded.originalStart(at),
          folded.originalEnd(at + foldedQuery.length),
        ),
        'cafe\u0301',
      );
      final raw = normalizeForQuote(
        nfdText,
        kFoldTable,
        foldCase: false,
        foldDiacritics: false,
      );
      // Sem dobra a tabela ainda decompõe `é` em `e` + U+0301 nos dois lados,
      // então NFD × NFC casa também (comportamento atual, desejável).
      final rawQuery = q(nfcQuery, foldCase: false, foldDiacritics: false);
      expect(rawQuery, 'cafe\u0301');
      expect(raw.text.indexOf(rawQuery), 0);
    });

    test('mapa com expansão, marca e hífen finais e par substituto', () {
      // ß → ss; 😀 é par substituto; U+0301 (marca) e U+00AD no fim do trecho.
      const text = 'A\u00DF\u{1F600}e\u0301\u00AD!';
      final n = normalizeForQuote(
        text,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'ass\u{1F600}e!');
      const query = 'ss\u{1F600}e';
      final at = n.text.indexOf(query);
      expect(at, 1);
      expect(n.originalStart(at), 1);
      final end = n.originalEnd(at + query.length);
      expect(end, 7);
      expect(text.substring(1, end), '\u00DF\u{1F600}e\u0301\u00AD');
      // Fim no meio da expansão cobre o ß inteiro.
      expect(n.originalEnd(2), 2);
      // Início no segundo `s` da expansão volta ao ß.
      expect(n.originalStart(2), 1);
    });

    test('U+00AD e controles na citação', () {
      for (final fold in [false, true]) {
        expect(
          q('in\u00ADcrível\u0007', foldDiacritics: fold),
          q('incrível', foldDiacritics: fold),
        );
      }
      expect(q('in\u00ADcrível\u0007'), 'incrivel');
    });

    test('U+00AD e controle no capítulo casam a citação limpa', () {
      final t = _rt('<p>in\u00ADcrível\u0081 sim</p>').text;
      final n = quoteNorm(t);
      expect(n.text.contains(q('incrível sim')), isTrue);
      expect(n.toOriginal.last, t.text.length);
    });

    test('U+0080–U+009F valem o caractere windows-1252 nos dois lados, 1 '
        'para 1; os cinco sem caractere são descartados', () {
      const undefined = [0x81, 0x8D, 0x8F, 0x90, 0x9D];
      for (var u = 0x80; u <= 0x9F; u++) {
        final control = String.fromCharCode(u);
        final char = decodeWindows1252(Uint8List.fromList([u]));
        for (final (foldCase, foldDiacritics) in [
          (false, false),
          (true, false),
          (false, true),
          (true, true),
        ]) {
          NormalizedText of(String s) => normalizeForQuote(
            s,
            kFoldTable,
            foldCase: foldCase,
            foldDiacritics: foldDiacritics,
          );
          String query(String s) =>
              q(s, foldCase: foldCase, foldDiacritics: foldDiacritics);
          final why = 'U+${u.toRadixString(16)} $foldCase/$foldDiacritics';
          for (final around in ['a|b', 'a |b', 'a| b', 'a \n| b', '|']) {
            final old = around.replaceFirst('|', control);
            final now = around.replaceFirst('|', char);
            expect(of(old).text, of(now).text, reason: why);
            expect(of(old).toOriginal, of(now).toOriginal, reason: why);
            expect(query(old), query(now), reason: why);
          }
          expect(
            query('a${control}b') == 'ab',
            undefined.contains(u),
            reason: why,
          );
        }
      }
    });

    test('a busca não os trata assim', () {
      expect(_search('<p>a\u0093b</p>', '“b'), isEmpty);
      expect(_search('<p>a “b</p>', '\u0093b'), hasLength(1)); // só o `b`
      expect(_norm(_rt('<p>a\u0085b</p>').text).text.trim(), 'a b');
    });

    test('o texto do capítulo tem as mesmas posições com os controles', () {
      const body = '<p> “Olá…” \n… — <i>Š’</i> € </p><p>… fim…</p><p>…</p>';
      final now = _rt(body).text;
      final old = _rt(asReadUntil023(body)).text;
      expect(old.text, asReadUntil023(now.text));
      for (var i = 0; i <= now.text.length; i++) {
        expect(old.positionAt(i), now.positionAt(i));
      }
    });

    test('mapa continua não decrescente nos descartados', () {
      const raw = 'a\u00AD\u0007 \n \uFFFCb';
      final n = normalizeForQuote(
        raw,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      for (var i = 1; i < n.toOriginal.length; i++) {
        expect(n.toOriginal[i], greaterThanOrEqualTo(n.toOriginal[i - 1]));
      }
      expect(n.text, 'a b');
      expect(n.toOriginal.last, raw.length);
      expect(raw.substring(n.originalStart(2)), 'b');
      expect(raw.substring(n.originalStart(0), n.originalEnd(3)), raw);
    });

    test('brancos colapsam', () {
      expect(q('a \n\t b'), 'a b');
      expect(q('  a b  '), 'a b');
    });

    test('kana NFD × NFC: limite da tabela de dobra', () {
      // A tabela não decompõe が nem remove U+3099: NFD e NFC do kana só
      // casam se a citação vier na mesma forma do texto, com ou sem dobra.
      final t = _rt('<p>\u304B\u3099</p>').text; // か + dakuten (NFD)
      for (final fold in [false, true]) {
        final n = quoteNorm(t, foldDiacritics: fold);
        expect(n.text.contains(q('\u304C', foldDiacritics: fold)), isFalse);
        expect(
          n.text.contains(q('\u304B\u3099', foldDiacritics: fold)),
          isTrue,
        );
      }
    });

    test('vizinhos: busca mantém U+0000 no bloco e U+FFFC', () {
      final t = _rt('<p>um.</p><p>Começo</p>').text;
      expect(_norm(t).text, contains('\u0000'));
      final img = _rt('<p>a<img src="x.png" alt=""/>b</p>').text;
      expect(_norm(img).text, contains('\uFFFC'));
      expect(_search('<p>um.</p><p>Começo</p>', 'um. Começo'), isEmpty);
    });
  });

  group('mapa', () {
    test('straße expande e o mapa repete a origem do ß', () {
      final n = normalizeForSearch(
        'straße',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'strasse');
      expect(n.toOriginal, [0, 1, 2, 3, 4, 4, 5, 6]);
    });

    test('brancos colapsam em um espaço e acentos caem', () {
      final n = normalizeForSearch(
        'Ação  e',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'acao e');
      expect(n.toOriginal.length, n.text.length + 1);
      expect(n.toOriginal.last, 'Ação  e'.length);
    });

    test('fronteira de bloco vira U+0000 com os brancos em volta', () {
      final n = normalizeForSearch(
        'um \n dois \ttres',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
        isBlockBreak: (i) => i == 3,
      );
      expect(n.text, 'um\u0000dois tres');
    });

    test('U+FFFC fica e par substituto passa inteiro', () {
      final n = normalizeForSearch(
        'a￼😀B',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'a￼😀b');
      expect(n.toOriginal, [0, 1, 2, 3, 4, 5]);
    });

    test('originalEnd cobre a expansão e as marcas removidas depois', () {
      // a, c, U+0327, a, U+0303, o (NFD) → acao.
      final n = normalizeForSearch(
        'ac\u0327a\u0303o',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(n.text, 'acao');
      expect(n.toOriginal, [0, 1, 3, 5, 6]);
      expect(n.originalStart(2), 3);
      expect(n.originalEnd(3), 5);
      expect(n.originalEnd(4), 6);
      final s = normalizeForSearch(
        'straße',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(s.originalEnd(5), 5);
      expect(s.originalEnd(6), 5);
      expect(s.originalEnd(7), 6);
      expect(s.retainedBytes, greaterThan(0));
    });

    test('й NFC e NFD normalizam igual e não viram и', () {
      for (final diacritics in [true, false]) {
        for (final caseFold in [true, false]) {
          String norm(String s) => normalizeForSearch(
            s,
            kFoldTable,
            foldCase: caseFold,
            foldDiacritics: diacritics,
          ).text;
          expect(norm('йод'), norm('и\u0306од'));
          expect(norm('ЙОД'), norm('И\u0306ОД'));
          expect(norm('йод'), isNot(norm('иод')));
        }
      }
      final nfd = normalizeForSearch(
        'и\u0306од',
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      expect(nfd.text, 'йод');
      expect(nfd.originalEnd(1), 2);
      expect(_search('<p>и\u0306од</p>', 'иод'), isEmpty);
      expect(_search('<p>и\u0306од</p>', 'йод'), hasLength(1));
      expect(_offsets(_search('<p>и\u0306од</p>', 'й')), [(0, 2)]);
      expect(_search('<p>йод</p>', 'и\u0306од'), hasLength(1));
    });
  });

  group('tamanho que muda', () {
    test('s em straße', () {
      expect(_offsets(_search('<p>straße</p>', 's')), [(0, 1), (4, 5)]);
    });

    test('fi em ﬁm', () {
      expect(_offsets(_search('<p>ﬁm</p>', 'fi')), [(0, 1)]);
    });

    test('acao em NFD ação', () {
      expect(_offsets(_search('<p>ac\u0327a\u0303o</p>', 'acao')), [(0, 6)]);
    });

    test('istanbul em İstanbul', () {
      expect(_offsets(_search('<p>İstanbul</p>', 'istanbul')), [(0, 8)]);
    });

    test('grego, cirílico, árabe e hebraico', () {
      expect(_search('<p>ΆΝΘΡΩΠΟΣ</p>', 'ανθρωπος'), hasLength(1));
      expect(_search('<p>ёлка</p>', 'елка'), hasLength(1));
      expect(_search('<p>йод</p>', 'иод'), isEmpty);
      expect(_search('<p>كِتَاب</p>', 'كتاب'), hasLength(1));
      expect(_search('<p>שָׁלוֹם</p>', 'שלום'), hasLength(1));
    });
  });

  group('opções', () {
    test('matchCase', () {
      final ms = _search('<p>Casa casa</p>', 'casa', foldCase: false);
      expect(_offsets(ms), [(5, 9)]);
    });

    test('matchDiacritics', () {
      final ms = _search('<p>ação acao</p>', 'acao', foldDiacritics: false);
      expect(_offsets(ms), [(5, 9)]);
    });

    test('matchDiacritics com NFD no livro e NFC na consulta', () {
      final ms = _search(
        '<p>ac\u0327a\u0303o</p>',
        'ação',
        foldDiacritics: false,
      );
      expect(_offsets(ms), [(0, 6)]);
    });
  });

  group('acento na última letra com matchDiacritics', () {
    test('termo sem acento não casa com o acentuado (NFC e NFD)', () {
      for (final livro in ['você', 'voc\u0065\u0302']) {
        expect(
          _search('<p>$livro</p>', 'voce', foldDiacritics: false),
          isEmpty,
          reason: livro,
        );
        expect(
          _search('<p>$livro</p>', 'você', foldDiacritics: false),
          hasLength(1),
          reason: livro,
        );
        expect(_search('<p>$livro</p>', 'voce'), hasLength(1), reason: livro);
      }
      expect(_search('<p>vê</p>', 've', foldDiacritics: false), isEmpty);
      expect(_search('<p>é</p>', 'e', foldDiacritics: false), isEmpty);
      expect(_search('<p>й</p>', 'и', foldDiacritics: false), isEmpty);
      expect(
        _offsets(_search('<p>você voce</p>', 'voce', foldDiacritics: false)),
        [(5, 9)],
      );
    });

    test('toda marca que a tabela remove é marca combinante', () {
      final faltam = <String>[];
      for (final range in [(0, 0x2000), (0xFB00, 0xFB50)]) {
        for (var u = range.$1; u < range.$2; u++) {
          final r = kFoldTable.foldUnit(
            u,
            foldCase: true,
            foldDiacritics: true,
          );
          if (r == '' && !isCombiningMark(u)) {
            faltam.add(u.toRadixString(16));
          }
        }
      }
      expect(faltam, isEmpty);
      expect(isCombiningMark(0x3099), isTrue);
      expect(isCombiningMark(0x61), isFalse);
    });
  });

  group('através do invisível', () {
    test('termo através de <i> e <b>', () {
      final r = _rt('<p>O <i>rio</i> foi <b>des</b>viado</p>');
      final ms = searchChapter(
        r.text,
        _norm(r.text),
        'rio foi desviado',
        limit: 10,
      ).matches;
      expect(ms, hasLength(1));
      expect(ms.single.start, DocumentPosition(0, _textNode(r.tree, 'rio'), 0));
      expect(ms.single.end, DocumentPosition(0, _textNode(r.tree, 'viado'), 5));
    });

    test('<br> casa, fronteira de bloco não', () {
      expect(_search('<p>um<br/>dois</p>', 'um dois'), hasLength(1));
      expect(_search('<p>um</p><p>dois</p>', 'um dois'), isEmpty);
      expect(_search('<p>um<br/></p><p>dois</p>', 'um dois'), isEmpty);
    });

    test('U+00AD do livro', () {
      final r = _rt('<p>extra\u00adordinário</p>');
      final ms = searchChapter(
        r.text,
        _norm(r.text),
        'extraordinario',
        limit: 10,
      ).matches;
      final node = _textNode(r.tree, 'extra');
      expect(ms, hasLength(1));
      expect(ms.single.start, DocumentPosition(0, node, 0));
      expect(ms.single.end, DocumentPosition(0, node, 15));
    });

    test('espaços da fonte e pre', () {
      expect(_search('<p>casa\n   azul</p>', 'casa azul'), hasLength(1));
      expect(_search('<pre>casa\nazul</pre>', 'casa azul'), hasLength(1));
    });
  });

  group('aspas, apóstrofo e invisíveis de largura zero', () {
    for (final (book, query) in [
      ('don\u2019t', "don't"),
      ("don't", 'don\u2019t'),
      ('don\u02BCt', "don't"),
      ('\u201Csim\u201D', '"sim"'),
      ('"sim"', '\u201Csim\u201D'),
      ('\u201Esim\u201C', '"sim"'),
      ('\u00ABsim\u00BB', '"sim"'),
      ('\u2018sim\u2019', "'sim'"),
      ('pala\u2060vra', 'palavra'),
      ('pala\u200Bvra', 'palavra'),
      ('palavra', 'pala\u200Bvra'),
    ]) {
      final name = '${_escaped(query)} acha ${_escaped(book)}';
      test(name, () {
        for (final (foldCase, foldDiacritics) in [
          (true, true),
          (false, false),
        ]) {
          final body = '<p>antes $book depois</p>';
          // Controle positivo: a mesma grafia já casa.
          expect(
            _search(
              body,
              'depois',
              foldCase: foldCase,
              foldDiacritics: foldDiacritics,
            ),
            hasLength(1),
          );
          final r = _search(
            body,
            query,
            foldCase: foldCase,
            foldDiacritics: foldDiacritics,
          );
          expect(r, hasLength(1), reason: 'caixa/acentos: $foldCase');
          expect(
            r.single.excerpt.substring(r.single.matchStart, r.single.matchEnd),
            book,
          );
        }
      });
    }

    /// O trecho do texto original coberto por cada resultado, pelos
    /// deslocamentos do documento (um nó de texto só).
    List<String> covered(
      String book,
      String query, {
      bool foldCase = true,
      bool foldDiacritics = true,
    }) => [
      for (final (a, b) in _offsets(
        _search(
          '<p>$book</p>',
          query,
          foldCase: foldCase,
          foldDiacritics: foldDiacritics,
        ),
      ))
        book.substring(a, b),
    ];

    test('todas as formas de aspa e de apóstrofo se equivalem', () {
      const single = "'\u2018\u2019\u201A\u201B\u02BC\u2039\u203A";
      const double = '"\u201C\u201D\u201E\u201F\u00AB\u00BB';
      for (final fold in [true, false]) {
        for (final (same, other) in [(single, double), (double, single)]) {
          for (final b in same.split('')) {
            for (final q in same.split('')) {
              expect(
                covered(
                  'x a${b}b y',
                  'a${q}b',
                  foldCase: fold,
                  foldDiacritics: fold,
                ),
                ['a${b}b'],
                reason: '${_escaped(q)} em ${_escaped(b)}',
              );
            }
            // Simples e dupla continuam distintas.
            for (final q in other.split('')) {
              expect(covered('x a${b}b y', 'a${q}b'), isEmpty);
            }
          }
        }
      }
    });

    test('ŉ (dobra em U+02BC + n) casa com qualquer apóstrofo', () {
      for (final q in ['\u0149', '\u02BCn', "'n", '\u2019n']) {
        expect(covered('x \u0149 y', q), ['\u0149'], reason: _escaped(q));
      }
    });

    test('invisível no meio, no início e no fim: o intervalo é o do '
        'original e não cobre os das pontas', () {
      for (final z in ['\u200B', '\u2060', '\uFEFF']) {
        for (final fold in [true, false]) {
          List<String> of(String book, String query) =>
              covered(book, query, foldCase: fold, foldDiacritics: fold);
          expect(of('um pala${z}vra dois', 'palavra'), ['pala${z}vra']);
          expect(of('um $z${z}palavra$z$z dois', 'palavra'), ['palavra']);
          // Nas pontas do capítulo.
          expect(of('${z}palavra$z', 'palavra'), ['palavra']);
          expect(of('$z\u201Csim\u201D$z', '"sim"'), ['\u201Csim\u201D']);
          // E nas pontas da consulta.
          expect(of('um palavra dois', '${z}palavra$z'), ['palavra']);
        }
        final r = _search('<p>${z}a pala${z}vra$z b</p>', 'palavra').single;
        expect((r.start.offset, r.end.offset), (3, 11));
        expect(r.excerpt.substring(r.matchStart, r.matchEnd), 'pala${z}vra');
      }
    });

    test('marca combinante removida no fim continua no intervalo', () {
      expect(covered('um cafe\u0301\u200B dois', 'cafe'), ['cafe\u0301']);
    });

    test('invisível entre brancos não duplica o espaço', () {
      for (final book in [
        'um \u200B dois',
        'um\u200B dois',
        'um \u200Bdois',
        'um \u200B \uFEFF\u2060 dois',
      ]) {
        expect(covered(book, 'um dois'), [book], reason: _escaped(book));
      }
      expect(covered('um dois', 'um \u200B dois'), ['um dois']);
    });

    test('invisível junto à quebra de bloco: não casa através dela', () {
      for (final body in [
        '<p>um \u200B</p><p>dois</p>',
        '<p>um</p><p>\u200B dois</p>',
        '<p>um</p><p>\u200B</p><p>dois</p>',
      ]) {
        final t = _rt(body).text;
        expect(_norm(t).text, 'um\u0000dois', reason: _escaped(body));
        expect(_search(body, 'um dois'), isEmpty);
        expect(_search(body, 'dois'), hasLength(1));
      }
    });

    test('consulta só de invisíveis é vazia e não acha nada', () {
      for (final q in [
        '\u200B',
        '\u2060',
        '\uFEFF',
        '\u200B\u2060\uFEFF',
        ' \u200B ',
      ]) {
        for (final fold in [true, false]) {
          expect(
            normalizeQuery(q, kFoldTable, foldCase: fold, foldDiacritics: fold),
            '',
          );
          expect(
            covered('um \u200B dois', q, foldCase: fold, foldDiacritics: fold),
            isEmpty,
          );
        }
      }
    });

    test('U+200C e U+200D continuam distinguindo', () {
      // Persa: "می‌خواهم" (com ZWNJ) não é "میخواهم".
      const withZwnj = '\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645';
      const without = '\u0645\u06CC\u062E\u0648\u0627\u0647\u0645';
      expect(covered(withZwnj, without), isEmpty);
      expect(covered(without, withZwnj), isEmpty);
      expect(covered(withZwnj, withZwnj), [withZwnj]);
      expect(covered('a\u200Db', 'ab'), isEmpty);
    });

    test('「」 e 『』 não casam com aspas comuns', () {
      for (final fold in [true, false]) {
        List<String> of(String book, String query) =>
            covered(book, query, foldCase: fold, foldDiacritics: fold);
        for (final (open, close) in [('「', '」'), ('『', '』')]) {
          final cjk = '$openはい$close';
          for (final q in ['"はい"', "'はい'", '\u201Cはい\u201D']) {
            expect(of(cjk, q), isEmpty, reason: '$q em $cjk');
            expect(of(q, cjk), isEmpty, reason: '$cjk em $q');
          }
          expect(of(cjk, cjk), [cjk]);
        }
      }
    });

    test('invisível entre a letra e a marca combinante', () {
      for (final z in ['\u200B', '\u2060', '\uFEFF']) {
        final book = 'x voce$z\u0302 y';
        final whole = 'voce$z\u0302';
        // Acentos considerados: a marca ainda é da última letra.
        expect(covered(book, 'voce', foldDiacritics: false), isEmpty);
        expect(covered(book, 'voc\u00EA', foldDiacritics: false), [whole]);
        // Acentos ignorados: as duas grafias acham, com a marca.
        expect(covered(book, 'voce'), [whole]);
        expect(covered(book, 'voc\u00EA'), [whole]);
      }
    });

    test('o modo citação não dobra aspas nem descarta invisíveis', () {
      const raw =
          '\u201Cdon\u2019t\u201D \u00ABa\u00BB \u2039b\u203A c\u02BCd '
          'e\u200Bf g\u2060h i\uFEFFj';
      for (final fold in [true, false]) {
        final n = normalizeForQuote(
          raw,
          kFoldTable,
          foldCase: fold,
          foldDiacritics: fold,
        );
        expect(n.text, raw);
        expect(n.toOriginal, [for (var i = 0; i <= raw.length; i++) i]);
        expect(
          normalizeQuote(raw, kFoldTable, foldCase: fold, foldDiacritics: fold),
          raw,
        );
      }
    });
  });

  test('CJK por substring', () {
    expect(_offsets(_search('<p>今日は晴れ</p>', '晴れ')), [(3, 5)]);
  });

  group('teto', () {
    test('para no limite e avisa que há mais', () {
      final t = _rt('<p>a a a a a</p>').text;
      final n = _norm(t);
      final r3 = searchChapter(t, n, 'a', limit: 3, token: 7);
      expect(r3.matches, hasLength(3));
      expect(r3.more, isTrue);
      expect(r3.spine, 0);
      expect(r3.token, 7);
      final r5 = searchChapter(t, n, 'a', limit: 5);
      expect(r5.matches, hasLength(5));
      expect(r5.more, isFalse);
    });
  });

  group('trecho', () {
    test('latino: reticências, termo marcado, palavras inteiras', () {
      final before = List.filled(19, 'palavra').join(' ');
      final text = '$before Ação ${List.filled(20, 'palavra').join(' ')}';
      final start = before.length + 1;
      expect(start, greaterThan(140));
      final r = buildExcerpt(text, start, start + 4);
      expect(r.excerpt, startsWith('…'));
      expect(r.excerpt, endsWith('…'));
      expect(r.excerpt.substring(r.matchStart, r.matchEnd), 'Ação');
      expect(r.excerpt.length, lessThanOrEqualTo(40 + 4 + 80 + 2));
      final body = r.excerpt.substring(1, r.excerpt.length - 1);
      for (final w in body.split(' ')) {
        expect(['palavra', 'Ação'], contains(w));
      }
    });

    test('CJK sem branco tem contexto', () {
      final text = '${'晴' * 150}今日${'晴' * 148}';
      final r = buildExcerpt(text, 150, 152);
      expect(r.excerpt.length, greaterThanOrEqualTo(100));
      expect(r.excerpt.substring(r.matchStart, r.matchEnd), '今日');
      expect(r.excerpt, startsWith('…'));
      expect(r.excerpt, endsWith('…'));
    });

    test('CJK não passa de um terminador nem corta par substituto', () {
      final text = '${'晴' * 60}。${'雨' * 30}今日${'雨' * 30}！${'晴' * 60}';
      final s = 61 + 30;
      final r = buildExcerpt(text, s, s + 2);
      expect(r.excerpt, '…${'雨' * 30}今日${'雨' * 30}！…');
      final emoji = '😀' * 40 + 'x';
      final e = buildExcerpt(emoji, 80, 81, before: 5, after: 0);
      expect(e.excerpt, '…😀😀x');
      final e2 = buildExcerpt(emoji, 0, 2, before: 0, after: 3);
      expect(e2.excerpt, '😀😀…');
    });

    test('\\n e U+FFFC viram espaço; sem corte, sem reticências', () {
      final r = buildExcerpt('a\nb￼c', 2, 3);
      expect(r.excerpt, 'a b c');
      expect((r.matchStart, r.matchEnd), (2, 3));
    });

    test('searchChapter preenche o trecho', () {
      final m = _search('<p>Uma casa azul</p>', 'casa').single;
      expect(m.excerpt, 'Uma casa azul');
      expect(m.excerpt.substring(m.matchStart, m.matchEnd), 'casa');
    });
  });

  group('consulta', () {
    test('normalizeQuery dobra, colapsa e apara', () {
      expect(
        normalizeQuery(
          '  Ação\t ',
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
        ),
        'acao',
      );
      expect(
        normalizeQuery(
          '\u0301',
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
        ),
        '',
      );
      expect(
        normalizeQuery(
          'a\u0000\u0007b  c',
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
        ),
        'ab c',
      );
    });

    test('consulta vazia não casa', () {
      final t = _rt('<p>abc</p>').text;
      expect(searchChapter(t, _norm(t), '', limit: 10).matches, isEmpty);
    });
  });

  test('ChapterMatch tem igualdade por valor', () {
    const p = DocumentPosition(0, 1, 2);
    const q = DocumentPosition(0, 1, 3);
    expect(
      const ChapterMatch(
        start: p,
        end: q,
        excerpt: 'x',
        matchStart: 0,
        matchEnd: 1,
      ),
      const ChapterMatch(
        start: p,
        end: q,
        excerpt: 'x',
        matchStart: 0,
        matchEnd: 1,
      ),
    );
  });

  group('vista filtrada: sem ruby (rt) e sem chamada de nota', () {
    /// Busca com as faixas de ruby e de chamada puladas, como no leitor.
    ({DocumentTree tree, List<ChapterMatch> ms}) filtered(
      String body,
      String query,
    ) {
      final r = _rt(body);
      final t = r.text;
      final n = normalizeForSearch(
        t.text,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
        isBlockBreak: t.isBlockBreak,
        skip: searchSkipRanges(t),
      );
      final q = normalizeQuery(
        query,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
      );
      return (tree: r.tree, ms: searchChapter(t, n, q, limit: 10).matches);
    }

    test('"漢字が" acha a palavra com ruby; o fim sai depois de が', () {
      final r = filtered('<p><ruby>漢字<rt>かんじ</rt></ruby>が好き</p>', '漢字が');
      expect(r.ms, hasLength(1));
      expect(
        r.ms.single.start,
        DocumentPosition(0, _textNode(r.tree, '漢字'), 0),
      );
      expect(r.ms.single.end, DocumentPosition(0, _textNode(r.tree, 'が好'), 1));
    });

    test('a base sozinha: o fim não engole o rt seguinte', () {
      final r = filtered('<p><ruby>漢字<rt>かんじ</rt></ruby>が</p>', '漢字');
      expect(
        r.ms.single.start,
        DocumentPosition(0, _textNode(r.tree, '漢字'), 0),
      );
      expect(r.ms.single.end, DocumentPosition(0, _textNode(r.tree, '漢字'), 2));
    });

    test('a anotação do ruby não é achada', () {
      expect(filtered('<p><ruby>漢字<rt>かんじ</rt></ruby></p>', 'かんじ').ms, isEmpty);
    });

    const call =
        '<p>Era o fim da frase<a epub:type="noteref" href="#n1">1</a>. '
        'E depois.</p>'
        '<aside epub:type="footnote" id="n1"><p>A nota.</p></aside>';

    test('"fim da frase." acha a frase com a chamada antes do ponto', () {
      final r = filtered(call, 'fim da frase.');
      expect(r.ms, hasLength(1));
      final node = _textNode(r.tree, 'Era o fim');
      expect(r.ms.single.start, DocumentPosition(0, node, 6));
      expect(r.ms.single.end, DocumentPosition(0, _textNode(r.tree, '. E'), 1));
    });

    test('palavra colada à chamada: o fim fica antes do número', () {
      final r = filtered(call, 'frase');
      final node = _textNode(r.tree, 'Era o fim');
      expect(r.ms.single.start, DocumentPosition(0, node, 13));
      expect(r.ms.single.end, DocumentPosition(0, node, 18));
    });

    test('chamada entre espaços: o espaço duplo não separa as palavras', () {
      final r = filtered(
        '<p>antes <a epub:type="noteref" href="#n1">[1]</a> depois</p>'
            '<aside epub:type="footnote" id="n1"><p>N.</p></aside>',
        'antes depois',
      );
      expect(r.ms, hasLength(1));
    });

    test('consulta que começa no branco antes da chamada não a cobre', () {
      final r = filtered(
        '<p>antes <a epub:type="noteref" href="#n1">1</a> depois</p>'
            '<aside epub:type="footnote" id="n1"><p>N.</p></aside>',
        ' depois',
      );
      // `normalizeQuery` apara as pontas: o termo é "depois".
      final node = _textNode(r.tree, ' depois');
      expect(r.ms.single.start, DocumentPosition(0, node, 1));
      // Direto no normalizado, com o branco na frente.
      final t = _rt(
        '<p>antes <a epub:type="noteref" href="#n1">1</a> depois</p>'
        '<aside epub:type="footnote" id="n1"><p>N.</p></aside>',
      ).text;
      final n = normalizeForSearch(
        t.text,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
        isBlockBreak: t.isBlockBreak,
        skip: searchSkipRanges(t),
      );
      final at = n.text.indexOf(' depois');
      expect(
        t.text.substring(n.originalStart(at), n.originalEnd(at + 7)),
        ' depois',
      );
      // Branco antes de texto comum não muda.
      final a = n.text.indexOf(' 1');
      expect(a, -1);
      final b = n.text.indexOf('antes');
      expect(n.originalStart(b), 0);
    });

    test('invisível e aspa curva junto da chamada pulada', () {
      const aside = '<aside epub:type="footnote" id="n1"><p>N.</p></aside>';
      const note = '<a epub:type="noteref" href="#n1">1</a>';
      for (final z in ['\u200B', '\u2060', '\uFEFF']) {
        // `frase<z>¹.`
        var r = filtered('<p>frase$z$note.</p>$aside', 'frase');
        final word = _textNode(r.tree, 'frase');
        expect(r.ms.single.start, DocumentPosition(0, word, 0));
        expect(r.ms.single.end, DocumentPosition(0, word, 5));
        r = filtered('<p>frase$z$note.</p>$aside', 'frase.');
        expect(r.ms.single.start, DocumentPosition(0, word, 0));
        expect(r.ms.single.end, DocumentPosition(0, _textNode(r.tree, '.'), 1));

        // `antes ¹<z> depois`: um espaço só dos dois lados da chamada.
        final body = '<p>antes $note$z depois</p>$aside';
        r = filtered(body, 'antes depois');
        final before = _textNode(r.tree, 'antes');
        final after = _textNode(r.tree, 'depois');
        expect(r.ms.single.start, DocumentPosition(0, before, 0));
        expect(r.ms.single.end, DocumentPosition(0, after, 8));
        r = filtered(body, 'antes');
        expect(r.ms.single.end, DocumentPosition(0, before, 5));
        r = filtered(body, 'depois');
        expect(r.ms.single.start, DocumentPosition(0, after, 2));
        expect(r.ms.single.end, DocumentPosition(0, after, 8));
      }

      // `“frase”¹.`
      const quoted = '<p>\u201Cfrase\u201D$note.</p>$aside';
      var r = filtered(quoted, '"frase"');
      final node = _textNode(r.tree, 'frase');
      expect(r.ms.single.start, DocumentPosition(0, node, 0));
      expect(r.ms.single.end, DocumentPosition(0, node, 7));
      r = filtered(quoted, '"frase".');
      expect(r.ms.single.end, DocumentPosition(0, _textNode(r.tree, '.'), 1));
    });

    test('invisível junto da anotação de ruby pulada', () {
      for (final z in ['\u200B', '\u2060', '\uFEFF']) {
        final body = '<p><ruby>漢$z<rt>かん</rt></ruby>が好き</p>';
        var r = filtered(body, '漢');
        final base = _textNode(r.tree, '漢');
        expect(r.ms.single.start, DocumentPosition(0, base, 0));
        expect(r.ms.single.end, DocumentPosition(0, base, 1));
        r = filtered(body, '漢が');
        expect(r.ms.single.start, DocumentPosition(0, base, 0));
        expect(
          r.ms.single.end,
          DocumentPosition(0, _textNode(r.tree, 'が好'), 1),
        );
        expect(filtered(body, 'かん').ms, isEmpty);
      }
    });

    test('chamada no começo do parágrafo e no fim do capítulo', () {
      const body =
          '<p><a epub:type="noteref" href="#n1">1</a>Texto inicial</p>'
          '<p>fim da frase<a epub:type="noteref" href="#n1">2</a></p>'
          '<aside epub:type="footnote" id="n1"><p>N.</p></aside>';
      final r = filtered(body, 'texto');
      expect(
        r.ms.single.start,
        DocumentPosition(0, _textNode(r.tree, 'Texto'), 0),
      );
      final f = filtered(body, 'frase');
      final node = _textNode(f.tree, 'fim da frase');
      expect(f.ms.single.end, DocumentPosition(0, node, 12));
    });

    test('texto comum: o mesmo resultado com e sem a vista (regressão)', () {
      const body =
          '<p>Uma ação, outra AÇÃO.</p><p>ação de novo, com '
          '<a href="#x">link ação</a>.</p>';
      final plain = _search(body, 'acao');
      final r = filtered(body, 'acao');
      expect(r.ms, plain);
      expect(r.ms, hasLength(4));
      final t = _rt(body).text;
      final a = _norm(t);
      final b = normalizeForSearch(
        t.text,
        kFoldTable,
        foldCase: true,
        foldDiacritics: true,
        isBlockBreak: t.isBlockBreak,
        skip: searchSkipRanges(t),
      );
      expect(b.text, a.text);
      expect(b.toOriginal, a.toOriginal);
    });
  });
}
