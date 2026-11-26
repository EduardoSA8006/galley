// Conservação de elementos (Task 21) nos livros `hm/*` do corpus público:
// cada documento do spine, paginado com o medidor falso em duas larguras,
// não perde nada visível.
//
// Os livros são lidos direto de `corpus/handmade/<livro>/` (os mesmos
// arquivos que `buildHandmadeCorpus` do benchmark empacota; a lista é a de
// `kHandmadeSpineBooks`, sem os `malformed-*`). O spine de cada livro é a
// ordem dos `.xhtml` do diretório; as folhas ligadas são lidas do disco.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/style_fixture.dart' show checkedMatch, checkedStyle;

/// Os livros `hm/*` bem formados (espelho de `kHandmadeSpineBooks`).
const List<String> _books = [
  'typography',
  'publisher-css',
  'tables',
  'notes',
  'images',
  'cjk',
  'rtl-bidi',
  'fonts-idpf',
  'fonts-adobe',
  'epub2-ncx',
];

/// Falhas reais já conhecidas (relatório da Task 21), por documento: o
/// texto dentro de `vertical-align` (`sup`, `sub`, chamada de nota) e a
/// base de `ruby` são pintados num parágrafo à parte e ficam sem
/// `PositionSpan` (o SP7 não os mapeia). O teste falha se aparecer outra
/// falha **ou** se uma destas sumir (então tire-a daqui).
const Map<String, Set<(ConservationKind, int)>> _known = {
  'typography/cap1.xhtml': {
    (ConservationKind.textHole, 30), // H<sub>2</sub>O
    (ConservationKind.textHole, 33), // x<sup>2</sup>
  },
  'notes/cap1.xhtml': {
    (ConservationKind.textHole, 21), // a.noteref (vertical-align: super)
    (ConservationKind.textHole, 24),
    (ConservationKind.textHole, 30),
  },
  'cjk/cap1.xhtml': {
    (ConservationKind.textHole, 24), // <ruby>微笑<rt>ほほえ</rt></ruby>
  },
};

Directory _corpusRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory('${dir.path}/corpus/handmade');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('corpus/handmade não encontrado');
    }
    dir = parent;
  }
}

void main() {
  final root = _corpusRoot();
  for (final book in _books) {
    test('hm/$book: nada visível some do layout', () {
      final dir = Directory('${root.path}/$book');
      final chapters =
          dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.xhtml'))
              .map((f) => f.uri.pathSegments.last)
              .toList()
            ..sort();
      expect(chapters, isNotEmpty);
      final context = BookStyleContext(
        resolve: (path) {
          final f = File('${root.path}/$path');
          return f.existsSync()
              ? Uint8List.fromList(f.readAsBytesSync())
              : null;
        },
        bookKey: 'hm/$book',
      );
      final failures = <String>[];
      for (final name in chapters) {
        final path = '$book/$name';
        final document = parseDocumentBytes(
          File('${root.path}/$path').readAsBytesSync(),
          path: path,
        );
        final styled = checkedStyle(
          restyle(
            checkedMatch(
              matchDocument(context, document, kLayoutTestEnvironment),
            ),
            ReaderPreferences.none,
          ),
        );
        for (final width in const [kTestContentWidth, 240.0]) {
          final out = paginate(document, styled, width: width);
          final report = checkConservation(
            tree: document.tree,
            styled: styled,
            pages: out.pages,
            diagnostics: out.diagnostics,
            documentPath: document.path,
          );
          expect(report.generatedChecked, isTrue);
          final known = _known[path] ?? const {};
          final got = {for (final v in report.violations) (v.kind, v.node)};
          final fresh = report.violations
              .where((v) => !known.contains((v.kind, v.node)))
              .toList();
          if (fresh.isNotEmpty) {
            failures.add('$path @ $width: ${fresh.join('; ')}');
          }
          final fixed = known.difference(got);
          if (fixed.isNotEmpty) {
            failures.add('$path @ $width: conhecidas que sumiram $fixed');
          }
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }
}
