import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';
import '../../../support/windows_1252_encode.dart';

/// Capítulo [spine] montado do corpo [body], com a folha padrão.
ReadingText _rt(String body, {int spine = 0}) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return buildReadingText(spine, matched.tree, styled, links);
}

/// [matchQuotes] em [text] com a normalização de citação contada em
/// [calls] (`folded` de cada chamada).
List<QuoteMatch?> _match(
  ReadingText text,
  List<QuoteQuery> queries, {
  List<bool>? calls,
}) => matchQuotes(
  text,
  (folded) {
    calls?.add(folded);
    return normalizeForQuote(
      text.text,
      kFoldTable,
      foldCase: folded,
      foldDiacritics: folded,
    );
  },
  queries,
  table: kFoldTable,
);

/// O `[início, fim)` da [n]-ésima ocorrência (0 = primeira) de [part] no
/// texto de [t], como posições.
({DocumentPosition start, DocumentPosition end}) _at(
  ReadingText t,
  String part, {
  int n = 0,
}) {
  var at = -1;
  for (var k = 0; k <= n; k++) {
    at = t.text.indexOf(part, at + 1);
    if (at < 0) throw StateError('sem "$part" #$n');
  }
  return (start: t.positionAt(at), end: t.endPositionAt(at + part.length));
}

QuoteMatch _qm({
  int node = 1,
  int offset = 0,
  bool exact = false,
  bool folded = false,
  int score = 0,
  int ties = 1,
  double progression = 0,
  int spine = 0,
}) => QuoteMatch(
  start: DocumentPosition(spine, node, offset),
  end: DocumentPosition(spine, node, offset + 4),
  exact: exact,
  folded: folded,
  score: score,
  ties: ties,
  progression: progression,
);

