import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/sentence.dart';
import 'package:galley/src/features/reading/domain/sentences.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/notes_fixture.dart';
import '../../../support/style_fixture.dart';

/// Capítulo 0 montado do corpo [body] (com a folha padrão).
({DocumentTree tree, ReadingText text}) _build(String body) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml"'
    ' xmlns:epub="http://www.idpf.org/2007/ops">'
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

/// [file] do livro de notas [book], com a classificação do popup.
Future<ReadingText> _fromBook(NotesBook book, String file) async {
  final document = await parseDocument(book.book, notesPath(file));
  final matched = checkedMatch(
    matchDocument(
      BookStyleContext(resolve: (_) => null, bookKey: 'notas'),
      document,
      testEnvironment,
    ),
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(document.tree, path: notesPath(file));
  return buildReadingText(
    0,
    document.tree,
    styled,
    links,
    notes: NoteContext(path: notesPath(file)),
  );
}

/// O primeiro nó de texto que começa com [prefix].
int _textNode(DocumentTree tree, String prefix) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix)) {
      return n;
    }
  }
  throw StateError('sem nó "$prefix"');
}

/// Todas as frases de [text] a partir de [from].
List<Sentence> _all(
  ReadingText text, {
  SpeechOptions options = const SpeechOptions(),
  String? bookLanguage,
  int from = 0,
}) {
  final out = <Sentence>[];
  var at = from;
  for (var guard = 0; guard < 10000; guard++) {
    final r = sentenceFrom(text, at, options, bookLanguage: bookLanguage);
    if (r == null) return out;
    if (r.sentence != null) out.add(r.sentence!);
    at = r.next;
  }
  fail('sentenceFrom não terminou');
}

List<String> _texts(
  ReadingText text, {
  SpeechOptions options = const SpeechOptions(),
}) => [for (final s in _all(text, options: options)) s.text];

/// As frases de [text] por um [SpeechScanner] com o orçamento [budget]
/// por `next()` (texto, início, fim e idioma), e o maior `scanned` visto.
({List<String> sentences, int worst}) _scan(
  ReadingText text, {
  SpeechOptions options = const SpeechOptions(),
  int budget = kSpeechScanBudget,
}) {
  final scanner = SpeechScanner(text, 0, options, bookLanguage: 'pt');
  final out = <String>[];
  var worst = 0;
  // Cada next() avança ao menos uma unidade (ou devolve uma frase): o
  // teto pega uma vista que não sai do lugar.
  final cap = 2 * text.text.length + 16;
  for (var guard = 0; guard < cap; guard++) {
    final r = scanner.next(budget: budget);
    if (scanner.scanned > worst) worst = scanner.scanned;
    if (r.done) return (sentences: out, worst: worst);
    final s = r.sentence;
    if (s != null) out.add('${s.text}|${s.start}|${s.end}|${s.language}');
  }
  fail('SpeechScanner não terminou');
}

/// Sem corte: o orçamento nunca é alcançado, a vista vai até o fim do
/// bloco (o comportamento anterior ao corte na quebra de linha).
const int _noBudget = 1 << 40;

