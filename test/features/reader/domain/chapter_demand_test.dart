import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/domain/chapter_demand.dart';

void main() {
  List<ChapterDemand> at(
    double top,
    double v, {
    double? wd,
    double end = 20000,
    int count = 3,
  }) => chapterDemands(
    top: top,
    viewportExtent: 700,
    velocity: v,
    spine: 1,
    chapterStart: 10000,
    chapterEnd: end,
    chapterCount: count,
    laidOut: (_) => false,
    windowDeadline: wd,
  );

  group('chapterDemands', () {
    test('em repouso: o vizinho a ≤ 3 telas da borda, de fundo', () {
      // A 1.800 da borda (≤ 2.100).
      expect(at(17500, 0), [(spine: 2, urgent: false, beforeWindow: false)]);
      // A 500 do início.
      expect(at(10500, 0), [(spine: 0, urgent: false, beforeWindow: false)]);
      // Longe das duas bordas (controle).
      expect(at(14000, 0), isEmpty);
    });

    test('indo em direção à borda: urgente quando d ≤ |v| × 0,7', () {
      // d 5.000 ≤ 5.600.
      expect(at(14300, 8000), [(spine: 2, urgent: true, beforeWindow: false)]);
      // d 6.000 > 5.600.
      expect(at(13300, 8000), isEmpty);
      // Para trás: o anterior, com d = top − início.
      expect(at(11000, -8000), [(spine: 0, urgent: true, beforeWindow: false)]);
      // Para trás, longe do início (controle).
      expect(at(17000, -8000), isEmpty);
    });

    test('antes da janela só com o prazo mais cedo; empate → janela', () {
      // 800 / 8.000 = 0,1 < 0,2.
      expect(at(18500, 8000, wd: 0.2).single.beforeWindow, isTrue);
      expect(at(18500, 8000, wd: 0.1).single.beforeWindow, isFalse);
      // Janela pronta (null): nunca antes dela.
      expect(at(18500, 8000).single.beforeWindow, isFalse);
    });

    // Revisão da 6.2 (m1): num arraste lento perto da borda, a demanda de
    // fundo não cai (o capítulo pela metade não é solto); só a 3 telas.
    test('histerese: em movimento, o vizinho a ≤ 3 telas continua de '
        'fundo', () {
      // d 1.800 > 500 × 0,7: não é urgente, mas fica de fundo.
      expect(at(17500, 500), [(spine: 2, urgent: false, beforeWindow: false)]);
      // Afastando-se da borda, ainda a ≤ 3 telas: fica.
      expect(at(17500, -500), [(spine: 2, urgent: false, beforeWindow: false)]);
      expect(at(10500, 500), [(spine: 0, urgent: false, beforeWindow: false)]);
      // Afastou-se mais de 3 telas: cai (controle).
      expect(at(17000, -500), isEmpty);
      // Urgente e de fundo no mesmo capítulo: só o urgente.
      expect(at(18500, 8000), [(spine: 2, urgent: true, beforeWindow: false)]);
    });

    test('nunca um capítulo já posto nem fora do livro', () {
      List<ChapterDemand> laid(double top, double v, bool Function(int) f) =>
          chapterDemands(
            top: top,
            viewportExtent: 700,
            velocity: v,
            spine: 1,
            chapterStart: 10000,
            chapterEnd: 20000,
            chapterCount: 3,
            laidOut: f,
          );
      expect(laid(17500, 0, (s) => s == 2), isEmpty);
      expect(laid(14300, 8000, (s) => s == 2), isEmpty);
      expect(laid(11000, -8000, (s) => s == 0), isEmpty);
      // O último capítulo não tem seguinte.
      expect(at(17500, 0, count: 2), isEmpty);
    });
  });

  // Review Focus 7: com capítulos mais curtos que a tela, a vista cobre
  // vários; cada capítulo sai uma vez só no relatório.
  group('chapterDemandsInView', () {
    // 20 capítulos de 300 px; a vista de 700 px.
    double startOf(int c) => c * 300.0;
    double endOf(int c) => (c + 1) * 300.0;

    List<ChapterDemand> view(double top, double v, {Set<int> laid = const {}}) {
      final first = top ~/ 300;
      final last = ((top + 700 - 1e-6) ~/ 300).clamp(0, 19);
      return chapterDemandsInView(
        top: top,
        viewportExtent: 700,
        velocity: v,
        firstSpine: first,
        lastSpine: last,
        startOf: startOf,
        endOf: endOf,
        chapterCount: 20,
        laidOut: laid.contains,
      );
    }

    for (final v in const [0.0, 8000.0, -8000.0, 2000.0]) {
      test('capítulos de 300 px a $v px/s: nenhum spine repetido', () {
        for (var top = 0.0; top <= 5000; top += 37) {
          final out = view(top, v);
          final spines = [for (final d in out) d.spine];
          expect(spines.toSet(), hasLength(spines.length), reason: '$top');
          expect(out.length, lessThanOrEqualTo(kMaxChapterDemands));
        }
      });
    }

    test('os do meio da vista ainda não postos são pedidos, urgentes '
        'primeiro, no sentido do movimento', () {
      // Topo em 3.000 (capítulo 10), pé em 3.700 (capítulo 12).
      expect(view(3000, 8000), [
        (spine: 11, urgent: true, beforeWindow: false),
        (spine: 12, urgent: true, beforeWindow: false),
      ]);
      // O do topo (10) ainda não posto fica de fundo depois (histerese de
      // 3 telas).
      expect(view(3000, 8000, laid: {11, 12}), [
        (spine: 13, urgent: true, beforeWindow: false),
        (spine: 10, urgent: false, beforeWindow: false),
      ]);
      expect(view(3000, -8000, laid: {10, 11, 12}), [
        (spine: 9, urgent: true, beforeWindow: false),
        (spine: 13, urgent: false, beforeWindow: false),
      ]);
      // Repouso: todos de fundo, no máximo 2.
      final rest = view(3000, 0, laid: {10, 11, 12});
      expect(rest, [
        (spine: 13, urgent: false, beforeWindow: false),
        (spine: 9, urgent: false, beforeWindow: false),
      ]);
    });

    test('capítulo longo: igual a chapterDemands', () {
      expect(
        chapterDemandsInView(
          top: 14300,
          viewportExtent: 700,
          velocity: 8000,
          firstSpine: 1,
          lastSpine: 1,
          startOf: (_) => 10000,
          endOf: (_) => 20000,
          chapterCount: 3,
          laidOut: (_) => false,
        ),
        at(14300, 8000),
      );
    });
  });
}
