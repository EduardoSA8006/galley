import 'package:galley_bench_readers/src/books/book_checks.dart';
import 'package:test/test.dart';

import 'epub_fixture.dart';

void main() {
  const body = '<img src="img.png"/>';

  group('declaresVerticalWriting', () {
    test('true para -epub-writing-mode: vertical-rl no CSS', () {
      final epub = buildEpub(
        coverBody: body,
        css: 'p { -epub-writing-mode: vertical-rl }',
      );
      expect(declaresVerticalWriting(epub), isTrue);
    });

    test('false para horizontal-tb', () {
      final epub = buildEpub(
        coverBody: body,
        css: 'p { writing-mode: horizontal-tb }',
      );
      expect(declaresVerticalWriting(epub), isFalse);
    });

    test('true para atributo style', () {
      final epub = buildEpub(
        coverBody: '<p style="writing-mode: vertical-lr">x</p>',
      );
      expect(declaresVerticalWriting(epub), isTrue);
    });

    test('true para meta primary-writing-mode vertical', () {
      final epub = buildEpub(
        coverBody: body,
        opf: fixtureOpf(
          metaExtra:
              '    <meta name="primary-writing-mode" content="vertical-rl"/>\n',
        ),
      );
      expect(declaresVerticalWriting(epub), isTrue);
    });
  });

  group('pageProgressionDirection', () {
    test('rtl', () {
      final epub = buildEpub(
        coverBody: body,
        opf: fixtureOpf(spineAttrs: ' page-progression-direction="rtl"'),
      );
      expect(pageProgressionDirection(epub), 'rtl');
    });

    test('ausente é null', () {
      expect(pageProgressionDirection(buildEpub(coverBody: body)), isNull);
    });
  });
}
