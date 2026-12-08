import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:galley_bench_readers/src/commands/report_command.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/report/report.dart';
import 'package:galley_bench_readers/src/stats/claims.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'report_fixture.dart';

String render(Fixture f) => renderReport(
  info: f.info,
  cfg: f.cfg,
  runs: f.runs,
  details: f.details,
  builds: f.builds,
  calibration: f.calibration,
  day2Info: f.day2Info,
  day2Runs: f.day2Runs,
);

/// O trecho de uma seção (`## n. ...` até a próxima `## `).
String section(String md, String title) {
  final start = md.indexOf('## $title');
  expect(start, isNonNegative, reason: 'seção "$title" ausente');
  final next = md.indexOf('\n## ', start + 3);
  return md.substring(start, next < 0 ? md.length : next);
}

/// O trecho de uma tabela (`#### `metric` — livro `book``) até a próxima
/// tabela ou cenário.
String table(String md, String scenario, String metric, String book) {
  final sc = md.indexOf('### Cenário $scenario:');
  expect(sc, isNonNegative, reason: 'cenário $scenario ausente');
  final scEnd = md.indexOf('\n### ', sc + 3);
  final inScenario = md.substring(sc, scEnd < 0 ? md.length : scEnd);
  final head = '#### `$metric` — livro `$book`';
  final start = inScenario.indexOf(head);
  expect(
    start,
    isNonNegative,
    reason: 'tabela $scenario/$metric/$book ausente',
  );
  final next = inScenario.indexOf('\n#### ', start + 3);
  return inScenario.substring(start, next < 0 ? inScenario.length : next);
}

/// A linha da tabela que começa com `| <reader> |`.
String row(String tbl, String reader) => tbl
    .split('\n')
    .firstWhere(
      (l) => l.startsWith('| $reader |') || l.startsWith('| **$reader** |'),
      orElse: () => fail('linha de $reader ausente em:\n$tbl'),
    );

