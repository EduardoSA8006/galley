import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

/// Prefixo do `applicationId` de todos os hosts.
const String hostPackagePrefix = 'online.eduardoalves.galleybench';

/// `applicationId` válido de um host: o prefixo e um id em minúsculas. É
/// também a guarda de `pm clear`/`force-stop`/`uninstall` no aparelho pessoal.
final RegExp benchPackagePattern = RegExp(
  r'^online\.eduardoalves\.galleybench\.[a-z][a-z0-9_]*$',
);

/// Id válido de leitor/host (vira parte do `applicationId`).
final RegExp readerIdPattern = RegExp(r'^[a-z][a-z0-9_]*$');

/// Id válido de livro (vira nome de arquivo no aparelho).
final RegExp bookIdPattern = RegExp(r'^[a-z0-9_-]+$');

/// Plataformas de `flutter build apk --target-platform` aceitas e a ABI do
/// split-per-abi correspondente.
const Map<String, String> targetPlatformAbis = {
  'android-arm': 'armeabi-v7a',
  'android-arm64': 'arm64-v8a',
  'android-x64': 'x86_64',
};

/// ABI do split-per-abi de [targetPlatform]; [FormatException] se desconhecida.
String abiForTargetPlatform(String targetPlatform) {
  final abi = targetPlatformAbis[targetPlatform];
  if (abi == null) {
    throw FormatException(
      'targetPlatform: "$targetPlatform" inválido '
      '(esperado ${targetPlatformAbis.keys.join(', ')})',
    );
  }
  return abi;
}

/// Id do host sem leitor (delta de APK, PSS de base, calibração).
const String baselineHostId = 'baseline';

/// Cenários da §10.9.
enum Scenario {
  a('a'),
  b('b'),
  c('c'),
  d('d'),
  eVideo('e-video'),
  ePerfetto('e-perfetto'),
  f('f');

  const Scenario(this.cliName);

  /// Nome usado em `--scenario`, em `runs.csv` e no `run_id`.
  final String cliName;

  static Scenario parse(String name) {
    for (final s in Scenario.values) {
      if (s.cliName == name) return s;
    }
    throw FormatException(
      'Cenário desconhecido: "$name" '
      '(esperado: ${Scenario.values.map((s) => s.cliName).join(', ')})',
    );
  }
}

/// Qual subconjunto de leitores um cenário usa.
enum ReaderSelection { all, paginated, scroll }

final class ReaderSpec {
  const ReaderSpec({
    required this.id,
    required this.package,
    required this.version,
    required this.paginated,
    required this.scroll,
    required this.persistsPosition,
    this.webviewRenderer = false,
    this.enabled = true,
    this.disabledReason,
    this.nativeDependencies = const [],
    this.notes = const [],
    this.conditionDifferences = const [],
  });

  final String id;
  final String package;
  final String version;
  final bool paginated;
  final bool scroll;

  /// O leitor grava a posição de leitura no próprio armazenamento (o `pm clear`
  /// da Task 17 só roda nesses).
  final bool persistsPosition;

  /// O leitor usa WebView e, portanto, tem processo renderer isolado que a
  /// memória deve atribuir ao app; sem ele a amostra é inválida
  /// (`sem-renderer`, spec §10.8).
  final bool webviewRenderer;

  /// `false` = não compilou (Task 12): pulado pelo agendador, `notApplicable`
  /// no relatório.
  final bool enabled;
  final String? disabledReason;

  /// Grupos Maven das dependências nativas do leitor (ex.:
  /// `org.readium.kotlin-toolkit`); o `build` grava as versões resolvidas
  /// pelo Gradle em `builds/<id>.json`. Vazio quando o leitor não declara.
  final List<String> nativeDependencies;

  /// Observações sobre o comportamento do leitor no aparelho (achados que
  /// não são medidas nem falhas; vão para o detalhe das execuções e o
  /// relatório).
  final List<String> notes;

  /// Diferenças de condição de leitura deste leitor em relação aos outros
  /// (ex.: `fontScale` não igualável porque o leitor só aceita fontSize
  /// inteiro); a Task 18 preenche na calibração e o relatório as lista na
  /// seção "Diferenças de condição". Vazio = nenhuma.
  final List<String> conditionDifferences;
}

final class HostSpec {
  const HostSpec({required this.id, required this.package});

  final String id;
  final String package;
}

final class BookSpec {
  const BookSpec({required this.id, required this.corpusId});

  final String id;
  final String corpusId;
}

