import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/style_fixture.dart';

const CssKeyword _none = CssKeyword(CssKeywords.none);

const String _path = 'OEBPS/cap1.xhtml';

ParsedDocument _document(String body, {String css = ''}) => parseDocumentBytes(
  Uint8List.fromList(
    utf8.encode(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml"'
      ' xmlns:epub="http://www.idpf.org/2007/ops">'
      '<head><title>n</title><style>$css</style></head>'
      '<body>$body</body></html>',
    ),
  ),
  path: _path,
);

/// Casamento do documento com a folha padrão real e as notas ocultas do
/// `linkPass` (o caminho da produção).
MatchedDocument _match(ParsedDocument document) => checkedMatch(
  matchDocument(
    BookStyleContext(resolve: (_) => null, bookKey: 'notas'),
    document,
    testEnvironment,
    hiddenNodes: linkPass(document.tree, path: document.path).hiddenNotes,
  ),
);

CssValue? _display(StyledDocument s, int element) =>
    styleOfElement(s, element)[PropertyId.display];

int _byId(ParsedDocument d, String id) => d.tree.elementById(id)!;

const String _footnote =
    '<p>Texto<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
    '<aside epub:type="footnote" id="n1"><p>1. A nota.</p></aside>'
    '<p id="depois">Depois.</p>';

void main() {
  group('notas de rodapé semânticas referidas no mesmo arquivo', () {
    test('aside footnote com chamada → display: none', () {
      final d = _document(_footnote);
      final matched = _match(d);
      expect(matched.hiddenNodes, [_byId(d, 'n1')]);
      final s = restyleChecked(matched, ReaderPreferences.none);
      expect(_display(s, _byId(d, 'n1')), _none);
      // O resto fica como a folha manda.
      expect(
        _display(s, _byId(d, 'depois')),
        const CssKeyword(CssKeywords.block),
      );
    });

    test('display: block !important da editora → none', () {
      final d = _document(
        _footnote,
        css: 'aside { display: block !important }',
      );
      final s = restyleChecked(_match(d), ReaderPreferences.none);
      expect(_display(s, _byId(d, 'n1')), _none);
    });

    test('vale entre restyles (preferências e tema)', () {
      final d = _document(_footnote);
      final matched = _match(d);
      for (final prefs in [
        ReaderPreferences.none,
        const ReaderPreferences(
          fontSize: Preference(1.5, policy: PreferencePolicy.force),
          theme: Preference(
            ReaderTheme(
              background: 0xFF101010,
              text: 0xFFEEEEEE,
              link: 0xFF80B0FF,
            ),
          ),
        ),
        ReaderPreferences.none,
      ]) {
        final s = restyleChecked(matched, prefs);
        expect(_display(s, _byId(d, 'n1')), _none, reason: '$prefs');
      }
    });

    test('estilos de reserva do guardRestyle também escondem', () {
      final d = _document(_footnote);
      final s = guardRestyle(_match(d), () => throw StateError('bug'));
      expect(s.internalError, 'StateError');
      expect(_display(s, _byId(d, 'n1')), _none);
    });

    test('sem hiddenNodes: vazio e o display da folha', () {
      final d = _document(_footnote);
      final matched = checkedMatch(
        matchDocument(
          BookStyleContext(resolve: (_) => null, bookKey: 'notas'),
          d,
          testEnvironment,
        ),
      );
      expect(matched.hiddenNodes, isEmpty);
      final s = restyleChecked(matched, ReaderPreferences.none);
      expect(_display(s, _byId(d, 'n1')), const CssKeyword(CssKeywords.block));
    });
  });

  group('ficam no fluxo com o display da folha', () {
    test('endnote referida no mesmo arquivo', () {
      final d = _document(
        '<p>Texto<a epub:type="noteref" href="#e1" id="r1">1</a>.</p>'
        '<ol><li epub:type="endnote" id="e1"><p>A nota de fim.</p></li></ol>',
      );
      final matched = _match(d);
      expect(matched.hiddenNodes, isEmpty);
      final s = restyleChecked(matched, ReaderPreferences.none);
      expect(
        _display(s, _byId(d, 'e1')),
        const CssKeyword(CssKeywords.listItem),
      );
    });

    test('nota heurística (EPUB 2, sup + p)', () {
      final d = _document(
        '<p>Texto<sup><a href="#n1" id="r1">1</a></sup> mais.</p>'
        '<p>Outro parágrafo.</p>'
        '<p id="n1"><a href="#r1">1</a> Texto da nota.</p>',
      );
      final matched = _match(d);
      expect(matched.hiddenNodes, isEmpty);
      final s = restyleChecked(matched, ReaderPreferences.none);
      expect(_display(s, _byId(d, 'n1')), const CssKeyword(CssKeywords.block));
    });

    test('nota de rodapé referida de outro arquivo', () {
      final d = _document(
        '<h1>Notas</h1>'
        '<aside epub:type="footnote" id="n1"><p>1. A nota. '
        '<a href="cap0.xhtml#r1">Voltar</a></p></aside>',
      );
      final matched = _match(d);
      expect(matched.hiddenNodes, isEmpty);
      final s = restyleChecked(matched, ReaderPreferences.none);
      expect(_display(s, _byId(d, 'n1')), const CssKeyword(CssKeywords.block));
    });
  });
}
