import 'dart:convert';

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/stats/claims.dart';
import 'package:galley_bench_readers/src/stats/comparison.dart';
import 'package:test/test.dart';

const stats = StatsSpec(
  resamples: 2000,
  seed: 20261204,
  marginHi: 1.10,
  marginLo: 0.91,
  day2Rule: 'scale-by-deviation',
);

final margin = MarginSpec.fromStats(stats, droppedPp: 1.0);

const galley100 = <double>[98, 99, 100, 101, 102, 100, 99, 101, 98, 102];

/// Comparação real com o concorrente [k] vezes o Galley.
CellComparison vs(double k) => compareCell(
  galley100,
  [for (final x in galley100) x * k],
  stats,
  margin: margin,
);

final better3 = vs(3);
final better19 = vs(1.9);
final none = vs(1.05);
final worse = vs(0.5);

/// Taxas de quadros perdidos (pontos percentuais por execução).
final rateBetter = compareRateCell(
  List<double>.filled(10, 0),
  const [4.8, 5.1, 5.0, 4.9, 5.2, 5.0, 4.7, 5.3, 5.0, 4.9],
  stats,
  margin: margin,
);
final rateNone = compareRateCell(
  const [0.2, 0.1, 0.3, 0.2, 0.2, 0.1, 0.3, 0.2, 0.2, 0.2],
  const [0.8, 0.7, 0.9, 0.8, 0.8, 0.7, 0.9, 0.8, 0.8, 0.8],
  stats,
  margin: margin,
);

const mb = 1000000;

List<String> pts(List<Claim> cs) => [for (final c in cs) c.pt];

Matcher anyPt(Object m) => anyElement(m);

