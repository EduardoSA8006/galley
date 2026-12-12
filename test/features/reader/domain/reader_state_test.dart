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
}
