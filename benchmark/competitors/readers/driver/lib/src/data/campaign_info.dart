import 'dart:convert';
import 'dart:io';

/// Temperatura de repouso medida (portão de temperatura de todas as sessões).
final class RestBaseline {
  const RestBaseline({required this.cpuC, required this.battC});

  factory RestBaseline.fromJson(Map<String, Object?> j) => RestBaseline(
    cpuC: (j['cpuC']! as num).toDouble(),
    battC: (j['battC']! as num).toDouble(),
  );

  final double cpuC;
  final double battC;

  Map<String, Object?> toJson() => {'cpuC': cpuC, 'battC': battC};
}

/// Uma sessão de medição (início, fim, instantâneo de condições, USB ou Wi-Fi).
final class SessionInfo {
  const SessionInfo({
    required this.n,
    required this.kind,
    required this.startedAt,
    this.endedAt,
    this.rest,
    this.conditions = const <String, Object?>{},
  });

  factory SessionInfo.fromJson(Map<String, Object?> j) => SessionInfo(
    n: j['n']! as int,
    kind: j['kind']! as String,
    startedAt: DateTime.parse(j['startedAt']! as String),
    endedAt: j['endedAt'] == null
        ? null
        : DateTime.parse(j['endedAt']! as String),
    rest: j['rest'] == null
        ? null
        : RestBaseline.fromJson((j['rest']! as Map).cast<String, Object?>()),
    conditions: ((j['conditions'] ?? const {}) as Map).cast<String, Object?>(),
  );

  final int n;

  /// `usb` (sessão de medição válida) ou `wifi` (compilar e sondar).
  final String kind;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Temperatura de repouso medida nesta sessão (quando medida).
  final RestBaseline? rest;

  /// Instantâneo das condições do aparelho no início da sessão.
  final Map<String, Object?> conditions;

  Map<String, Object?> toJson() => {
    'n': n,
    'kind': kind,
    'startedAt': startedAt.toUtc().toIso8601String(),
    if (endedAt != null) 'endedAt': endedAt!.toUtc().toIso8601String(),
    if (rest != null) 'rest': rest!.toJson(),
    'conditions': conditions,
  };
}

/// Falha de build de um host (registrada como resultado).
final class BuildFailure {
  const BuildFailure({required this.host, required this.reason, this.log});

  factory BuildFailure.fromJson(Map<String, Object?> j) => BuildFailure(
    host: j['host']! as String,
    reason: j['reason']! as String,
    log: j['log'] as String?,
  );

  final String host;
  final String reason;

  /// Caminho (relativo à campanha) do log inteiro, se houver.
  final String? log;

  Map<String, Object?> toJson() => {
    'host': host,
    'reason': reason,
    if (log != null) 'log': log,
  };
}

/// Entradas congeladas antes da campanha (Task 19).
final class FrozenInputs {
  const FrozenInputs({
    required this.commit,
    required this.campaignYamlSha256,
    required this.calibrationSha256,
    required this.thresholdsSha256,
  });

  factory FrozenInputs.fromJson(Map<String, Object?> j) => FrozenInputs(
    commit: j['commit']! as String,
    campaignYamlSha256: j['campaignYamlSha256']! as String,
    calibrationSha256: j['calibrationSha256']! as String,
    thresholdsSha256: j['thresholdsSha256']! as String,
  );

  final String commit;
  final String campaignYamlSha256;
  final String calibrationSha256;
  final String thresholdsSha256;

  Map<String, Object?> toJson() => {
    'commit': commit,
    'campaignYamlSha256': campaignYamlSha256,
    'calibrationSha256': calibrationSha256,
    'thresholdsSha256': thresholdsSha256,
  };

  @override
  bool operator ==(Object other) =>
      other is FrozenInputs &&
      other.commit == commit &&
      other.campaignYamlSha256 == campaignYamlSha256 &&
      other.calibrationSha256 == calibrationSha256 &&
      other.thresholdsSha256 == thresholdsSha256;

  @override
  int get hashCode => Object.hash(
    commit,
    campaignYamlSha256,
    calibrationSha256,
    thresholdsSha256,
  );
}

/// Mudança de limiar depois do congelamento (`analyze --reason`).
final class ThresholdOverride {
  const ThresholdOverride({
    required this.reason,
    required this.timestamp,
    required this.thresholdsSha256,
  });

  factory ThresholdOverride.fromJson(Map<String, Object?> j) =>
      ThresholdOverride(
        reason: j['reason']! as String,
        timestamp: DateTime.parse(j['timestamp']! as String),
        thresholdsSha256: j['thresholdsSha256']! as String,
      );

  final String reason;
  final DateTime timestamp;
  final String thresholdsSha256;

  Map<String, Object?> toJson() => {
    'reason': reason,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'thresholdsSha256': thresholdsSha256,
  };
}