final class ScenarioSpec {
  const ScenarioSpec({
    required this.books,
    required this.readers,
    required this.withBaseline,
  });

  /// Ids de `BookSpec`; vazio no cenário F (APK).
  final List<String> books;
  final ReaderSelection readers;

  /// Inclui o host `baseline` (PSS de base e delta de APK).
  final bool withBaseline;
}

final class Thresholds {
  const Thresholds({
    required this.iouStable,
    required this.iouReference,
    required this.inkFraction,
    required this.stableHoldMs,
    required this.settleQuietMs,
    required this.animationGapMs,
    required this.vsyncMs,
    required this.dropFactor,
    required this.minAnimationFrames,
    required this.touchBoxHalfPx,
    required this.pressMs,
    required this.stablePollMs,
    required this.stableMinFirstPollMs,
    required this.stableFirstPollFactor,
    required this.stableTimeoutMs,
    required this.diffThreshold,
    required this.inkChangeFraction,
    required this.maxLostGestureFraction,
    required this.droppedMarginPp,
    this.maxAttemptsPerCell = 20,
  });

  final double iouStable;
  final double iouReference;
  final double inkFraction;
  final int stableHoldMs;
  final int settleQuietMs;
  final int animationGapMs;
  final double vsyncMs;
  final double dropFactor;
  final int minAnimationFrames;
  final int touchBoxHalfPx;
  final int pressMs;
  final int stablePollMs;
  final int stableMinFirstPollMs;
  final double stableFirstPollFactor;
  final int stableTimeoutMs;

  /// Em níveis de cinza; ajustado na Task 18.
  final double diffThreshold;

  /// Fração dos pixels da ROI cuja tinta (máscara binária) mudou entre dois
  /// quadros acima da qual a ROI "mudou" (Task 8, I1): pega uma linha de
  /// texto que a média de `|Δ|` não vê. Ajustado na Task 18.
  final double inkChangeFraction;

  /// Fração máxima de gestos perdidos numa sequência (sem entrada, sem
  /// apresentação ou sem resposta no vídeo) acima da qual a execução é
  /// inválida (Tasks 10 e 11). Até ela, só o gesto fica marcado e fora das
  /// medidas.
  final double maxLostGestureFraction;

  /// Margem clara dos quadros perdidos (Task 14): a diferença das medianas
  /// das taxas (concorrente − Galley, em pontos percentuais de
  /// `perdidos ÷ esperados`) precisa ter o IC 95% inteiro além disto. As
  /// contagens comparam por diferença, não por razão (o caso "0 × N" é o que
  /// importa e não tem razão).
  final double droppedMarginPp;

  /// Tentativas (válidas + inválidas) por célula antes de ela ser dada como
  /// `falhou` (I2): o `run` continua pedindo execuções até `repetitions`
  /// válidas ou este teto. Padrão do `campaign.yaml`: 2 × `repetitions`.
  final int maxAttemptsPerCell;

  Map<String, Object?> toJson() => {
    'iouStable': iouStable,
    'iouReference': iouReference,
    'inkFraction': inkFraction,
    'stableHoldMs': stableHoldMs,
    'settleQuietMs': settleQuietMs,
    'animationGapMs': animationGapMs,
    'vsyncMs': vsyncMs,
    'dropFactor': dropFactor,
    'minAnimationFrames': minAnimationFrames,
    'touchBoxHalfPx': touchBoxHalfPx,
    'pressMs': pressMs,
    'stablePollMs': stablePollMs,
    'stableMinFirstPollMs': stableMinFirstPollMs,
    'stableFirstPollFactor': stableFirstPollFactor,
    'stableTimeoutMs': stableTimeoutMs,
    'diffThreshold': diffThreshold,
    'inkChangeFraction': inkChangeFraction,
    'maxLostGestureFraction': maxLostGestureFraction,
    'droppedMarginPp': droppedMarginPp,
    'maxAttemptsPerCell': maxAttemptsPerCell,
  };
}

final class GestureSpec {
  const GestureSpec({required this.distancePx, required this.durationMs});

  final int distancePx;
  final int durationMs;

  Map<String, Object?> toJson() => {
    'distancePx': distancePx,
    'durationMs': durationMs,
  };
}

final class ThermalSpec {
  const ThermalSpec({
    required this.cpuDeltaC,
    required this.battDeltaC,
    required this.pollS,
    required this.maxWaitS,
    required this.minRestS,
    required this.minBatteryPct,
  });