void main() {
  group('matchQuotes', () {
    test('exact quando as posições conferem', () {
      final t = _rt('<p>o gato dorme no sofá</p>');
      final p = _at(t, 'gato');
      final calls = <bool>[];
      final r = _match(t, [
        QuoteQuery(TextQuote('gato'), start: p.start, end: p.end),
      ], calls: calls).single!;
      expect(r.exact, isTrue);
      expect(r.folded, isFalse);
      expect(r.score, 0);
      expect(r.ties, 1);
      expect(r.start, p.start);
      expect(r.end, p.end);
      expect(
        r.progression,
        closeTo(t.text.indexOf('gato') / t.text.length, 1e-9),
      );
      // A conferência não normaliza o capítulo.
      expect(calls, isEmpty);
    });

    test('posições ajustadas pelo corte não são exact: caem na busca', () {
      final t = _rt('<p>o gato dorme</p>');
      final p = _at(t, 'dorme');
      final r = _match(t, [
        QuoteQuery(
          TextQuote('dorme'),
          start: p.start,
          end: const DocumentPosition(0, 9999, 0),
        ),
        // Fim no capítulo seguinte: sem o corte, `textBetween` lançaria.
        QuoteQuery(
          TextQuote('dorme'),
          start: p.start,
          end: const DocumentPosition(1, 0, 0),
        ),
      ]);
      for (final m in r) {
        expect(m!.exact, isFalse);
        expect(m.start, p.start);
        expect(m.end, p.end);
        expect(m.ties, 1);
      }
    });

    test('fim em text.end não é ajuste: continua exact', () {
      final t = _rt('<p>o gato dorme</p>');
      final p = _at(t, 'dorme');
      final r = _match(t, [
        QuoteQuery(TextQuote('dorme'), start: p.start, end: t.end),
      ]).single!;
      expect(r.exact, isTrue);
      expect(r.start, p.start);
      expect(r.end, t.end);
    });

    group('ocorrências que só diferem no tipo de aspa', () {
      // A dobra de aspas é só da busca: a citação salva por versões
      // anteriores continua achando a ocorrência dela, sem empate.
      const straight = '"don\'t"';
      const curly = '\u201Cdon\u2019t\u201D';
      const angle = '\u00ABdon\u2019t\u00BB';
      const zero = '\u201Cdon\u2019\u200Bt\u201D';
      const book =
          '<p>x $straight y</p><p>x $angle y</p>'
          '<p>x $curly y</p><p>x $zero y</p>';

      for (final saved in [straight, angle, curly, zero]) {
        test('"${saved.runes.map((r) => r.toRadixString(16)).join(' ')}" '
            'volta ao mesmo lugar', () {
          final t = _rt(book);
          final p = _at(t, saved);
          // Só pela citação, com o contexto igual em todas.
          final byQuote = _match(t, [
            QuoteQuery(TextQuote(saved, prefix: 'x ', suffix: ' y')),
          ]).single!;
          expect((byQuote.start, byQuote.end), (p.start, p.end));
          expect(byQuote.ties, 1);
          expect(byQuote.folded, isFalse);
          // Com as posições salvas certas.
          final exact = _match(t, [
            QuoteQuery(TextQuote(saved), start: p.start, end: p.end),
          ]).single!;
          expect(exact.exact, isTrue);
          expect((exact.start, exact.end), (p.start, p.end));
          // Com as posições de outra ocorrência: não conferem, e a citação
          // decide.
          final wrong = _at(t, saved == curly ? straight : curly);
          final moved = _match(t, [
            QuoteQuery(TextQuote(saved), start: wrong.start, end: wrong.end),
          ]).single!;
          expect(moved.exact, isFalse);
          expect((moved.start, moved.end), (p.start, p.end));
        });
      }

      test('a citação com aspas retas não casa as curvas', () {
        final t = _rt('<p>x $curly y</p>');
        expect(_match(t, [QuoteQuery(TextQuote(straight))]).single, isNull);
        expect(_match(t, [QuoteQuery(TextQuote(curly))]).single, isNotNull);
      });
    });

    group('citação salva até a 0.2.3, com os controles U+0080–U+009F no '
        'lugar dos caracteres windows-1252', () {
      // Os 27 caracteres de 0x80–0x9F do windows-1252.
      const high = '€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ';

      for (final c in high.split('')) {
        final saved = asReadUntil023(c);
        test('U+${saved.codeUnitAt(0).toRadixString(16)} casa $c', () {
          final t = _rt('<p>x a${c}b y</p><p>x a ${c}b y</p><p>x ab y</p>');
          for (final (now, old) in [
            ('a${c}b', 'a${saved}b'),
            ('a ${c}b', 'a ${saved}b'),
          ]) {
            final p = _at(t, now);
            final r = _match(t, [
              QuoteQuery(TextQuote(old), start: p.start, end: p.end),
              QuoteQuery(TextQuote(old)),
              QuoteQuery(TextQuote(now)),
            ]);
            expect([for (final m in r) m?.exact], [true, false, false]);
            for (final m in r) {
              expect((m!.start, m.end), (p.start, p.end));
              expect((m.folded, m.ties), (false, 1));
            }
          }
          // O caractere sozinho.
          final p = _at(t, c);
          final alone = _match(t, [
            QuoteQuery(TextQuote(saved), start: p.start, end: p.end),
          ]).single;
          expect(alone?.exact, isTrue);
        });
      }

      test('o prefixo e o sufixo com controles desempatam', () {
        final t = _rt('<p>“ gato ”</p><p>— gato …</p><p>‘ gato ’</p>');
        final at = t.text.indexOf('gato', t.text.indexOf('—'));
        for (final quote in [
          TextQuote('gato', prefix: '\u0097 '),
          TextQuote('gato', suffix: ' \u0085'),
        ]) {
          final r = _match(t, [QuoteQuery(quote)]).single!;
          expect(r.start, t.positionAt(at), reason: '$quote');
          expect((r.score, r.ties), (1, 1), reason: '$quote');
        }
      });

      test('casa também com caixa e acentos dobrados', () {
        final t = _rt('<p>o “Žižek” disse…</p>');
        final p = _at(t, '“Žižek” disse…');
        final r = _match(t, [
          QuoteQuery(TextQuote('\u0093\u009Ei\u008EEK\u0094 DISSE\u0085')),
        ]).single!;
        expect(r.folded, isTrue);
        expect((r.start, r.end), (p.start, p.end));
      });
    });

    test('não confere → busca', () {
      // Posições da edição antiga; o parágrafo ganhou texto no começo.
      final old = _rt('<p>o gato dorme</p>');
      final p = _at(old, 'gato');
      final t = _rt('<p>hoje, o gato dorme</p>');
      final r = _match(t, [
        QuoteQuery(TextQuote('gato'), start: p.start, end: p.end),
      ]).single!;
      expect(r.exact, isFalse);
      expect(r.folded, isFalse);
      final want = _at(t, 'gato');
      expect(r.start, want.start);
      expect(r.end, want.end);
      expect(r.ties, 1);
    });

    test('exceção na conferência conta como não confere', () {
      // Não exercita o `catch`: o `clampToChapter` canonicaliza estas
      // posições antes (nada lança); o teste fixa só que não lança e que a
      // citação cai na busca.
      final t = _rt('<p>o gato dorme</p>');
      final r = _match(t, [
        QuoteQuery(
          TextQuote('gato'),
          start: const DocumentPosition(0, 9999, 3),
          end: const DocumentPosition(0, 10000, 7),
        ),
        // Nó negativo e deslocamento absurdo, também sem lançar.
        QuoteQuery(
          TextQuote('gato'),
          start: const DocumentPosition(0, -5, -1),
          end: const DocumentPosition(0, 1, 1 << 30),
        ),
      ]);
      for (final m in r) {
        expect(m, isNotNull);
        expect(m!.exact, isFalse);
        expect(m.start, _at(t, 'gato').start);
      }
    });

    test('sem candidato → null', () {
      final t = _rt('<p>o gato dorme</p>');
      final r = _match(t, [
        QuoteQuery(TextQuote('cachorro')),
        QuoteQuery(TextQuote('gato')),
        // Só U+FFFC e brancos: citação normalizada vazia.
        QuoteQuery(TextQuote(' ￼ ')),
      ]);
      expect(r, hasLength(3));
      expect(r[0], isNull);
      expect(r[1], isNotNull);
      expect(r[2], isNull);
    });

    test('repetido sem contexto: o mais perto da dica de progression', () {
      final t = _rt('<p>um gato aqui e outro gato bem lá no fim do texto</p>');
      final second = _at(t, 'gato', n: 1);
      final r = _match(t, [
        QuoteQuery(TextQuote('gato'), progression: 0.9),
        QuoteQuery(TextQuote('gato')),
      ]);
      expect(r[0]!.ties, 2);
      expect(r[0]!.start, second.start);
      expect(r[0]!.end, second.end);
      // Sem dica: o primeiro do texto.
      expect(r[1]!.ties, 2);
      expect(r[1]!.start, _at(t, 'gato').start);
    });

    test('prefixo desempata', () {
      final t = _rt('<p>o gato preto e um gato branco</p>');
      final r = _match(t, [
        QuoteQuery(TextQuote('gato', prefix: 'o '), progression: 1),
      ]).single!;
      expect(r.ties, 1);
      expect(r.score, 1);
      expect(r.start, _at(t, 'gato').start);
    });

    test('sufixo desempata e conta só o comum', () {
      final t = _rt('<p>o gato preto e o gato branco</p>');
      final r = _match(t, [
        // `br` casa duas unidades; o resto do sufixo diverge.
        QuoteQuery(TextQuote('gato', prefix: 'e o ', suffix: ' brXXX')),
      ]).single!;
      expect(r.ties, 1);
      expect(r.start, _at(t, 'gato', n: 1).start);
      // `e o` (3) antes, `br` (2) depois.
      expect(r.score, 5);
    });

    test('estrito vence dobrado na mesma pontuação', () {
      final t = _rt('<p>acao e depois Ação</p>');
      final calls = <bool>[];
      final r = _match(t, [
        QuoteQuery(TextQuote('Ação')),
      ], calls: calls).single!;
      expect(r.folded, isFalse);
      expect(r.ties, 1);
      expect(r.start, _at(t, 'Ação').start);
      // Achado sem dobra: a normalização dobrada não é pedida.
      expect(calls, [false]);
    });

    test('sem casamento estrito → dobrado', () {
      final t = _rt('<p>a ACAO começou</p>');
      final r = _match(t, [QuoteQuery(TextQuote('ação'))]).single!;
      expect(r.folded, isTrue);
      expect(r.start, _at(t, 'ACAO').start);
      expect(r.end, _at(t, 'ACAO').end);
    });

    test('marca combinante depois do casamento não casa', () {
      // `voce` não casa o `você` em NFD.
      final t = _rt('<p>e você la, voce aqui</p>');
      final r = _match(t, [QuoteQuery(TextQuote('voce'))]).single!;
      expect(r.ties, 1);
      expect(r.start, _at(t, 'voce', n: 1).start);
    });

    test('atravessa parágrafo e imagem', () {
      final t = _rt(
        '<p>fim do capítulo um.</p><p>Começo do dois, '
        'antes <img src="x.png" alt=""/> depois.</p>',
      );
      final r = _match(t, [
        QuoteQuery(TextQuote('um.\nComeço')),
        QuoteQuery(TextQuote('antes depois')),
        QuoteQuery(TextQuote('antes ￼ depois')),
      ]);
      expect(r[0], isNotNull);
      expect(t.textBetween(r[0]!.start, r[0]!.end), 'um.\nComeço');
      expect(r[1], isNotNull);
      expect(t.textBetween(r[1]!.start, r[1]!.end), 'antes  depois');
      expect(r[2]!.start, r[1]!.start);
      expect(r[2]!.end, r[1]!.end);
    });

    test('teto atingido → ties no teto, mesmo com contexto melhor depois', () {
      // O candidato certo (`o gato branco`) vem depois do teto; antes dele
      // há um isca com contexto parcial (`o gato preto`, pontuação 1). A
      // contagem para antes do certo, e o resultado não pode sair
      // `relocated` na isca.
      final t = _rt(
        '<p>o gato preto ${List.filled(70, 'x gato').join(' ')} '
        'o gato branco</p>',
      );
      final q = TextQuote('gato', prefix: 'o ', suffix: ' branco');
      final r = _match(t, [QuoteQuery(q)]).single!;
      expect(r.ties, kQuoteCandidateLimit);
      final res = pickResolution(TextAnchor.fromQuote(q), [(0, r)]);
      expect(res.status, AnchorStatus.ambiguous);
    });

    test('exatamente no teto, sem candidato além: o contexto decide', () {
      final q = TextQuote('gato', prefix: 'o ', suffix: ' branco');
      ReadingText of(int decoys) => _rt(
        '<p>${List.filled(decoys, 'x gato').join(' ')} o gato branco</p>',
      );
      final at = _match(of(kQuoteCandidateLimit - 1), [QuoteQuery(q)]).single!;
      expect(at.ties, 1);
      expect(at.score, 1 + 6);
      // Um a mais: o certo fica além do teto.
      final over = _match(of(kQuoteCandidateLimit), [QuoteQuery(q)]).single!;
      expect(over.ties, kQuoteCandidateLimit);
    });

    test('casamentos sobrepostos contam como candidatos', () {
      final t = _rt('<p>banana</p>');
      final r = _match(t, [QuoteQuery(TextQuote('ana'))]).single!;
      expect(r.ties, 2);
      final withPrefix = _match(t, [
        QuoteQuery(TextQuote('ana', prefix: 'b'), progression: 1),
      ]).single!;
      expect(withPrefix.ties, 1);
      expect(withPrefix.start, t.positionAt(t.text.indexOf('ana')));
      final res = pickResolution(
        TextAnchor.fromQuote(TextQuote('ana', prefix: 'b')),
        [(0, withPrefix)],
      );
      expect(res.status, AnchorStatus.relocated);
    });

    test('teto de candidatos', () {
      final t = _rt('<p>${List.filled(10000, 'a').join(' ')}</p>');
      final r = _match(t, [
        QuoteQuery(TextQuote('a'), progression: 0.5),
      ]).single!;
      expect(r.ties, kQuoteCandidateLimit);
      // O escolhido sai dos já vistos.
      expect(r.progression, lessThan(0.1));
      final res = pickResolution(TextAnchor.fromQuote(TextQuote('a')), [
        (0, r),
      ]);
      expect(res.status, AnchorStatus.ambiguous);
    });

    test('teto também com o texto todo colado', () {
      final t = _rt('<p>${'a' * 10000}</p>');
      final r = _match(t, [QuoteQuery(TextQuote('a'))]).single!;
      expect(r.ties, kQuoteCandidateLimit);
    });

    test('expansão: casamento no meio de ß não conta', () {
      // Dobrado, `ß` vira `ss`; `s` casaria as duas metades dele.
      final t = _rt('<p>STRAßE</p>');
      final r = _match(t, [QuoteQuery(TextQuote('s'), progression: 1)]).single!;
      expect(r.folded, isTrue);
      expect(r.ties, 2);
      expect(t.textBetween(r.start, r.end), 'ß');
    });
  });

  group('pickResolution', () {
    final anchor = TextAnchor.fromQuote(TextQuote('gato'), progression: 0.5);

    test('vazio → notFound', () {
      final r = pickResolution(anchor, const []);
      expect(r.status, AnchorStatus.notFound);
      expect(r.start, isNull);
      expect(r.anchor, anchor);
    });

    test('único sem contexto → relocated', () {
      final t = _rt('<p>o gato dorme</p>', spine: 3);
      final m = _match(t, [QuoteQuery(TextQuote('gato'))]).single!;
      final r = pickResolution(anchor, [(3, m)]);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, _at(t, 'gato').start);
      expect(r.end, _at(t, 'gato').end);
    });

    test('repetido sem contexto → ambiguous, o mais perto da dica', () {
      final t = _rt('<p>um gato aqui e outro gato bem lá no fim do texto</p>');
      final a = TextAnchor.fromQuote(TextQuote('gato'), progression: 0.9);
      final m = _match(t, [
        QuoteQuery(TextQuote('gato'), progression: a.progression),
      ]).single!;
      final r = pickResolution(a, [(0, m)]);
      expect(r.status, AnchorStatus.ambiguous);
      expect(r.start, _at(t, 'gato', n: 1).start);
      expect(r.end, _at(t, 'gato', n: 1).end);
    });

    test('prefixo desempata → relocated na primeira', () {
      final t = _rt('<p>o gato preto e um gato branco</p>');
      final a = TextAnchor.fromQuote(
        TextQuote('gato', prefix: 'o '),
        progression: 1,
      );
      final m = _match(t, [
        QuoteQuery(a.quote, progression: a.progression),
      ]).single!;
      final r = pickResolution(a, [(0, m)]);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, _at(t, 'gato').start);
    });

    test('algum exact → exact', () {
      final r = pickResolution(anchor, [
        (0, _qm(score: 50)),
        (1, _qm(exact: true, node: 7, spine: 1)),
      ]);
      expect(r.status, AnchorStatus.exact);
      expect(r.start, const DocumentPosition(1, 7, 0));
    });

    test('chave (score, estrito): score maior vence', () {
      final r = pickResolution(anchor, [
        (0, _qm(score: 3, ties: 5)),
        (1, _qm(score: 4, folded: true, spine: 1, node: 9)),
      ]);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, const DocumentPosition(1, 9, 0));
    });

    test('chave (score, estrito): mesmo score, estrito vence dobrado', () {
      final r = pickResolution(anchor, [
        (0, _qm(score: 2, folded: true, ties: 3)),
        (1, _qm(score: 2, spine: 1, node: 9)),
      ]);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, const DocumentPosition(1, 9, 0));
    });

    test('estrito vence dobrado em capítulos reais', () {
      final a = _rt('<p>a acao</p>', spine: 0);
      final b = _rt('<p>a Ação</p>', spine: 1);
      final q = [QuoteQuery(TextQuote('Ação'))];
      final ma = _match(a, q).single!;
      final mb = _match(b, q).single!;
      expect(ma.folded, isTrue);
      expect(mb.folded, isFalse);
      final r = pickResolution(TextAnchor.fromQuote(TextQuote('Ação')), [
        (0, ma),
        (1, mb),
      ]);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, _at(b, 'Ação').start);
    });

    test('empates somam ties entre capítulos → ambiguous', () {
      final r = pickResolution(anchor, [
        (0, _qm(score: 1)),
        (1, _qm(score: 1, spine: 1)),
      ]);
      expect(r.status, AnchorStatus.ambiguous);
    });

    test('dica por spine antes de progression', () {
      // O do spine 2 tem progression bem mais perto, mas o spine 4 é o da
      // dica.
      final r = pickResolution(anchor, [
        (2, _qm(spine: 2, progression: 0.5)),
        (4, _qm(spine: 4, node: 8, progression: 0.0)),
        (5, _qm(spine: 5, progression: 0.5)),
      ], hintSpine: 4);
      expect(r.status, AnchorStatus.ambiguous);
      expect(r.start, const DocumentPosition(4, 8, 0));
    });

    test('mesma distância de spine → progression decide', () {
      final r = pickResolution(anchor, [
        (3, _qm(spine: 3, progression: 0.1)),
        (5, _qm(spine: 5, node: 8, progression: 0.45)),
      ], hintSpine: 4);
      expect(r.start, const DocumentPosition(5, 8, 0));
    });

    test('sem dica nenhuma: o primeiro da lista', () {
      final a = TextAnchor.fromQuote(TextQuote('gato'));
      final r = pickResolution(a, [
        (2, _qm(spine: 2, progression: 0.9)),
        (1, _qm(spine: 1, progression: 0.1)),
      ]);
      expect(r.status, AnchorStatus.ambiguous);
      expect(r.start!.spineIndex, 2);
    });

    test('F13: único no capítulo da dica → relocated, mesmo repetido fora', () {
      // A frase é única no capítulo 1 (o da dica) e existe também no 3;
      // quem chama só procura no capítulo da dica e para no primeiro
      // candidato: sai `relocated`.
      final hint = _rt('<p>o gato dorme</p>', spine: 1);
      final other = _rt('<p>outro gato aqui</p>', spine: 3);
      final a = TextAnchor.fromQuote(TextQuote('gato'), spineIndex: 1);
      final q = [QuoteQuery(a.quote)];
      final inHint = _match(hint, q).single!;
      expect(_match(other, q).single, isNotNull);
      final r = pickResolution(a, [(1, inHint)], hintSpine: 1);
      expect(r.status, AnchorStatus.relocated);
      expect(r.start, _at(hint, 'gato').start);
    });
  });

  test('ChapterQuoteResult guarda spine, token e matches', () {
    final r = ChapterQuoteResult(spine: 2, token: 7, matches: [_qm(), null]);
    expect(r.spine, 2);
    expect(r.token, 7);
    expect(r.matches, hasLength(2));
    expect(r.failed, isFalse);
  });

  group('anchorQuote', () {
    test('contexto de até 32 unidades sem U+FFFC; o sufixo não parte par '
        'substituto', () {
      final t = _rt('<p>${'b' * 40}ALVO${'c' * 31}😀 fim</p>');
      final at = t.text.indexOf('ALVO');
      final q = anchorQuote(t, at, at + 4);
      expect(q.exact, 'ALVO');
      expect(q.prefix, 'b' * 32);
      expect(q.suffix, 'c' * 31);
    });

    test('imagens fora do exact e do contexto', () {
      final t = _rt(
        '<p>antes <img src="x.png"/>meio <img src="y.png"/>fim</p>',
      );
      final at = t.text.indexOf('meio');
      final q = anchorQuote(t, at - 1, t.text.length);
      expect(q.exact, 'meio fim');
      expect(q.prefix, 'antes ');
      expect(q.suffix, '');
    });

    test('trecho vazio, só imagem ou só brancos → ArgumentError', () {
      final t = _rt('<p>um <img src="x.png"/> dois</p>');
      final img = t.text.indexOf('\uFFFC');
      expect(() => anchorQuote(t, 2, 2), throwsArgumentError);
      expect(() => anchorQuote(t, img, img + 1), throwsArgumentError);
      expect(() => anchorQuote(t, img - 1, img + 2), throwsArgumentError);
    });
  });
}
