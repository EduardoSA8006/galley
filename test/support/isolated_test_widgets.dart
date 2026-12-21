/// `testWidgets` que não deixa a semântica ligada para o teste seguinte.
///
/// O do `flutter_test` liga a semântica antes do corpo e só a descarta
/// depois dele, fora do `finally`: se o corpo lança, o `SemanticsHandle`
/// fica vivo e a semântica segue ligada no resto do arquivo. Um caso que
/// conta quadros sem semântica falhava então por causa de outro.
library;

import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:flutter_test/flutter_test.dart' show Timeout, WidgetTester;

/// Como o `testWidgets` do `flutter_test` (também com a semântica ligada
/// por padrão), com o descarte dela garantido quando [callback] lança. Para
/// usar no arquivo inteiro, esconda o original no import (`hide
/// testWidgets`) e importe este no lugar.
void testWidgets(
  String description,
  Future<void> Function(WidgetTester tester) callback, {
  bool semanticsEnabled = true,
  Timeout? timeout,
}) {
  ft.testWidgets(description, semanticsEnabled: false, timeout: timeout, (
    tester,
  ) async {
    final semantics = semanticsEnabled ? tester.ensureSemantics() : null;
    try {
      await callback(tester);
    } finally {
      semantics?.dispose();
    }
  });
}