void main() {
  test('pré-condições dos dados sintéticos', () {
    expect(better3.verdict, Verdict.galleyBetter);
    expect(better3.factor, greaterThanOrEqualTo(2));
    expect(better19.verdict, Verdict.galleyBetter);
    expect(better19.factor, 1.8);
    expect(none.verdict, Verdict.noClearDifference);
    expect(worse.verdict, Verdict.galleyWorse);
    expect(rateBetter.verdict, Verdict.galleyBetter);
    expect(rateNone.verdict, Verdict.noClearDifference);
  });

  test('métricas fora da lista não geram frase', () {
    final cells = {
      const CellKey(Scenario.c, 'turn-settle', 'large', 'x'): better3,
      const CellKey(Scenario.a, 'am-start-total', 'large', 'x'): better3,
      const CellKey(Scenario.a, 'open-cold-first-ink', 'large', 'x'): better3,
    };
    expect(allowedClaims(cells, const {}, competitors: ['x']), isEmpty);
  });

  test('frase por concorrente e livro com o fator e a lista de condições', () {
    final cells = {
      const CellKey(
        Scenario.a,
        'open-cold-text-stable',
        'large',
        'flutter_epub_viewer',
      ): better3,
    };
    final cs = allowedClaims(
      cells,
      const {},
      competitors: ['flutter_epub_viewer'],
    );
    final f = better3.factor!;
    final fPt = f.toStringAsFixed(1).replaceAll('.', ',');
    final fEn = f.toStringAsFixed(1);
    final c = cs.firstWhere((c) => !c.id.endsWith(':varias-vezes'));
    expect(
      c.pt,
      'Abre o livro large pelo menos $fPt× mais rápido que o '
      'flutter_epub_viewer',
    );
    expect(
      c.en,
      'Opens the large book at least $fEn× faster than flutter_epub_viewer',
    );
    expect(c.scenario, Scenario.a);
    expect(c.metric, 'open-cold-text-stable');
    expect(c.ci!.lower, better3.ci!.lower);
    expect(c.cells, hasLength(1));
    expect(c.conditions, isNotEmpty);
    // Fator ≥ 2: também a frase de "várias vezes".
    expect(pts(cs), anyPt(contains('várias vezes')));
    expect([for (final c in cs) c.en], anyElement(contains('several times')));
  });

  test('fator 1,8 → sem "várias vezes"', () {
    final cells = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'):
          better19,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x']);
    expect(pts(cs), [contains('1,8×')]);
    expect(pts(cs), everyElement(isNot(contains('várias vezes'))));
  });

  test('"abrir livros" só com margem em small e large', () {
    final onlyLarge = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'small', 'x'): none,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'): better3,
    };
    final a = allowedClaims(onlyLarge, const {}, competitors: ['x']);
    expect(pts(a), everyElement(isNot(contains('Abre livros'))));
    expect(pts(a), anyPt(contains('Abre o livro large')));

    final both = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'small', 'x'):
          better19,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'): better3,
    };
    final b = allowedClaims(both, const {}, competitors: ['x']);
    // Fator do mais fraco dos dois livros.
    expect(pts(b), anyPt(startsWith('Abre livros pelo menos 1,8×')));
  });

  test('contra 2 de 3 concorrentes → cita os 2 nomes, sem "os leitores '
      'existentes"', () {
    final cells = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'): better3,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'y'):
          better19,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'z'): none,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x', 'y', 'z']);
    expect(pts(cs), everyElement(isNot(contains('leitores existentes'))));
    expect(pts(cs), anyPt(allOf(contains('o x'), contains('o y'))));
    expect(pts(cs), everyElement(isNot(contains('o z'))));
  });

  test('contra todos os medidos → "os leitores existentes"; notApplicable '
      'conta como ausente', () {
    final cells = {
      const CellKey(Scenario.c, 'turn-response', 'large', 'x'): better3,
      const CellKey(Scenario.c, 'turn-response', 'large', 'y'): better19,
      const CellKey(Scenario.c, 'turn-response', 'large', 'epub_view'):
          CellComparison.unavailable(Verdict.notApplicable),
    };
    final cs = allowedClaims(
      cells,
      const {},
      competitors: ['x', 'y', 'epub_view'],
    );
    final general = cs.where((c) => c.pt.contains('leitores existentes'));
    expect(general, isNotEmpty);
    expect(general.first.pt, contains('x'));
    expect(general.first.pt, contains('y'));
    expect(general.first.pt, isNot(contains('epub_view')));
    expect(general.first.pt, contains('1,8×'));
    expect(general.first.cells, hasLength(2));
  });

  test('concorrente sem célula bloqueia "os leitores existentes" (só '
      'notApplicable explícito conta como ausente)', () {
    final cells = {
      const CellKey(Scenario.c, 'turn-response', 'large', 'x'): better3,
      const CellKey(Scenario.c, 'turn-response', 'large', 'y'): better19,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x', 'y', 'z']);
    expect(pts(cs), everyElement(isNot(contains('leitores existentes'))));
    // A frase que cita os nomes continua.
    expect(pts(cs), anyPt(allOf(contains('o x'), contains('o y'))));

    final books = {
      for (final b in ['small', 'large'])
        for (final c in ['x', 'y'])
          CellKey(Scenario.a, 'open-cold-text-stable', b, c): better3,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'small', 'z'): better3,
    };
    final bs = allowedClaims(books, const {}, competitors: ['x', 'y', 'z']);
    expect(
      pts(bs).where((p) => p.startsWith('Abre livros')),
      everyElement(isNot(contains('leitores existentes'))),
    );
    expect(pts(bs), anyPt(startsWith('Abre livros')));
  });

  test('um concorrente failed no ar → sem frase geral do ar; as por '
      'concorrente continuam', () {
    final cells = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'ar', 'x'): better3,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'ar', 'y'): better3,
      const CellKey(Scenario.a, 'open-cold-text-stable', 'ar', 'z'):
          CellComparison.unavailable(Verdict.failed),
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x', 'y', 'z']);
    expect(pts(cs), everyElement(isNot(contains('leitores existentes'))));
    expect(pts(cs), anyPt(contains('que o x')));
    expect(pts(cs), anyPt(contains('que o y')));
  });

  test('quadros perdidos com um leitor notComparable → nenhuma frase dele e '
      'nenhuma geral', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'): rateBetter,
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'y'):
          CellComparison.unavailable(Verdict.notComparable),
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x', 'y']);
    expect(pts(cs), everyElement(isNot(contains('leitores existentes'))));
    expect(pts(cs), everyElement(isNot(contains(' y'))));
    expect(pts(cs), anyPt(contains('no x')));
  });

  test('quadros perdidos: frase com valores absolutos, sem "N×" nem "várias '
      'vezes"', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'): rateBetter,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x']);
    expect(pts(cs), [
      'Quadros perdidos nas viradas do livro large: 0,0% no Galley contra '
          '5,0% no x',
    ]);
    expect(
      cs.single.en,
      'Dropped frames during page turns in the large book: 0.0% in Galley vs '
      '5.0% in x',
    );
    expect(cs.single.ratio, isNull);
    expect(cs.single.ci, isNull);
    expect(cs.single.difference, closeTo(5.0, 1e-9));
    expect(cs.single.diffCi!.lower, greaterThanOrEqualTo(1.0));
    expect(cs.single.conditions, anyElement(contains('jankComparable')));
  });

  test('quadros perdidos sem margem (0,2% × 0,8%) → nenhuma frase', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'): rateNone,
    };
    expect(allowedClaims(cells, const {}, competitors: ['x']), isEmpty);
  });

  test('quadros perdidos contra todos → "os leitores existentes"', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'): rateBetter,
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'y'): rateBetter,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x', 'y']);
    expect(
      pts(cs),
      contains(
        'Quadros perdidos nas viradas do livro large: 0,0% no Galley contra '
        '5,0% no x e 5,0% no y (os leitores existentes)',
      ),
    );
  });

  test('a métrica antiga dropped-per-gesture não gera frase', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-per-gesture', 'large', 'x'): better3,
    };
    expect(allowedClaims(cells, const {}, competitors: ['x']), isEmpty);
  });

  test('viradas e rolagem são células distintas', () {
    final cells = {
      const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'): rateBetter,
      const CellKey(Scenario.ePerfetto, 'dropped-rate', 'large', 'x'): rateNone,
    };
    final cs = allowedClaims(cells, const {}, competitors: ['x']);
    expect(cs, isNotEmpty);
    expect(cs.every((c) => c.scenario == Scenario.d), isTrue);
    expect(pts(cs), everyElement(contains('virada')));
    expect(pts(cs), everyElement(isNot(contains('rolagem'))));
  });

  group('memória, APK e "leve"', () {
    Map<CellKey, CellComparison> pss(CellComparison c) => {
      const CellKey(Scenario.a, 'pss-after-open', 'large', 'x'): c,
    };

    test('PSS melhor e APK maior → só a frase de memória', () {
      final cs = allowedClaims(
        pss(better19),
        {'x': compareDeterministic(12 * mb, 10 * mb, margin: margin)},
        competitors: ['x'],
      );
      expect(pts(cs), [contains('Usa menos memória que o x')]);
    });

    test('PSS melhor e APK 4% menor → memória + APK com delta, sem "leve"', () {
      final cs = allowedClaims(
        pss(better19),
        {'x': compareDeterministic(96 * mb ~/ 10, 10 * mb, margin: margin)},
        competitors: ['x'],
      );
      expect(pts(cs), anyPt(contains('Usa menos memória que o x')));
      expect(pts(cs), contains('APK 0,4 MB menor (−4,0%) que o x'));
      expect(pts(cs), everyElement(isNot(contains('leve'))));
      final apk = cs.firstWhere((c) => c.metric == 'apk-download-bytes');
      expect(apk.en, 'APK 0.4 MB smaller (−4.0%) than x');
      expect(apk.ci, isNull);
      expect(apk.ratio, closeTo(10 / 9.6, 1e-12));
    });

    test('PSS melhor e APK 20% menor → "leve"', () {
      final cs = allowedClaims(
        pss(better19),
        {'x': compareDeterministic(8 * mb, 10 * mb, margin: margin)},
        competitors: ['x'],
      );
      expect(pts(cs), anyPt(contains('leve')));
      expect([
        for (final c in cs) c.en,
      ], anyElement(startsWith('Lighter than x')));
    });

    test('célula de PSS faltando num livro bloqueia "leve"; notApplicable '
        'explícito não', () {
      final apk = {
        'x': compareDeterministic(8 * mb, 10 * mb, margin: margin),
        'y': compareDeterministic(8 * mb, 10 * mb, margin: margin),
      };
      // y tem o small; x não tem célula no small.
      final missing = {
        const CellKey(Scenario.a, 'pss-after-open', 'large', 'x'): better19,
        const CellKey(Scenario.a, 'pss-after-open', 'large', 'y'): better19,
        const CellKey(Scenario.a, 'pss-after-open', 'small', 'y'): better19,
      };
      final a = allowedClaims(missing, apk, competitors: ['x', 'y']);
      expect(pts(a), everyElement(isNot(contains('mais leve que o x'))));
      expect(pts(a), anyPt(contains('mais leve que o y')));

      final na = {
        ...missing,
        const CellKey(Scenario.a, 'pss-after-open', 'small', 'x'):
            CellComparison.unavailable(Verdict.notApplicable),
      };
      final b = allowedClaims(na, apk, competitors: ['x', 'y']);
      expect(pts(b), anyPt(contains('mais leve que o x')));
    });

    test('APK 20% menor sem margem no PSS → sem "leve"', () {
      final cs = allowedClaims(
        pss(none),
        {'x': compareDeterministic(8 * mb, 10 * mb, margin: margin)},
        competitors: ['x'],
      );
      expect(pts(cs), ['APK 2,0 MB menor (−20,0%) que o x']);
    });
  });

  test('APK com delta abaixo de 0,1 MB sai em kB', () {
    final cs = allowedClaims(
      const {},
      {'x': compareDeterministic(10 * mb - 40000, 10 * mb, margin: margin)},
      competitors: ['x'],
    );
    expect(pts(cs), ['APK 40 kB menor (−0,4%) que o x']);
  });

  test('"N× menos" só com fator ≥ 2; abaixo disso "X% menos"', () {
    final low = allowedClaims(
      {const CellKey(Scenario.a, 'open-cpu-ms', 'large', 'x'): better19},
      const {},
      competitors: ['x'],
    );
    // fator 1,8 → 1 − 1/1,8 = 44,4% → "pelo menos 44%".
    expect(pts(low), [
      'Gasta pelo menos 44% menos CPU que o x para abrir o livro large',
    ]);
    expect(
      low.single.en,
      'Uses at least 44% less CPU than x to open the '
      'large book',
    );
    final mem = allowedClaims(
      {const CellKey(Scenario.a, 'pss-after-open', 'large', 'x'): better19},
      const {},
      competitors: ['x'],
    );
    expect(pts(mem), [
      'Usa menos memória que o x depois de abrir o livro large (pelo menos '
          '44% menos)',
    ]);
    final high = allowedClaims(
      {const CellKey(Scenario.a, 'open-cpu-ms', 'large', 'x'): better3},
      const {},
      competitors: ['x'],
    );
    expect(pts(high).first, contains('× menos CPU'));
    // "mais rápido" continua com o fator.
    final fast = allowedClaims(
      {
        const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'):
            better19,
      },
      const {},
      competitors: ['x'],
    );
    expect(pts(fast).single, contains('pelo menos 1,8× mais rápido'));
  });

  test('Galley pior → nenhuma frase', () {
    final cells = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'): worse,
    };
    expect(allowedClaims(cells, const {}, competitors: ['x']), isEmpty);
  });

  test('claimsJson é JSON válido, sem NaN/∞', () {
    final cells = {
      const CellKey(Scenario.a, 'open-cold-text-stable', 'large', 'x'): better3,
    };
    final cs = allowedClaims(
      cells,
      {'x': compareDeterministic(8 * mb, 10 * mb, margin: margin)},
      competitors: ['x'],
    );
    final s = claimsJson(cs);
    expect(s, isNot(contains('NaN')));
    expect(s, isNot(contains('Infinity')));
    final list = jsonDecode(s) as List;
    expect(list, hasLength(cs.length));
    final first = list.first as Map;
    expect(first['scenario'], 'a');
    expect(first['cells'], ['a/open-cold-text-stable/large/x']);
  });
}