void main() {
  group('vista de fala', () {
    test('chamada de nota pulada; positionAt e end no nó seguinte', () {
      final c = _build(
        '<p>O rio<sup><a epub:type="noteref" href="#n1">1</a></sup> '
        'secou. Fim.</p>',
      );
      final node = _textNode(c.tree, ' secou');
      final first = _all(c.text).first;
      expect(first.text, 'O rio secou.');
      expect(first.positionAt(6), DocumentPosition(0, node, 1));
      expect(first.end, DocumentPosition(0, node, 7));
      expect(first.positionAt(first.text.length), first.end);
      expect(() => first.positionAt(-1), throwsRangeError);
      expect(() => first.positionAt(first.text.length + 1), throwsRangeError);
      expect(
        _texts(c.text, options: const SpeechOptions(skipNotes: false)).first,
        'O rio1 secou.',
      );
    });

    test('chamada depois do ponto: duas frases (I4)', () {
      final c = _build(
        '<p>Ele secou.<sup><a epub:type="noteref" href="#n1">1</a></sup> '
        'Fim.</p>',
      );
      expect(_texts(c.text), ['Ele secou.', 'Fim.']);
      expect(_texts(c.text, options: const SpeechOptions(skipNotes: false)), [
        'Ele secou.1',
        'Fim.',
      ]);
    });

    test('rótulo de nota com ponto não corta a frase', () {
      final c = _build(
        '<p>Silva<sup><a epub:type="noteref" href="#n1">1.2</a></sup> '
        'Paulo concorda.</p>',
      );
      expect(_texts(c.text, options: const SpeechOptions(skipNotes: false)), [
        'Silva1.2 Paulo concorda.',
      ]);
    });

    test('aspas de outros idiomas, com o NBSP colapsado em espaço', () {
      for (final (body, lang, expected) in [
        (
          '«&#160;Viens&#160;!&#160;» Il partit.',
          'fr',
          ['« Viens ! »', 'Il partit.'],
        ),
        (
          '«&#160;Viens&#160;!&#160;», dit Paul. Fin.',
          'fr',
          ['« Viens ! », dit Paul.', 'Fin.'],
        ),
        ('„Hallo.“ Er ging.', 'de', ['„Hallo.“', 'Er ging.']),
        ('»Hallo.« Er ging.', 'de', ['»Hallo.«', 'Er ging.']),
        ("'Hello.' She left.", 'en', ["'Hello.'", 'She left.']),
      ]) {
        final c = _build('<p lang="$lang">$body</p>');
        expect(_texts(c.text), expected);
        expect([
          for (final s in _scan(c.text).sentences) s.split('|').first,
        ], expected);
      }
    });

    test(
      'links de volta nunca; corpo de nota EPUB 2 só sem skipNotes',
      () async {
        final text = await _fromBook(await notesEpub2SameFile(), 'cap1.xhtml');
        final skipped = _texts(text);
        expect(skipped, isNotEmpty);
        for (final s in skipped) {
          expect(s, isNot(contains('↩')));
          expect(s, isNot(contains('Texto.')));
        }
        final read = _texts(
          text,
          options: const SpeechOptions(skipNotes: false),
        ).join(' ');
        expect(read, contains('Texto.'));
        expect(read, isNot(contains('↩')));
      },
    );

    test('ruby: anotação pulada por padrão', () {
      final c = _build('<p><ruby>漢<rt>かん</rt></ruby>字です。</p>');
      expect(_texts(c.text), ['漢字です。']);
      expect(
        _texts(
          c.text,
          options: const SpeechOptions(skipRubyAnnotations: false),
        ),
        ['漢かん字です。'],
      );
    });

    test('imagem: alt com readImageAlt, senão some', () {
      final c = _build('<p>Veja<img src="a.png" alt="o mapa"/> aqui.</p>');
      expect(_texts(c.text, options: const SpeechOptions(readImageAlt: true)), [
        'Veja o mapa aqui.',
      ]);
      expect(_texts(c.text), ['Veja aqui.']);
    });

    test('idioma da frase: o do nó, senão o do livro', () {
      final c = _build(
        '<p>Bom dia. <span xml:lang="en">Good morning.</span></p>'
        '<p lang="">Sem idioma.</p>',
      );
      final all = _all(c.text, bookLanguage: 'pt');
      expect([for (final s in all) s.language], ['pt', 'en', 'pt']);
    });

    test('fala com travessão e aposto do narrador numa frase só', () {
      final c = _build(
        '<p>— <i>Olá!</i>\n  — disse ele. Saiu.</p><p>— Olá!<br/>— disse.</p>'
        '<p>— Olá!</p><p>— disse.</p>',
      );
      final all = _all(c.text);
      expect(
        [for (final s in all) s.text],
        [
          '— Olá! — disse ele.', 'Saiu.', '— Olá!', '— disse.', //
          '— Olá!', '— disse.',
        ],
      );
      final node = _textNode(c.tree, '\n  — disse ele');
      expect(all.first.end, DocumentPosition(0, node, 15));
    });

    test('blocos e br quebram; brancos colapsam', () {
      final c = _build('<p>Um sem ponto</p><p>dois<br/>três   quatro</p>');
      expect(_texts(c.text), ['Um sem ponto', 'dois', 'três quatro']);
    });

    test('frase CJK de 400 unidades partida em 300 sem cortar par', () {
      final body = '漢${'𠀀' * 200}';
      final c = _build('<p>$body</p>');
      final texts = _texts(c.text);
      expect(texts.join(), body);
      expect(texts.first.length, lessThanOrEqualTo(kMaxSentenceChars));
      for (final t in texts) {
        final last = t.codeUnitAt(t.length - 1);
        expect(
          last >= 0xD800 && last <= 0xDBFF,
          isFalse,
          reason: 'par cortado',
        );
      }
    });
  });

  group('orçamento (I6)', () {
    test('2.000 notas de fim puladas por papel, sem varrer o texto', () {
      final notes = StringBuffer();
      for (var i = 0; i < 2000; i++) {
        notes.write(
          '<li epub:type="endnote" id="e$i"><p>Nota de fim número $i, '
          'com texto bastante longo para pesar.</p></li>',
        );
      }
      final c = _build('<ol>$notes</ol><p>Frase final.</p>');
      expect(c.text.text.length, greaterThan(kSpeechScanBudget));
      final scanner = SpeechScanner(c.text, 0, const SpeechOptions());
      final r = scanner.next();
      expect(r.sentence?.text, 'Frase final.');
      expect(scanner.scanned, lessThan(10000));
      // Sem pular notas, o orçamento estoura antes da frase.
      final slow = SpeechScanner(
        c.text,
        0,
        const SpeechOptions(skipNotes: false),
      );
      final first = slow.next(budget: 64);
      expect(first.sentence?.text, startsWith('Nota de fim número 0'));
    });

    test('orçamento estourado: sentence nula e next onde parou', () {
      const call = '<p><sup><a epub:type="noteref" href="#x">1</a></sup></p>';
      final c = _build('${call * 50}<p>Fim.</p>');
      final r = sentenceFrom(c.text, 0, const SpeechOptions(), budget: 1)!;
      expect(r.sentence, isNull);
      expect(r.next, greaterThan(0));
      expect(r.next, lessThan(c.text.text.length));
      expect(_all(c.text, from: r.next).single.text, 'Fim.');
      expect(
        sentenceFrom(c.text, c.text.text.length, const SpeechOptions()),
        isNull,
      );
    });

    // Um capítulo inteiro num bloco só, em linhas (poema, código).
    final lines = [
      for (var i = 0; i < 20000; i++) 'Linha $i de um poema longo sem fim',
    ];
    for (final (name, body) in [
      ('p com br', '<p>${lines.join('<br/>')}</p>'),
      ('pre', '<pre>${lines.join('\n')}</pre>'),
    ]) {
      test('bloco enorme ($name): cada next() varre até ~o orçamento, '
          'mesmas frases que sem corte', () {
        final t = _build(body).text;
        expect(t.text.length, greaterThan(10 * kSpeechScanBudget));
        final cut = _scan(t);
        // O corte é na primeira quebra de linha depois do orçamento.
        expect(cut.worst, lessThanOrEqualTo(kSpeechScanBudget + 64));
        final whole = _scan(t, budget: _noBudget);
        // Controle positivo: sem corte, a vista é o bloco inteiro.
        expect(whole.worst, greaterThan(10 * kSpeechScanBudget));
        expect(cut.sentences, hasLength(20000));
        expect(cut.sentences, whole.sentences);
      });
    }

    test('corte depois do alt de uma imagem não relê o alt', () {
      final t = _build(
        '<p>Antes.<img src="x.png" alt="Legenda da figura"/><br/>'
        'Depois.<br/>Fim.</p>',
      ).text;
      const options = SpeechOptions(readImageAlt: true);
      final whole = _scan(t, options: options, budget: _noBudget);
      expect(
        [for (final s in whole.sentences) s.split('|').first],
        ['Antes.', 'Legenda da figura', 'Depois.', 'Fim.'],
      );
      for (final budget in [1, 5, 20]) {
        expect(
          _scan(t, options: options, budget: budget).sentences,
          whole.sentences,
          reason: 'orçamento $budget',
        );
      }
    });

    test('p gigante sem quebra de linha segue inteiro numa vista', () {
      final t = _build(
        '<p>${List.filled(20000, 'Uma frase curta.').join(' ')}</p>',
      ).text;
      final cut = _scan(t);
      // Sem `\n` para cortar, o bloco é varrido inteiro de uma vez
      // (pendência: cortar num terminador forte depois do orçamento).
      expect(cut.worst, greaterThan(t.text.length - 64));
      expect(cut.sentences, hasLength(20000));
    });

    test('orçamentos pequenos dão as mesmas frases que sem corte '
        '(br, pre, notas, imagens, ruby, CJK, frases longas)', () {
      final r = Random(20261214);
      const words = [
        'casa', 'Sr.', 'Dr.', 'rio', 'secou', 'A.', '3.5', '1.º', //
        '—', '“', 'etc.', '３．１', '雨．', 'गया।', //
        'fim.', 'fim!', 'Fim?', '...', '…', 'então', '«ah»', '(sim.)', //
        '漢字。', 'です！', '😀', 'ação', 'd\'água', 'x;', 'y,', 'z:', //
      ];
      String line() => [
        for (var i = 0, k = 1 + r.nextInt(12); i < k; i++)
          words[r.nextInt(words.length)],
      ].join(' ');
      String inline() => switch (r.nextInt(9)) {
        0 =>
          '<sup><a epub:type="noteref" href="#n${r.nextInt(3)}">'
              '${r.nextInt(9)}</a></sup>',
        1 => '<img src="x.png" alt="${line()}"/>',
        2 => '<ruby>漢<rt>かん</rt></ruby>',
        3 => '<br/>',
        4 => '<br/><br/>',
        5 => '<i>${line()}</i>',
        _ => ' ${line()} ',
      };
      String block() => switch (r.nextInt(6)) {
        0 =>
          '<pre>${[for (var i = 0, k = 1 + r.nextInt(8); i < k; i++) line()].join(r.nextBool() ? '\n' : '\n\n')}</pre>',
        1 => '<p>${'palavra ' * (150 + r.nextInt(300))}</p>',
        _ =>
          '<p>${[for (var i = 0, k = 1 + r.nextInt(10); i < k; i++) inline()].join()}</p>',
      };
      var compared = 0;
      for (var round = 0; round < 150; round++) {
        final body = StringBuffer();
        for (var b = 0, k = 1 + r.nextInt(6); b < k; b++) {
          body.write(block());
        }
        body.write(
          '<aside epub:type="footnote" id="n0"><p>Nota zero.<br/>Dois.</p>'
          '</aside><aside epub:type="footnote" id="n1"><p>Um.</p></aside>',
        );
        final t = _build(body.toString()).text;
        for (final options in const [
          SpeechOptions(),
          SpeechOptions(skipNotes: false, readImageAlt: true),
          SpeechOptions(skipRubyAnnotations: false),
        ]) {
          final whole = _scan(t, options: options, budget: _noBudget);
          for (final budget in [1, 2, 7, 40, 300]) {
            final cut = _scan(t, options: options, budget: budget);
            expect(cut.sentences, whole.sentences, reason: '$budget $body');
          }
          compared += whole.sentences.length;
        }
      }
      // Controle positivo: houve frases de verdade para comparar.
      expect(compared, greaterThan(2000));
    });
  });

  group('partida (I5)', () {
    test('recua até o início da palavra', () {
      expect(speechStartOffset('O rio secou.', 8), 6);
      expect(speechStartOffset('O rio secou.', 6), 6);
      expect(speechStartOffset('O rio secou.', 5), 5);
      expect(speechStartOffset('Ação já', 2), 0);
    });

    test('recua até o início da palavra com hífen ou apóstrofo', () {
      for (final word in [
        'guarda-chuva',
        "don't",
        'don’t',
        "d'água",
        'd’água',
        'bem-te-vi',
        "pau-d'arco",
        'guarda\u2011chuva',
        '2026-12-31',
      ]) {
        final text = 'O $word.';
        for (var i = 0; i < word.length; i++) {
          expect(speechStartOffset(text, 2 + i), 2, reason: '$word, $i');
        }
        // O ponto depois da palavra não é dela.
        expect(speechStartOffset(text, 2 + word.length), 2 + word.length);
      }
    });

    test('hífen ou apóstrofo sem letra ou dígito dos dois lados não é da '
        'palavra', () {
      for (final (text, offset, start) in [
        ("disse 'olá'", 9, 7), // aspa que abre
        ("'olá' sim", 4, 4), // aspa que fecha
        ('-fala', 3, 1),
        ('fim- já', 6, 5),
        ('sim -não', 7, 5),
        ('um--dois', 6, 4),
        ("os livros' capa", 12, 11),
        ('sim—não', 5, 4), // travessão
        ('a.b', 2, 2),
        ("'", 0, 0),
        ('a-', 1, 1),
        ('今-日', 2, 2), // sem espaço entre palavras
      ]) {
        expect(speechStartOffset(text, offset), start, reason: text);
      }
    });

    test('CJK começa no próprio caractere', () {
      const s = '今日は晴れ。明日は雨';
      final ming = s.indexOf('明');
      expect(speechStartOffset(s, ming), ming);
      expect(speechStartOffset(s, ming + 1), ming + 1);
    });

    test('teto de 32 unidades', () {
      final s = 'a' * 40;
      expect(speechStartOffset(s, 39), 39 - 32);
      expect(speechStartOffset(s, 40), 40);
      final compound = 'ab-' * 20;
      // No hífen do teto, começa na parte seguinte.
      expect(speechStartOffset(compound, 58), 58 - 32 + 1);
    });

    test(
      'o hífen só é atravessado até o limite; as letras seguidas, sempre',
      () {
        const s = 'O bem-te-vi';
        for (final (offset, limit, start) in [
          (10, 9, 9), // a página começa em "vi"
          (10, 6, 6), // em "te"
          (10, 7, 9), // no meio de "te": nunca meia palavra
          (10, 2, 2),
          (10, 0, 2),
          (7, 7, 6), // palavra partida pela hifenização: a parte inteira
          (8, 6, 6), // do próprio hífen
          (8, 7, 8),
        ]) {
          expect(
            speechStartOffset(s, offset, limit: limit),
            start,
            reason: '$offset, $limit',
          );
        }
      },
    );

    test('hífen opcional (U+00AD) dentro da palavra é atravessado', () {
      expect(speechStartOffset('O guarda\u00ADchuva', 11), 2);
      expect(speechStartOffset('O guarda\u00ADchuva', 11, limit: 9), 9);
      expect(speechStartOffset('O \u00ADchuva', 5), 3);
    });
  });
}