/// O `campaign.json` (§13). Criado e congelado pelo comando `campaign`; os
/// demais comandos só acrescentam (sessões, `thresholdOverrides`, `assets`).
final class CampaignInfo {
  CampaignInfo({
    required this.device,
    required this.toolchain,
    required this.seed,
    required this.thresholds,
    Map<String, String>? readerVersions,
    this.galleyCommit,
    this.galleyTag,
    this.targetPlatform,
    this.targetAbi,
    Map<String, String>? bookSha256,
    Map<String, String>? apkSha256,
    List<SessionInfo>? sessions,
    List<String>? conditionDifferences,
    List<BuildFailure>? buildFailures,
    this.frozen,
    List<ThresholdOverride>? thresholdOverrides,
    Map<String, String>? assets,
  }) : readerVersions = readerVersions ?? {},
       bookSha256 = bookSha256 ?? {},
       apkSha256 = apkSha256 ?? {},
       sessions = sessions ?? [],
       conditionDifferences = conditionDifferences ?? [],
       buildFailures = buildFailures ?? [],
       thresholdOverrides = thresholdOverrides ?? [],
       assets = assets ?? {};

  factory CampaignInfo.fromJson(Map<String, Object?> j) {
    Map<String, String> strMap(String k) =>
        ((j[k] ?? const {}) as Map).cast<String, String>();
    List<T> list<T>(String k, T Function(Map<String, Object?>) f) => [
      for (final e in (j[k] ?? const []) as List)
        f((e as Map).cast<String, Object?>()),
    ];
    return CampaignInfo(
      device: ((j['device'] ?? const {}) as Map).cast<String, Object?>(),
      toolchain: ((j['toolchain'] ?? const {}) as Map).cast<String, Object?>(),
      seed: j['seed']! as int,
      thresholds: (j['thresholds']! as Map).cast<String, Object?>(),
      readerVersions: strMap('readerVersions'),
      galleyCommit: j['galleyCommit'] as String?,
      galleyTag: j['galleyTag'] as String?,
      targetPlatform: j['targetPlatform'] as String?,
      targetAbi: j['targetAbi'] as String?,
      bookSha256: strMap('bookSha256'),
      apkSha256: strMap('apkSha256'),
      sessions: list('sessions', SessionInfo.fromJson),
      conditionDifferences: [
        for (final e in (j['conditionDifferences'] ?? const []) as List)
          e as String,
      ],
      buildFailures: list('buildFailures', BuildFailure.fromJson),
      frozen: j['frozen'] == null
          ? null
          : FrozenInputs.fromJson((j['frozen']! as Map).cast()),
      thresholdOverrides: list(
        'thresholdOverrides',
        ThresholdOverride.fromJson,
      ),
      assets: strMap('assets'),
    );
  }

  /// Aparelho esperado (e, depois, o medido pelo `doctor`): modelo, Android,
  /// tela etc.
  Map<String, Object?> device;

  /// Flutter, Dart, AGP, Gradle, Kotlin, `compileSdk` (de `builds/toolchain.json`).
  Map<String, Object?> toolchain;

  /// Semente do bootstrap.
  final int seed;

  /// Limiares, térmica e estatística (`CampaignConfig.thresholdsJson`).
  final Map<String, Object?> thresholds;

  /// Versão de cada leitor (e do kotlin-toolkit do `flutter_readium`).
  final Map<String, String> readerVersions;
  String? galleyCommit;
  String? galleyTag;

  /// `--target-platform` e ABI dos APKs (de `campaign.yaml`, conferidos contra
  /// `builds/*.json` no `freeze` e no `install`).
  String? targetPlatform;
  String? targetAbi;

  /// Livro → `sha256` da edição de benchmark.
  final Map<String, String> bookSha256;

  /// Host → `sha256` do APK.
  final Map<String, String> apkSha256;
  final List<SessionInfo> sessions;

  /// Diferenças de condição de leitura (§7.4).
  final List<String> conditionDifferences;
  final List<BuildFailure> buildFailures;
  FrozenInputs? frozen;
  final List<ThresholdOverride> thresholdOverrides;

  /// Nome do asset (vídeos, traces) → `sha256`.
  final Map<String, String> assets;

  /// Temperatura de repouso da primeira sessão `usb` com repouso medido
  /// (usada no portão de todas as sessões; sessões Wi-Fi não contam).
  RestBaseline? get restBaseline {
    for (final s in sessions) {
      if (s.kind == 'usb' && s.rest != null) return s.rest;
    }
    return null;
  }

  void addSession(SessionInfo s) => sessions.add(s);

  Map<String, Object?> toJson() => {
    'device': device,
    'toolchain': toolchain,
    'seed': seed,
    'thresholds': thresholds,
    'readerVersions': readerVersions,
    if (galleyCommit != null) 'galleyCommit': galleyCommit,
    if (galleyTag != null) 'galleyTag': galleyTag,
    if (targetPlatform != null) 'targetPlatform': targetPlatform,
    if (targetAbi != null) 'targetAbi': targetAbi,
    'bookSha256': bookSha256,
    'apkSha256': apkSha256,
    'sessions': [for (final s in sessions) s.toJson()],
    if (restBaseline != null) 'restBaseline': restBaseline!.toJson(),
    'conditionDifferences': conditionDifferences,
    'buildFailures': [for (final b in buildFailures) b.toJson()],
    if (frozen != null) 'frozen': frozen!.toJson(),
    'thresholdOverrides': [for (final o in thresholdOverrides) o.toJson()],
    'assets': assets,
  };

  static CampaignInfo load(String path) {
    final j = jsonDecode(File(path).readAsStringSync());
    return CampaignInfo.fromJson((j as Map).cast<String, Object?>());
  }

  void save(String path) {
    File(path).parent.createSync(recursive: true);
    File(path).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n',
    );
  }
}
