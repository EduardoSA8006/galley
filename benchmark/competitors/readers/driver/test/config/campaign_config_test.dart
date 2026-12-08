import 'dart:io';

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:test/test.dart';

void main() {
  late String yaml;
  late CampaignConfig cfg;

  setUpAll(() {
    yaml = File(campaignYamlPath()).readAsStringSync();
    cfg = CampaignConfig.load(campaignYamlPath());
  });

  test('o campaign.yaml do repositório carrega', () {
    expect(cfg.repetitions, 10);
    expect(cfg.stats.marginHi, 1.10);
    expect(cfg.stats.marginLo, 0.91);
    expect(cfg.stats.day2Rule, 'scale-by-deviation');
    expect(cfg.thresholds.iouStable, 0.90);
    expect(cfg.thresholds.droppedMarginPp, 1.0);
    expect(cfg.turn.distancePx, 720);
    expect(cfg.turn.durationMs, 150);
    expect(cfg.scroll.distancePx, 1200);
    expect(cfg.scroll.durationMs, 200);
    expect(cfg.thermal.minBatteryPct, 80);
  });

  test(
    'targetPlatform: android-arm no campaign.yaml, obrigatório, inválido falha',
    () {
      expect(cfg.targetPlatform, 'android-arm');
      expect(cfg.targetAbi, 'armeabi-v7a');
      final semChave = yaml.replaceFirst(
        RegExp(r'^targetPlatform:.*\n', multiLine: true),
        '',
      );
      expect(semChave, isNot(equals(yaml)));
      // Obrigatório: sem a chave não há ABI implícita.
      expect(() => CampaignConfig.parse(semChave), throwsFormatException);
      expect(
        () => CampaignConfig.parse(
          yaml.replaceFirst(
            'targetPlatform: android-arm',
            'targetPlatform: ios',
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('5 leitores; baseline é host, não leitor', () {
    expect(cfg.readers, hasLength(5));
    expect(cfg.readers.map((r) => r.id), isNot(contains('baseline')));
    expect(
      cfg.hosts['baseline']!.package,
      'online.eduardoalves.galleybench.baseline',
    );
    expect(cfg.hosts, hasLength(6));
    expect(
      cfg.readers.first.package,
      'online.eduardoalves.galleybench.${cfg.readers.first.id}',
    );
  });

  test('modos e posição persistida', () {
    final epub = cfg.readers.firstWhere((r) => r.id == 'epub_view');
    expect(epub.paginated, isFalse);
    expect(epub.scroll, isTrue);
    for (final r in cfg.readers) {
      expect(r.persistsPosition, r.id == 'cosmos_epub', reason: r.id);
    }
  });

  test('webviewRenderer: só os leitores com WebView', () {
    expect(
      {for (final r in cfg.readers) r.id: r.webviewRenderer},
      {
        'galley': false,
        'flutter_epub_viewer': true,
        'flutter_readium': true,
        'epub_view': false,
        'cosmos_epub': false,
      },
    );
  });

  test('cenários da §10.9', () {
    expect(cfg.scenarios[Scenario.a]!.withBaseline, isTrue);
    expect(cfg.scenarios[Scenario.c]!.withBaseline, isFalse);
    expect(cfg.scenarios[Scenario.f]!.withBaseline, isTrue);
    final c = cfg.scenarios[Scenario.c]!;
    expect(c.readers, ReaderSelection.paginated);
    expect(c.books, ['large', 'ja', 'ar']);
    expect(cfg.scenarios[Scenario.eVideo]!.books, ['large']);
    expect(
      cfg.readersFor(Scenario.c).map((r) => r.id),
      isNot(contains('epub_view')),
    );
    expect(cfg.readersFor(Scenario.eVideo).map((r) => r.id), [
      'galley',
      'flutter_epub_viewer',
      'flutter_readium',
      'epub_view',
    ]);
  });

  test('id de leitor ou de livro fora do padrão → FormatException', () {
    expect(
      () => CampaignConfig.parse(
        yaml.replaceFirst('- id: galley', "- id: 'galley; pm clear x'"),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('readers[0].id'),
        ),
      ),
    );
    expect(
      () => CampaignConfig.parse(
        yaml.replaceFirst('- id: small', "- id: 'small book'"),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('books[0].id'),
        ),
      ),
    );
    expect(benchPackagePattern.hasMatch('$hostPackagePrefix.galley'), isTrue);
  });

  test('YAML sem thresholds.iouStable lança FormatException com o caminho', () {
    final broken = yaml.replaceFirst(
      RegExp(r'^  iouStable:.*\n', multiLine: true),
      '',
    );
    expect(
      () => CampaignConfig.parse(broken),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('thresholds.iouStable'),
        ),
      ),
    );
  });

  test('thresholdsSha256 é estável e sensível aos limiares', () {
    final again = CampaignConfig.parse(yaml);
    expect(again.thresholdsSha256(), cfg.thresholdsSha256());
    final changedIou = CampaignConfig.parse(
      yaml.replaceFirst('iouStable: 0.90', 'iouStable: 0.91'),
    );
    expect(changedIou.thresholdsSha256(), isNot(cfg.thresholdsSha256()));
    final changedRule = CampaignConfig.parse(
      yaml.replaceFirst('day2Rule: scale-by-deviation', 'day2Rule: worst-day'),
    );
    expect(changedRule.thresholdsSha256(), isNot(cfg.thresholdsSha256()));
    final changedDropped = CampaignConfig.parse(
      yaml.replaceFirst('droppedMarginPp: 1.0', 'droppedMarginPp: 2.0'),
    );
    expect(changedDropped.thresholdsSha256(), isNot(cfg.thresholdsSha256()));
    // Mudar algo fora do que é congelado não altera o hash.
    final changedReps = CampaignConfig.parse(
      yaml.replaceFirst('repetitions: 10', 'repetitions: 12'),
    );
    expect(changedReps.thresholdsSha256(), cfg.thresholdsSha256());
  });

  test('leitor desligado exige disabledReason', () {
    final off = yaml.replaceFirst(
      'persistsPosition: true\n    enabled: true',
      'persistsPosition: true\n    enabled: false',
    );
    expect(
      () => CampaignConfig.parse(off),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('disabledReason'),
        ),
      ),
    );
    final withReason = CampaignConfig.parse(
      off.replaceFirst(
        'enabled: false',
        'enabled: false\n    disabledReason: não compilou',
      ),
    );
    final cosmos = withReason.readers.firstWhere((r) => r.id == 'cosmos_epub');
    expect(cosmos.enabled, isFalse);
    expect(cosmos.disabledReason, 'não compilou');
  });

  test('nativeDependencies: grupos Maven do leitor; vazio por padrão', () {
    for (final r in cfg.readers) {
      expect(
        r.nativeDependencies,
        r.id == 'flutter_readium' ? ['org.readium.kotlin-toolkit'] : isEmpty,
        reason: r.id,
      );
    }
    final semChave = CampaignConfig.parse(
      yaml.replaceFirst(
        RegExp(r'^    nativeDependencies:.*\n', multiLine: true),
        '',
      ),
    );
    expect(
      semChave.readers
          .firstWhere((r) => r.id == 'flutter_readium')
          .nativeDependencies,
      isEmpty,
    );
    final invalido = yaml.replaceFirst(
      'nativeDependencies: [org.readium.kotlin-toolkit]',
      'nativeDependencies: org.readium.kotlin-toolkit',
    );
    expect(
      () => CampaignConfig.parse(invalido),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('nativeDependencies'),
        ),
      ),
    );
  });

  test('Scenario.parse e cliName', () {
    expect(Scenario.parse('e-video'), Scenario.eVideo);
    expect(Scenario.ePerfetto.cliName, 'e-perfetto');
    for (final s in Scenario.values) {
      expect(Scenario.parse(s.cliName), s);
    }
    expect(() => Scenario.parse('z'), throwsFormatException);
  });
}
