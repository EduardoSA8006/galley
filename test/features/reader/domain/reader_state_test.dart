import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';

void main() {
  test('resumePosition entra em ==, hashCode e copyWith', () {
    const p = DocumentPosition(1, 2, 3);
    const a = ReaderState(resumePosition: p);
    expect(a, isNot(const ReaderState()));
    expect(a.copyWith(clearResumePosition: true), const ReaderState());
    expect(const ReaderState().copyWith(resumePosition: p), a);
    expect(
      const ReaderState(resumePosition: DocumentPosition(1, 2, 3)).hashCode,
      a.hashCode,
    );
    // Mantido quando o copyWith não o menciona.
    expect(a.copyWith(progress: 0.5).resumePosition, p);
  });

  test('resumePosition: o href também conta no ==', () {
    const a = ReaderState(resumePosition: DocumentPosition(1, 2, 3, href: 'a'));
    const b = ReaderState(resumePosition: DocumentPosition(1, 2, 3, href: 'b'));
    expect(a, isNot(b));
  });

  test('toString mostra resumePosition', () {
    const a = ReaderState(resumePosition: DocumentPosition(1, 2, 3));
    expect(a.toString(), contains('retomar'));
  });

  group('resumeAlignment', () {
    const p = DocumentPosition(1, 2, 3);
    const a = ReaderState(resumePosition: p, resumeAlignment: 0.5);

    test('o padrão é 0', () {
      expect(ReaderState.initial.resumeAlignment, 0);
      expect(const ReaderState(resumePosition: p).resumeAlignment, 0);
    });

    test('conta no == e no hashCode', () {
      const top = ReaderState(resumePosition: p);
      expect(a, isNot(top));
      expect(a.hashCode, isNot(top.hashCode));
      // ignore: prefer_const_constructors
      final same = ReaderState(resumePosition: p, resumeAlignment: 0.5);
      expect(same, a);
      expect(same.hashCode, a.hashCode);
    });

    test('copyWith troca só ele, e o mantém sem menção', () {
      expect(
        const ReaderState(resumePosition: p).copyWith(resumeAlignment: 0.5),
        a,
      );
      expect(a.copyWith(resumeAlignment: 0).resumeAlignment, 0);
      expect(a.copyWith(progress: 0.5).resumeAlignment, 0.5);
    });

    test('sai junto com o resumePosition', () {
      expect(a.copyWith(clearResumePosition: true), const ReaderState());
      expect(
        a.copyWith(clearResumePosition: true, resumeAlignment: 0.3),
        const ReaderState(),
      );
    });

    test('toString o mostra só fora do topo', () {
      expect(a.toString(), contains('altura 0.5'));
      expect(
        const ReaderState(resumePosition: p).toString(),
        isNot(contains('altura')),
      );
    });
  });
}