  final double cpuDeltaC;
  final double battDeltaC;
  final int pollS;
  final int maxWaitS;
  final int minRestS;
  final int minBatteryPct;

  Map<String, Object?> toJson() => {
    'cpuDeltaC': cpuDeltaC,
    'battDeltaC': battDeltaC,
    'pollS': pollS,
    'maxWaitS': maxWaitS,
    'minRestS': minRestS,
    'minBatteryPct': minBatteryPct,
  };
}

final class StatsSpec {
  const StatsSpec({
    required this.resamples,
    required this.seed,
    required this.marginHi,
    required this.marginLo,
    required this.day2Rule,
  });

  final int resamples;
  final int seed;
  final double marginHi;
  final double marginLo;

  /// Regra do `marginAfterDay2` (Task 14), congelada com os limiares.
  final String day2Rule;

  Map<String, Object?> toJson() => {
    'resamples': resamples,
    'seed': seed,
    'marginHi': marginHi,
    'marginLo': marginLo,
    'day2Rule': day2Rule,
  };
}

final class ToolsSpec {
  const ToolsSpec({
    required this.traceProcessorVersion,
    required this.traceProcessorUrl,
    required this.traceProcessorZipSha256,
    required this.traceProcessorSha256,
  });

  final String traceProcessorVersion;
  final String traceProcessorUrl;
  final String traceProcessorZipSha256;
  final String traceProcessorSha256;
}

/// O `campaign.yaml` carregado e validado.
final class CampaignConfig {
  CampaignConfig._({
    required this.readers,
    required this.hosts,
    required this.books,
    required this.scenarios,
    required this.repetitions,
    required this.thresholds,
    required this.turn,
    required this.scroll,
    required this.cadenceMs,
    required this.gesturesPerSequence,
    required this.bandHalfPx,
    required this.thermal,
    required this.stats,
    required this.tools,
    required this.targetPlatform,
  });

  /// `--target-platform` do `build` (ex.: `android-arm` no A13 de 32 bits).
  final String targetPlatform;

  /// ABI do split-per-abi de [targetPlatform] (ex.: `armeabi-v7a`).
  String get targetAbi => abiForTargetPlatform(targetPlatform);

  final List<ReaderSpec> readers;

  /// Todos os hosts, inclusive o `baseline` (que não é leitor).
  final Map<String, HostSpec> hosts;
  final List<BookSpec> books;
  final Map<Scenario, ScenarioSpec> scenarios;
  final int repetitions;
  final Thresholds thresholds;
  final GestureSpec turn;
  final GestureSpec scroll;
  final int cadenceMs;
  final int gesturesPerSequence;
  final int bandHalfPx;
  final ThermalSpec thermal;
  final StatsSpec stats;
  final ToolsSpec tools;

  static CampaignConfig load(String path) =>
      parse(File(path).readAsStringSync());

