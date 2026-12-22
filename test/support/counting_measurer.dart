// Medidor que conta o trabalho de texto (Task 17): delega ao
// [FakeTextMeasurer] e soma as unidades UTF-16 medidas. O total é
// determinístico (independe da máquina), então serve de contador de trabalho
// para os testes de linearidade e de "termina depressa" — o tempo de parede
// fica só como guarda frouxa de travamento.
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// [FakeTextMeasurer] com contadores de chamadas e de unidades medidas.
final class CountingMeasurer implements TextMeasurer {
  /// Com [clock] e [microsPerChar] > 0, cada medição avança o relógio em
  /// `microsPerChar × caracteres` (como o [FakeTextMeasurer]): passos com
  /// orçamento em µs. Com o padrão 0, o relógio não anda.
  CountingMeasurer({FakeClock? clock, double microsPerChar = 0})
    : _inner = FakeTextMeasurer(clock: clock, microsPerChar: microsPerChar);

  final FakeTextMeasurer _inner;

  /// Unidades UTF-16 medidas em [layout] e [relayout] (o texto inteiro do
  /// parágrafo a cada chamada).
  int chars = 0;

  /// Chamadas de [layout] e [relayout].
  int calls = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    calls++;
    chars += spec.text.length;
    return _inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    calls++;
    chars += previous.lineAt(previous.lineCount - 1).end;
    return _inner.relayout(previous, width);
  }
}
