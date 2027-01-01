import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/saved_position.dart';

void main() {
  const spine = ['a.xhtml', 'b.xhtml', 'c.xhtml'];

  late CollectingDiagnosticSink sink;
  setUp(() => sink = CollectingDiagnosticSink());

  void expectMismatch(int count) {
    expect(sink.diagnostics, hasLength(count));
    for (final d in sink.diagnostics) {
      expect(d.code, DiagnosticCodes.readerPositionMismatch);
    }
  }

  test('href achado: usa aquele índice, com nó e deslocamento', () {
    final r = resolveSavedPosition(
      const DocumentPosition(0, 9, 4, href: 'b.xhtml'),
      spine,
      sink: sink,
    );
    expect(r.position, const DocumentPosition(1, 9, 4));
    expect(r.position.href, 'b.xhtml');
    expect(r.exact, isTrue);
    expectMismatch(0);
  });

  test('href ausente no livro: índice limitado, início, 1 diagnóstico', () {
    final r = resolveSavedPosition(
      const DocumentPosition(7, 9, 4, href: 'x.xhtml'),
      spine,
      sink: sink,
    );
    expect(r.position, const DocumentPosition(2, 0, 0));
    expect(r.position.href, 'c.xhtml');
    expect(r.exact, isFalse);
    expectMismatch(1);
  });

  test('href ausente no livro com índice válido: início do capítulo', () {
    final r = resolveSavedPosition(
      const DocumentPosition(1, 9, 4, href: 'x.xhtml'),
      spine,
      sink: sink,
    );
    expect(r.position, const DocumentPosition(1, 0, 0));
    expectMismatch(1);
  });

  test('sem href, índice válido: mantém nó e deslocamento', () {
    final r = resolveSavedPosition(
      const DocumentPosition(1, 9, 4),
      spine,
      sink: sink,
    );
    expect(r.position, const DocumentPosition(1, 9, 4));
    expect(r.position.href, 'b.xhtml');
    expect(r.exact, isTrue);
    expectMismatch(0);
  });

  test('sem href, índice fora do intervalo: início do mais próximo', () {
    final low = resolveSavedPosition(
      const DocumentPosition(-3, 9, 4),
      spine,
      sink: sink,
    );
    expect(low.position, const DocumentPosition(0, 0, 0));
    expect(low.exact, isFalse);
    expectMismatch(1);

    final high = resolveSavedPosition(
      const DocumentPosition(9, 9, 4),
      spine,
      sink: sink,
    );
    expect(high.position, const DocumentPosition(2, 0, 0));
    expectMismatch(2);
  });

  test('spine vazio: (0, 0, 0)', () {
    final r = resolveSavedPosition(const DocumentPosition(2, 3, 1), const []);
    expect(r.position, const DocumentPosition(0, 0, 0));
    expect(r.position.href, isNull);
    expect(r.exact, isFalse);
  });

  test('Task 25: nó ou deslocamento negativo (com ou sem href): início do '
      'capítulo, 1 diagnóstico cada', () {
    final cases = [
      const DocumentPosition(1, -1, 4),
      const DocumentPosition(1, 3, -2),
      const DocumentPosition(0, -5, 0, href: 'b.xhtml'),
    ];
    for (final (i, saved) in cases.indexed) {
      final r = resolveSavedPosition(saved, spine, sink: sink);
      expect(r.position, const DocumentPosition(1, 0, 0), reason: '$saved');
      expect(r.position.href, 'b.xhtml');
      expect(r.exact, isFalse);
      expectMismatch(i + 1);
    }
  });

  test('arquivo repetido no spine: o item salvo, se é dele; senão, o '
      'primeiro com o href', () {
    const twice = ['a.xhtml', 'b.xhtml', 'a.xhtml'];
    for (final (saved, index) in [(2, 2), (0, 0), (1, 0), (9, 0), (-1, 0)]) {
      final r = resolveSavedPosition(
        DocumentPosition(saved, 9, 4, href: 'a.xhtml'),
        twice,
        sink: sink,
      );
      expect(r.position, DocumentPosition(index, 9, 4), reason: '$saved');
      expect(r.position.href, 'a.xhtml');
      expect(r.exact, isTrue);
    }
    expectMismatch(0);
    // Nó negativo: o início do item salvo, não do primeiro.
    final r = resolveSavedPosition(
      const DocumentPosition(2, -1, 0, href: 'a.xhtml'),
      twice,
      sink: sink,
    );
    expect(r.position, const DocumentPosition(2, 0, 0));
    expectMismatch(1);
  });

  test('sink é opcional', () {
    expect(
      resolveSavedPosition(const DocumentPosition(5, 1, 1), spine).exact,
      isFalse,
    );
  });

  group('spineIndexOf (#39)', () {
    int? at(int i, [String? href, List<String> hrefs = spine]) =>
        spineIndexOf(DocumentPosition(i, 0, 0, href: href), hrefs);

    test('o href vence o índice, também fora do livro', () {
      expect(at(0, 'c.xhtml'), 2);
      expect(at(9, 'b.xhtml'), 1);
      expect(at(-1, 'a.xhtml'), 0);
    });

    test('sem href, o índice; fora do livro ou href desconhecido, null', () {
      expect(at(2), 2);
      expect(at(3), isNull);
      expect(at(-1), isNull);
      expect(at(1, 'x.xhtml'), isNull);
      expect(at(1, ''), isNull);
      expect(at(0, null, const []), isNull);
      expect(at(0, 'a.xhtml', const []), isNull);
    });

    test('arquivo repetido no spine: o índice da posição, se é dele; senão, '
        'o primeiro', () {
      const twice = ['a.xhtml', 'b.xhtml', 'a.xhtml'];
      expect(at(2, 'a.xhtml', twice), 2);
      expect(at(0, 'a.xhtml', twice), 0);
      expect(at(1, 'a.xhtml', twice), 0);
    });
  });
}
