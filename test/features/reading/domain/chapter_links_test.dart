import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';

import '../../../support/notes_fixture.dart';

List<String> _codes(CollectingDiagnosticSink sink) => [
  for (final d in sink.diagnostics) d.code,
];

void main() {
  test('códigos novos da leitura', () {
    expect(
      DiagnosticCodes.readingLinkTargetMissing,
      'reading.linkTargetMissing',
    );
    expect(DiagnosticCodes.readingNoteUnresolved, 'reading.noteUnresolved');
    expect(DiagnosticCodes.readingNoteHeuristic, 'reading.noteHeuristic');
    expect(
      DiagnosticCodes.readingPositionOutOfText,
      'reading.positionOutOfText',
    );
  });

  group('linkPass', () {
    test('(a) aside semântico: chamadas semânticas e asides ocultos', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final sink = CollectingDiagnosticSink();
      final links = linkPass(tree, path: notesPath('cap1.xhtml'), sink: sink);

      // 2 chamadas + os 2 links de volta dentro dos asides.
      expect(links.entries, hasLength(4));
      final refs = links.entries.where((e) => e.semanticRef).toList();
      expect(refs, hasLength(2));
      expect([for (final e in refs) e.targetId], ['n1', 'n2']);
      expect([
        for (final e in refs) e.targetPath,
      ], everyElement(notesPath('cap1.xhtml')));
      expect(links.hiddenNotes, [
        book.byId('cap1.xhtml', 'n1'),
        book.byId('cap1.xhtml', 'n2'),
      ]);
      expect(sink.diagnostics, isEmpty);
    });

    test('entradas ordenadas, intervalo da subárvore e linkAt', () async {
      final book = await notesSemanticAside();
      final tree = book.tree('cap1.xhtml');
      final links = linkPass(tree, path: notesPath('cap1.xhtml'));
      final r1 = book.byId('cap1.xhtml', 'r1');
      final first = links.entries.first;
      expect(first.element, r1);
      expect(first.kind, LinkKind.internal);
      // `<a>` com um nó de texto: o intervalo acaba no nó seguinte.
      expect(first.subtreeEnd, r1 + 2);
      final elements = [for (final e in links.entries) e.element];
      expect(elements, [...elements]..sort());

      expect(links.linkAt(r1), same(first));
      expect(links.linkAt(r1 + 1), same(first));
      expect(links.linkAt(r1 + 2), isNull);
      expect(links.linkAt(0), isNull);
      expect(links.linkAt(tree.nodeCount - 1), isNull);
    });

    test('id num p dentro do aside esconde o aside', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a epub:type="noteref" href="#n1">1</a>.</p>'
            '<aside epub:type="footnote" id="a1"><p id="n1">A nota.</p>'
            '</aside>',
      });
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
      );
      expect(links.hiddenNotes, [book.byId('cap1.xhtml', 'a1')]);
    });

    test('aside com texto que nenhuma extração mostra fica no fluxo', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a epub:type="noteref" href="#n1">1</a>.</p>'
            '<aside epub:type="footnote"><p id="n1">A nota.</p>'
            '<p>Outra coisa, sem chamada.</p></aside>',
      });
      final sink = CollectingDiagnosticSink();
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
        sink: sink,
      );
      expect(links.hiddenNotes, isEmpty);
      expect(sink.diagnostics, isEmpty);
    });

    test(
      '(d) nota em outro arquivo: interna, sem ocultar, sem diagnóstico',
      () async {
        final book = await notesEpub2SeparateFile();
        final sink = CollectingDiagnosticSink();
        final links = linkPass(
          book.tree('cap1.xhtml'),
          path: notesPath('cap1.xhtml'),
          sink: sink,
        );
        final e = links.entries.first;
        expect(e.kind, LinkKind.internal);
        expect(e.targetPath, 'OEBPS/notas.xhtml');
        expect(e.targetId, 'n1');
        expect(e.semanticRef, isFalse);
        expect(links.hiddenNotes, isEmpty);
        expect(sink.diagnostics, isEmpty);

        // E as voltas de notas.xhtml para cap1 não são validadas aqui.
        final back = CollectingDiagnosticSink();
        final notes = linkPass(
          book.tree('notas.xhtml'),
          path: notesPath('notas.xhtml'),
          sink: back,
        );
        expect(notes.entries.single.targetPath, 'OEBPS/cap1.xhtml');
        expect(notes.entries.single.targetId, 'r1');
        expect(back.diagnostics, isEmpty);
      },
    );

    test('(c) EPUB 2 no mesmo arquivo: sem diagnóstico, nada oculto', () async {
      final book = await notesEpub2SameFile();
      final sink = CollectingDiagnosticSink();
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
        sink: sink,
      );
      expect(links.entries, hasLength(3));
      expect(links.hiddenNotes, isEmpty);
      expect(sink.diagnostics, isEmpty);
    });

    test('(e) link externo vira Uri', () async {
      final book = await notesRichContent();
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
      );
      final external = links.entries.where((e) => e.kind == LinkKind.external);
      expect(external.single.external, Uri.parse('http://x'));
      expect(external.single.targetPath, isNull);
      expect(links.hiddenNotes, [book.byId('cap1.xhtml', 'n1')]);
    });

    test('href="#nada" três vezes → um linkTargetMissing', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p><a href="#nada">a</a> <a href="#nada">b</a> '
            '<a href="#nada">c</a></p>',
      });
      final tree = book.tree('cap1.xhtml');
      final sink = CollectingDiagnosticSink();
      final links = linkPass(tree, path: notesPath('cap1.xhtml'), sink: sink);
      expect(links.entries, hasLength(3));
      final d = sink.diagnostics.single;
      expect(d.code, DiagnosticCodes.readingLinkTargetMissing);
      expect(d.severity, DiagnosticSeverity.warning);
      expect(nodeOfLocation(d.location), links.entries.first.element);
      expect(d.location, startsWith(notesPath('cap1.xhtml')));
    });

    test(
      'noteref para #nada → um noteUnresolved, sem linkTargetMissing',
      () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<p><a epub:type="noteref" href="#nada">1</a>'
              '<a role="doc-noteref" href="#nada">2</a></p>',
        });
        final sink = CollectingDiagnosticSink();
        linkPass(
          book.tree('cap1.xhtml'),
          path: notesPath('cap1.xhtml'),
          sink: sink,
        );
        expect(_codes(sink), [DiagnosticCodes.readingNoteUnresolved]);
      },
    );

    test('nota só com o número e ↩ → fora, um noteUnresolved', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
            '<aside epub:type="footnote" id="n1"><p><a href="#r1">1</a> '
            '<a href="#r1">↩</a></p></aside>',
      });
      final sink = CollectingDiagnosticSink();
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
        sink: sink,
      );
      expect(links.hiddenNotes, isEmpty);
      expect(_codes(sink), [DiagnosticCodes.readingNoteUnresolved]);
    });

    test(
      'alvo com marca de rodapé e chamada comum também é ocultado',
      () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<p>Texto<sup><a href="#n1">1</a></sup>.</p>'
              '<div epub:type="footnote" id="n1"><p>A nota.</p></div>',
        });
        final links = linkPass(
          book.tree('cap1.xhtml'),
          path: notesPath('cap1.xhtml'),
        );
        expect(links.hiddenNotes, [book.byId('cap1.xhtml', 'n1')]);
      },
    );

    test('nota de fim no mesmo arquivo fica no fluxo', () async {
      final book = await notesBook({
        'cap1.xhtml':
            '<p>Texto<a epub:type="noteref" href="#e1">1</a>.</p>'
            '<section epub:type="endnotes"><ol>'
            '<li id="e1" epub:type="endnote">A nota de fim.</li></ol>'
            '</section>',
      });
      final sink = CollectingDiagnosticSink();
      final links = linkPass(
        book.tree('cap1.xhtml'),
        path: notesPath('cap1.xhtml'),
        sink: sink,
      );
      expect(links.hiddenNotes, isEmpty);
      expect(sink.diagnostics, isEmpty);
    });

    group('notas hostis', () {
      test('aside que aponta para si mesmo fica no fluxo', () async {
        final book = await notesBook({
          'cap1.xhtml':
              '<p>Texto.</p>'
              '<aside epub:type="footnote" id="n9"><p>Nota '
              '<a epub:type="noteref" href="#n9">9</a>.</p></aside>',
        });
        final sink = CollectingDiagnosticSink();
        final links = linkPass(
          book.tree('cap1.xhtml'),
          path: notesPath('cap1.xhtml'),
          sink: sink,
        );
        expect(links.hiddenNotes, isEmpty);
        expect(sink.diagnostics, isEmpty);
      });

      test(
        'aside semântico com o capítulo inteiro entra, todos os blocos',
        () async {
          final paragraphs = [
            for (var i = 0; i < 30; i++)
              '<p>Parágrafo $i, longo o bastante para somar muito texto.</p>',
          ];
          final book = await notesBook({
            'cap1.xhtml':
                '<p>Texto<a epub:type="noteref" href="#n1">1</a>.</p>'
                '<aside epub:type="footnote" id="n1">${paragraphs.join()}'
                '</aside>',
          });
          final tree = book.tree('cap1.xhtml');
          final n1 = book.byId('cap1.xhtml', 'n1');
          expect(
            tree.text.length,
            greaterThan(1500),
            reason: 'o aside precisa passar de 1.500 caracteres',
          );
          final links = linkPass(tree, path: notesPath('cap1.xhtml'));
          expect(links.hiddenNotes, [n1]);
        },
      );

      test(
        'duas chamadas para o mesmo alvo: duas entradas, alvo uma vez',
        () async {
          final book = await notesBook({
            'cap1.xhtml':
                '<p>A<a epub:type="noteref" href="#n1">1</a> e '
                'B<a epub:type="noteref" href="#n1">1</a>.</p>'
                '<aside epub:type="footnote" id="n1"><p>A nota.</p></aside>',
          });
          final links = linkPass(
            book.tree('cap1.xhtml'),
            path: notesPath('cap1.xhtml'),
          );
          expect(links.entries, hasLength(2));
          expect(links.hiddenNotes, [book.byId('cap1.xhtml', 'n1')]);
        },
      );

      test(
        'href que escapa da raiz → linkTargetMissing, sem entrada',
        () async {
          final book = await notesBook({
            'cap1.xhtml': '<p><a href="../../fora.xhtml">x</a></p>',
          });
          final sink = CollectingDiagnosticSink();
          final links = linkPass(
            book.tree('cap1.xhtml'),
            path: notesPath('cap1.xhtml'),
            sink: sink,
          );
          expect(links.entries, isEmpty);
          expect(_codes(sink), [DiagnosticCodes.readingLinkTargetMissing]);
        },
      );
    });
  });
}