  /// Lê o texto de um `campaign.yaml`; lança `FormatException` com o caminho
  /// da chave em campo ausente ou inválido.
  static CampaignConfig parse(String source) {
    final Object? doc;
    try {
      doc = loadYaml(source);
    } on YamlException catch (e) {
      throw FormatException('YAML inválido: ${e.message}');
    }
    final root = _Node('', doc);
    // Obrigatório: sem padrão, uma chave perdida não troca a ABI em silêncio.
    final targetPlatform = root.string('targetPlatform');
    abiForTargetPlatform(targetPlatform);
    final readers = <ReaderSpec>[];
    for (final n in root.list('readers')) {
      final id = n.string('id');
      if (!readerIdPattern.hasMatch(id)) {
        throw FormatException(
          '${n.path}.id: "$id" inválido (esperado ${readerIdPattern.pattern})',
        );
      }
      final enabled = n.boolOr('enabled', true);
      final reason = n.stringOrNull('disabledReason');
      if (!enabled && (reason == null || reason.trim().isEmpty)) {
        throw FormatException(
          '${n.path}.disabledReason: obrigatório com enabled: false',
        );
      }
      readers.add(
        ReaderSpec(
          id: id,
          package: '$hostPackagePrefix.$id',
          version: n.string('version'),
          paginated: n.boolean('paginated'),
          scroll: n.boolean('scroll'),
          persistsPosition: n.boolean('persistsPosition'),
          webviewRenderer: n.boolOr('webviewRenderer', false),
          enabled: enabled,
          disabledReason: reason,
          nativeDependencies: List.unmodifiable(
            n.stringListOr('nativeDependencies', const []),
          ),
          notes: List.unmodifiable(n.stringListOr('notes', const [])),
          conditionDifferences: List.unmodifiable(
            n.stringListOr('conditionDifferences', const []),
          ),
        ),
      );
    }
    if (readers.isEmpty) {
      throw const FormatException('readers: lista vazia');
    }

    final hosts = <String, HostSpec>{
      baselineHostId: const HostSpec(
        id: baselineHostId,
        package: '$hostPackagePrefix.$baselineHostId',
      ),
      for (final r in readers) r.id: HostSpec(id: r.id, package: r.package),
    };

    final books = [
      for (final n in root.list('books'))
        BookSpec(id: _bookId(n), corpusId: n.string('corpusId')),
    ];
    final bookIds = books.map((b) => b.id).toSet();

    final scenarioNode = root.map('scenarios');
    final scenarios = <Scenario, ScenarioSpec>{};
    for (final s in Scenario.values) {
      final n = scenarioNode.map(s.cliName);
      final ids = n.stringList('books');
      for (final id in ids) {
        if (!bookIds.contains(id)) {
          throw FormatException('${n.path}.books: livro desconhecido "$id"');
        }
      }
      final sel = n.string('readers');
      final selection = ReaderSelection.values
          .where((v) => v.name == sel)
          .firstOrNull;
      if (selection == null) {
        throw FormatException(
          '${n.path}.readers: "$sel" inválido '
          '(esperado all, paginated ou scroll)',
        );
      }
      scenarios[s] = ScenarioSpec(
        books: ids,
        readers: selection,
        withBaseline: n.boolean('withBaseline'),
      );
    }

    final t = root.map('thresholds');
    final thresholds = Thresholds(
      iouStable: t.dbl('iouStable'),
      iouReference: t.dbl('iouReference'),
      inkFraction: t.dbl('inkFraction'),
      stableHoldMs: t.integer('stableHoldMs'),
      settleQuietMs: t.integer('settleQuietMs'),
      animationGapMs: t.integer('animationGapMs'),
      vsyncMs: t.dbl('vsyncMs'),
      dropFactor: t.dbl('dropFactor'),
      minAnimationFrames: t.integer('minAnimationFrames'),
      touchBoxHalfPx: t.integer('touchBoxHalfPx'),
      pressMs: t.integer('pressMs'),
      stablePollMs: t.integer('stablePollMs'),
      stableMinFirstPollMs: t.integer('stableMinFirstPollMs'),
      stableFirstPollFactor: t.dbl('stableFirstPollFactor'),
      stableTimeoutMs: t.integer('stableTimeoutMs'),
      diffThreshold: t.dbl('diffThreshold'),
      inkChangeFraction: t.dbl('inkChangeFraction'),
      maxLostGestureFraction: t.dbl('maxLostGestureFraction'),
      droppedMarginPp: t.dbl('droppedMarginPp'),
      maxAttemptsPerCell: t.intOr(
        'maxAttemptsPerCell',
        2 * root.integer('repetitions'),
      ),
    );

    final g = root.map('gestures');
    GestureSpec gesture(String key) {
      final n = g.map(key);
      return GestureSpec(
        distancePx: n.integer('distancePx'),
        durationMs: n.integer('durationMs'),
      );
    }

    final th = root.map('thermal');
    final st = root.map('stats');
    final tl = root.map('tools');

    return CampaignConfig._(
      targetPlatform: targetPlatform,
      readers: List.unmodifiable(readers),
      hosts: Map.unmodifiable(hosts),
      books: List.unmodifiable(books),
      scenarios: Map.unmodifiable(scenarios),
      repetitions: root.integer('repetitions'),
      thresholds: thresholds,
      turn: gesture('turn'),
      scroll: gesture('scroll'),
      cadenceMs: g.integer('cadenceMs'),
      gesturesPerSequence: g.integer('gesturesPerSequence'),
      bandHalfPx: g.integer('bandHalfPx'),
      thermal: ThermalSpec(
        cpuDeltaC: th.dbl('cpuDeltaC'),
        battDeltaC: th.dbl('battDeltaC'),
        pollS: th.integer('pollS'),
        maxWaitS: th.integer('maxWaitS'),
        minRestS: th.integer('minRestS'),
        minBatteryPct: th.integer('minBatteryPct'),
      ),
      stats: StatsSpec(
        resamples: st.integer('resamples'),
        seed: st.integer('seed'),
        marginHi: st.dbl('marginHi'),
        marginLo: st.dbl('marginLo'),
        day2Rule: st.string('day2Rule'),
      ),
      tools: ToolsSpec(
        traceProcessorVersion: tl.string('traceProcessorVersion'),
        traceProcessorUrl: tl.string('traceProcessorUrl'),
        traceProcessorZipSha256: tl.string('traceProcessorZipSha256'),
        traceProcessorSha256: tl.string('traceProcessorSha256'),
      ),
    );
  }

