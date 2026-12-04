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
  });

  group('partida (I5)', () {
    test('recua até o início da palavra', () {
      expect(speechStartOffset('O rio secou.', 8), 6);
      expect(speechStartOffset('O rio secou.', 6), 6);
      expect(speechStartOffset('O rio secou.', 5), 5);
      expect(speechStartOffset('Ação já', 2), 0);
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
    });
  });
}