void main() {
  late Fixture f;
  late String md;

  setUpAll(() {
    f = Fixture();
    md = render(f);
  });

  test('cabeçalho: aviso, toolchain, commit, limiares e trocas de limiar', () {
    final h = section(md, '1. Cabeçalho');
    expect(
      h,
      contains(
        'um aparelho (Samsung Galaxy A13), estes quatro livros; fria = '
        'processo novo, cache de páginas do sistema não limpo',
      ),
    );
    expect(h, contains('flutter 3.50.1'));
    expect(h, contains('dart 3.14.0'));
    expect(h, contains('android-arm'));
    expect(h, contains('abc1234'));
    expect(h, contains('bench-v1'));
    expect(h, contains(f.cfg.thresholdsSha256()));
    expect(h, contains('diffThreshold ajustado após a calibração'));
    expect(h, contains('TOTAL PSS'));
    expect(h, contains('aquecimento uniforme'));
  });

  test('tabela da abertura fria: razão, IC e veredito certo', () {
    final t = table(md, 'a', 'open-cold-text-stable', 'small');
    expect(t, contains('mediana [2º–9º]'));
    expect(t, contains('razão [IC 95%]'));
    final r = row(t, other);
    expect(r, contains('Galley melhor (pelo menos'));
    expect(r, contains('×'));
    expect(row(t, 'galley'), contains('104,5 [101,0–108,0]'));
    // Resolução do vídeo ao lado das métricas de vídeo.
    expect(t, contains('±16,7 ms'));
  });

  test('execuções inválidas por motivo e por célula', () {
    final s = section(md, '5. Execuções inválidas');
    expect(s, contains('Execuções inválidas'));
    expect(s, contains('sem-quadro-estavel: 2'));
    expect(s, contains('`$other` · a · small'));
    expect(s, contains('sem-texto: 17'));
  });

  test('taxa por motivo por leitor e aviso de assimetria (>= 20 p.p.)', () {
    final s = section(md, '5. Execuções inválidas');
    expect(s, contains('Taxa por motivo'));
    expect(s, contains('Aviso de assimetria'));
    expect(s, contains('`temperatura`'));
    // 6 de 28 tentativas do `other`... com sem-texto/quadro-estavel: ver
    // a taxa exata no texto.
    // other: 30 de 123 tentativas no total; 30 de 40 no cenário b.
    expect(s, contains('| temperatura | 0,0% (0 de 81) | 24,4% (30 de 123)'));
    expect(s, contains('no cenário b'));
    expect(s, contains('75,0% (30 de 40)'));
    expect(s, contains('Aviso de assimetria (no cenário b)'));
  });

  test('falhas de build: cosmos_epub e o leitor desabilitado', () {
    final s = section(md, '4. Falhas de build');
    final r = row(s, 'cosmos_epub');
    expect(r, contains('não compilou com Flutter 3.50.1'));
    expect(r, contains('Isar gerado incompatível'));
    expect(row(s, 'flutter_readium'), contains('não compilou com Flutter'));
  });

  test('epub_view nas viradas: "não se aplica"; 3 de 10 válidas: "falhou"', () {
    final t = table(md, 'c', 'turn-response', 'large');
    expect(row(t, 'epub_view'), contains('não se aplica'));
    expect(row(t, 'cosmos_epub'), contains('não se aplica'));
    final ar = table(md, 'c', 'turn-response', 'ar');
    expect(row(ar, other), contains('falhou (3 de 10 válidas)'));
    // O leitor desabilitado mostra o disabledReason.
    expect(row(t, 'flutter_readium'), contains('não compilou: não compilou'));
  });

  test('PSS: linha do baseline e coluna "acrescentado pelo leitor"', () {
    final t = table(md, 'a', 'pss-after-open', 'small');
    expect(t, contains('acrescentado pelo leitor'));
    expect(row(t, 'baseline'), contains('referência'));
    // galley 100000+ (mediana 100450) menos baseline 60045 = 40405 kB.
    expect(row(t, 'galley'), contains('+40.405 kB'));
  });

  test('dropped-per-gesture: uma tabela por cenário (d e e-perfetto)', () {
    final d = table(md, 'd', 'dropped-per-gesture', 'large');
    final e = table(md, 'e-perfetto', 'dropped-per-gesture', 'large');
    expect(d, isNot(equals(e)));
    expect(d, contains('referência, sem afirmação'));
    // Resposta ao toque ao lado, e apresentados/esperados no Perfetto.
    expect(d, contains('resposta (ms)'));
    expect(d, contains('apresentados/esperados'));
    expect(row(d, other), contains('10,0/12,0'));
    expect(row(d, other), contains('190,0'));
    expect(e, contains('epub_view'));
  });

  test('quadros perdidos: diferença em p.p. com IC e resposta ao lado', () {
    final t = table(md, 'd', 'dropped-rate', 'large');
    expect(t, contains('diferença em p.p. [IC 95%]'));
    final r = row(t, other);
    expect(r, contains('p.p.'));
    expect(r, contains('Galley melhor'));
    expect(r, isNot(contains('pelo menos')));
    expect(r, contains('5,0%'));
    expect(t, contains('resposta (ms)'));
  });

  test('células que esgotaram as tentativas aparecem como "falhou"', () {
    final s = section(md, '5. Execuções inválidas');
    expect(s, contains('`$other` · c · ar: 3 de 10 válidas em 20 tentativas'));
    expect(s, contains('maxAttemptsPerCell'));
  });

  test('janela de animação não comparável: "sem animação comparável"', () {
    final low = render(Fixture(lowExpected: true));
    final t = table(low, 'd', 'dropped-rate', 'large');
    expect(row(t, other), contains('sem animação comparável'));
    expect(row(t, other), isNot(contains('Galley melhor')));
    expect(
      section(low, '11. Afirmações permitidas'),
      isNot(contains('Quadros perdidos')),
    );
  });

  test('célula com mediana 0: "sem diferença clara" e nenhum NaN', () {
    final t = table(md, 'a', 'open-warm-first-ink', 'small');
    final r = row(t, other);
    expect(r, contains('sem diferença clara'));
    expect(r, contains('sem razão (mediana 0)'));
    expect(md, isNot(contains('NaN')));
    expect(md, isNot(contains('Infinity')));
  });

  test('assentamento censurado: "≥ x", fração, animação e nenhuma frase', () {
    final t = table(md, 'c', 'turn-settle', 'large');
    final r = row(t, other);
    expect(r, contains('≥ 922,5'));
    expect(r, contains('10 de 10 execuções censuradas'));
    expect(r, contains('25,0% dos gestos'));
    expect(r, contains('referência, sem afirmação'));
    expect(t, contains('animação (ms)'));
    expect(row(t, 'galley'), isNot(contains('≥')));
    expect(
      f.runs.any((x) => x.metric.endsWith('-settle')),
      isTrue,
      reason: 'pré-condição',
    );
    expect(
      renderReportClaims(f).any((c) => c.metric.endsWith('settle')),
      isFalse,
    );
  });

  test('gestos perdidos, contaminados, capturas e censura por leitor', () {
    final s = section(md, '5. Execuções inválidas');
    final r = row(s.substring(s.indexOf('### Gestos perdidos')), other);
    // other, C: 10 execuções x 4 gestos, 1 perdido + 1 contaminado após
    // perdido + 1 captura + 1 censurado por execução. D: 3 gestos, 1 perdido
    // sem entrada por execução.
    // execuções (C + D) e gestos: 40 + 30.
    expect(
      r,
      startsWith(
        '| $other | 20 | 70 | 10 | 10 | 0 | 10 | 0 | 10 | 10 | 10 | 10 |',
      ),
    );
    expect(s, contains('perdidos (sem entrada)'));
    expect(s, contains('captura durante o assentamento'));
    expect(s, contains('execuções com mediana censurada'));
  });

  test('gestos das execuções inválidas contados à parte das válidas', () {
    final s = section(md, '5. Execuções inválidas');
    expect(s, contains('(execuções válidas)'));
    expect(s, contains('(execuções inválidas)'));
    final inv = s.substring(s.indexOf('(execuções inválidas)'));
    // 1 execução inválida, 2 gestos, ambos perdidos.
    expect(row(inv, other), startsWith('| $other | 1 | 2 | 2 |'));
  });

  test('camada de conteúdo e jankSource por leitor', () {
    final s = section(md, '6. Camada de conteúdo');
    expect(row(s, 'galley'), contains('frameTimeline'));
    expect(row(s, other), contains('bufferTx'));
    expect(row(s, other), contains('SurfaceView[other] (10)'));
    expect(row(s, other), contains('App Deadline Missed: 80'));
  });

  test('diferenças de condição: pm clear, jankSource e notas por leitor', () {
    final s = section(md, '3. Diferenças de condição');
    // Vem do campaign.yaml (conditionDifferences do leitor), não do campaign.json.
    expect(f.info.conditionDifferences, isEmpty);
    expect(
      s,
      contains('`$other`: fontScale não igualável: só aceita fontSize inteiro'),
    );
    // jankSource por leitor, do calibration.json.
    expect(s, contains('`jankSource` difere por leitor (calibration.json): '));
    expect(s, contains('`galley` frameTimeline, `$other` bufferTx'));
    // fontScale igual nos dois: sem frase de diferença.
    expect(s, isNot(contains('`fontScale` difere')));
    expect(s, contains('`pm clear`'));
    expect(s, contains('`persistsPosition`): cosmos_epub'));
    expect(s, contains('Fonte dos quadros perdidos de `$other`: bufferTx'));
    // outOfTheBox + restrição transitiva.
    expect(s, contains('não compila de fábrica'));
    expect(s, contains('`html` >=0.15.5 <0.15.7'));
    expect(s, contains('restrição de dependência transitiva'));
    // dependências nativas: versão e "versão desconhecida" (null).
    expect(s, contains('`org.readium.kotlin-toolkit`: 3.4.0'));
    expect(s, contains('versão desconhecida'));
    // webview e rota própria do cosmos.
    expect(s, contains('WebView do sistema'));
    expect(s, contains('transição de rota própria incluída no tempo'));
    expect(s, isNot(contains('achado:')));
  });

  test('conferência vídeo × Perfetto aponta o leitor que diverge', () {
    final s = section(md, '7. Conferência vídeo');
    // other: vídeo 1 por gesto x Perfetto 4 (diferença > 1) -> diverge;
    // galley: vídeo 1 x Perfetto 0 (diferença 1) -> confere.
    expect(row(s, other), contains('| c × d | large | 1,0 | 4,0 | diverge |'));
    expect(row(s, 'galley'), contains('| 1,0 | 0,0 | confere |'));
    expect(s, contains('Leitores que divergem: $other.'));
    expect(s, isNot(contains('Nenhum leitor diverge')));
  });

  test(
    'limiares: sem alarme depois de override legítimo; com alarme se diverge',
    () {
      // Override com o sha do campaign.yaml atual (padrão da fixture).
      expect(section(md, '1. Cabeçalho'), isNot(contains('Atenção')));
      // Override com sha diferente do atual: alarme.
      final bad = Fixture();
      bad.info.thresholdOverrides
        ..clear()
        ..add(
          ThresholdOverride(
            reason: 'x',
            timestamp: DateTime.utc(2026, 12, 8),
            thresholdsSha256: 'outro',
          ),
        );
      final h = section(render(bad), '1. Cabeçalho');
      expect(h, contains('Atenção'));
      expect(h, contains('da última troca registrada'));
      // Sem override: compara com o congelado (que casa; depois não casa).
      final frozen = Fixture();
      frozen.info.thresholdOverrides.clear();
      expect(
        section(render(frozen), '1. Cabeçalho'),
        isNot(contains('Atenção')),
      );
      frozen.info.frozen = FrozenInputs(
        commit: 'c',
        campaignYamlSha256: 'y',
        calibrationSha256: 'c',
        thresholdsSha256: 'antigo',
      );
      final hf = section(render(frozen), '1. Cabeçalho');
      expect(hf, contains('Atenção'));
      expect(hf, contains('congelados'));
    },
  );

  test('sem segundo dia: margem base declarada', () {
    final s = section(md, '8. Reprodutibilidade');
    expect(s, contains('scale-by-deviation'));
    expect(s, contains('1,10 × d'));
    expect(s, contains('0,91 / d'));
    expect(s, contains('Segundo dia não fornecido'));
  });

  test('segundo dia que não reproduziu (d = 1,2): regra, d e margem', () {
    final f2 = Fixture(withDay2: true);
    final out = render(f2);
    final s = section(out, '8. Reprodutibilidade');
    expect(s, contains('`scale-by-deviation`'));
    expect(s, contains('1,10 × d'));
    expect(s, contains('0,91 / d'));
    expect(s, contains('**d** (pior leitor): 1,2'));
    expect(s, contains('**Reproduziu:** não'));
    expect(s, contains('1,32 / 0,758'));
  });

  test('distância rolada por swipe', () {
    final s = section(md, '9. Distância rolada');
    expect(row(s, 'galley'), contains('1.200'));
    expect(row(s, other), contains('900'));
  });

  test('APK: bytes, delta e relativo contra Galley e baseline, sem IC', () {
    final s = section(md, '10. Tamanho do APK');
    expect(s, contains('os leitores de WebView usam a WebView do sistema'));
    final r = row(s, other);
    expect(r, contains('9.000.000'));
    // contra o baseline: +6.000.000 (+200,0%).
    expect(r, contains('+6.000.000 bytes (+200,0%)'));
    // Galley − leitor: −4.000.000 (−44,4% do leitor).
    expect(r, contains('−4.000.000 bytes (−44,4%)'));
    expect(row(s, 'baseline'), contains('3.000.000'));
    expect(row(s, 'cosmos_epub'), contains('não compilou'));
    expect(s, contains('"leve"'));
  });

  test(
    'afirmações permitidas: pt e en, fator, e só métricas de claimMetrics',
    () {
      final s = section(md, '11. Afirmações permitidas');
      expect(s, contains('Abre o livro small'));
      expect(s, contains('mais rápido que o $other'));
      expect(s, contains('EN: Opens the small book'));
      expect(
        s,
        contains('Quadros perdidos nas viradas do livro large: 0,0% no Galley'),
      );
      expect(s, contains('5,2% no $other'));
      expect(s, contains('APK 4,0 MB menor (−44,4%) que o $other'));
      expect(s, isNot(contains('settle')));
      expect(s, isNot(contains('first-ink')));
    },
  );

  test('claims.json = as frases do relatório', () {
    final out = buildReport(
      info: f.info,
      cfg: f.cfg,
      runs: f.runs,
      details: f.details,
      builds: f.builds,
      calibration: f.calibration,
    );
    final j = jsonDecode(out.claimsJsonText) as List;
    expect(j, isNotEmpty);
    expect(j.length, out.claims.length);
    expect((j.first as Map)['pt'], isNotEmpty);
  });

  test('seções na ordem da §13 e determinismo', () {
    final titles = [
      '## 1. ',
      '## 2. ',
      '## 3. ',
      '## 4. ',
      '## 5. ',
      '## 6. ',
      '## 7. ',
      '## 8. ',
      '## 9. ',
      '## 10. ',
      '## 11. ',
    ];
    var last = -1;
    for (final t in titles) {
      final i = md.indexOf(t);
      expect(i, greaterThan(last), reason: t);
      last = i;
    }
    expect(render(Fixture()), md);
  });

  test('comando report grava report.md e claims.json', () async {
    final root = Directory.systemTemp.createTempSync('report_cmd');
    addTearDown(() => root.deleteSync(recursive: true));
    final day2 = Directory(p.join(root.path, 'dia2'))..createSync();
    final f2 = Fixture(withDay2: true);
    f2.writeTo(root, day2Dir: day2);
    final runner = CommandRunner<int>('bench', 'x')
      ..addCommand(ReportCommand(root: root));
    final code = await runner.run([
      'report',
      '--campaign',
      'c1',
      '--day2',
      day2.path,
    ]);
    expect(code, 0);
    final dir = p.join(root.path, 'results', 'c1');
    final report = File(p.join(dir, 'report.md')).readAsStringSync();
    expect(report, contains('**Reproduziu:** não'));
    expect(report, contains('1,32 / 0,758'));
    final claims =
        jsonDecode(File(p.join(dir, 'claims.json')).readAsStringSync()) as List;
    expect(claims, isNotEmpty);
    // Os detalhes lidos do disco dão o mesmo relatório que em memória.
    expect(report, render(f2));
  });
}

List<Claim> renderReportClaims(Fixture f) => buildReport(
  info: f.info,
  cfg: f.cfg,
  runs: f.runs,
  details: f.details,
  builds: f.builds,
).claims;