  /// Leitores de um cenário conforme a seleção da §10.9 (habilitados ou não;
  /// o agendador filtra `enabled`).
  List<ReaderSpec> readersFor(Scenario s) {
    final spec = scenarios[s]!;
    return [
      for (final r in readers)
        if (switch (spec.readers) {
          ReaderSelection.all => true,
          ReaderSelection.paginated => r.paginated,
          ReaderSelection.scroll => r.scroll,
        })
          r,
    ];
  }

  /// `sha256` do JSON canônico (chaves ordenadas) de `Thresholds` +
  /// `ThermalSpec` + `StatsSpec`: o que a Task 19 congela e o `analyze`
  /// confere.
  String thresholdsSha256() {
    final canonical = _canonical({
      'thresholds': thresholds.toJson(),
      'thermal': thermal.toJson(),
      'stats': stats.toJson(),
    });
    return sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
  }

  /// Limiares, térmica e estatística como mapa (para o `campaign.json`).
  Map<String, Object?> thresholdsJson() => {
    'thresholds': thresholds.toJson(),
    'thermal': thermal.toJson(),
    'stats': stats.toJson(),
  };
}

String _bookId(_Node n) {
  final id = n.string('id');
  if (!bookIdPattern.hasMatch(id)) {
    throw FormatException(
      '${n.path}.id: "$id" inválido (esperado ${bookIdPattern.pattern})',
    );
  }
  return id;
}

Object? _canonical(Object? v) {
  if (v is Map) {
    final keys = v.keys.cast<String>().toList()..sort();
    return {for (final k in keys) k: _canonical(v[k])};
  }
  if (v is List) return [for (final e in v) _canonical(e)];
  return v;
}

/// Acesso tipado a um nó do YAML, com o caminho da chave nas mensagens.
final class _Node {
  _Node(this.path, this.value);

  final String path;
  final Object? value;

  String _sub(String key) => path.isEmpty ? key : '$path.$key';

  Object? _raw(String key) {
    final v = value;
    if (v is! Map) {
      throw FormatException(
        '${path.isEmpty ? '(raiz)' : path}: esperado um mapa',
      );
    }
    if (!v.containsKey(key)) {
      throw FormatException('${_sub(key)}: ausente');
    }
    return v[key];
  }

  _Node child(String key) => _Node(_sub(key), _raw(key));

  _Node map(String key) {
    final n = child(key);
    if (n.value is! Map) throw FormatException('${n.path}: esperado um mapa');
    return n;
  }

  List<_Node> list(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! List) throw FormatException('${n.path}: esperado uma lista');
    return [for (var i = 0; i < v.length; i++) _Node('${n.path}[$i]', v[i])];
  }

  List<String> stringList(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! List) throw FormatException('${n.path}: esperado uma lista');
    return [
      for (var i = 0; i < v.length; i++)
        v[i] is String
            ? v[i] as String
            : throw FormatException('${n.path}[$i]: esperado texto'),
    ];
  }

  List<String> stringListOr(String key, List<String> fallback) {
    final v = value;
    if (v is! Map || !v.containsKey(key) || v[key] == null) return fallback;
    return stringList(key);
  }

  String string(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! String) throw FormatException('${n.path}: esperado texto');
    return v;
  }

  String? stringOrNull(String key) {
    final v = value;
    if (v is! Map || !v.containsKey(key) || v[key] == null) return null;
    return string(key);
  }

  bool boolean(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! bool) throw FormatException('${n.path}: esperado true/false');
    return v;
  }

  bool boolOr(String key, bool fallback) {
    final v = value;
    if (v is! Map || !v.containsKey(key)) return fallback;
    return boolean(key);
  }

  int integer(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! int) throw FormatException('${n.path}: esperado inteiro');
    return v;
  }

  int intOr(String key, int fallback) {
    final v = value;
    if (v is! Map || !v.containsKey(key)) return fallback;
    return integer(key);
  }

  double dbl(String key) {
    final n = child(key);
    final v = n.value;
    if (v is! num) throw FormatException('${n.path}: esperado número');
    return v.toDouble();
  }
}
