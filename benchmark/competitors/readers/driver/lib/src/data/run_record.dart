import '../config/campaign_config.dart';

/// Uma linha do `runs.csv` (§13): uma medida de uma execução.
///
/// Métricas por gesto entram como agregado da execução (mediana por gesto,
/// soma, fração); o detalhe por gesto fica em `runs/<run_id>.json`. Execução
/// inválida grava **uma** linha com `metric = 'run'`, `value = null`,
/// `valid = false` e o motivo.
final class RunRecord {
  const RunRecord({
    required this.session,
    required this.round,
    required this.orderPos,
    required this.reader,
    required this.readerVersion,
    required this.book,
    required this.scenario,
    required this.metric,
    required this.value,
    required this.unit,
    required this.runId,
    required this.valid,
    required this.invalidReason,
    required this.cpuTempStart,
    required this.cpuTempEnd,
    required this.battTempStart,
    required this.battLevel,
    required this.charging,
    required this.timestamp,
  });

  /// Linha de uma execução inválida (`metric = 'run'`, sem valor).
  factory RunRecord.invalid({
    required int session,
    required int round,
    required int orderPos,
    required String reader,
    required String readerVersion,
    required String book,
    required Scenario scenario,
    required String runId,
    required String reason,
    required DateTime timestamp,
    double? cpuTempStart,
    double? cpuTempEnd,
    double? battTempStart,
    int? battLevel,
    bool? charging,
  }) => RunRecord(
    session: session,
    round: round,
    orderPos: orderPos,
    reader: reader,
    readerVersion: readerVersion,
    book: book,
    scenario: scenario,
    metric: 'run',
    value: null,
    unit: '',
    runId: runId,
    valid: false,
    invalidReason: reason,
    cpuTempStart: cpuTempStart,
    cpuTempEnd: cpuTempEnd,
    battTempStart: battTempStart,
    battLevel: battLevel,
    charging: charging,
    timestamp: timestamp,
  );

  final int session;
  final int round;
  final int orderPos;
  final String reader;
  final String readerVersion;
  final String book;
  final Scenario scenario;
  final String metric;
  final double? value;
  final String unit;
  final String runId;
  final bool valid;
  final String? invalidReason;
  final double? cpuTempStart;
  final double? cpuTempEnd;
  final double? battTempStart;
  final int? battLevel;
  final bool? charging;
  final DateTime timestamp;

  /// Cópia com campos trocados (usada pelo `analyze` ao reanalisar).
  RunRecord copyWith({
    double? value,
    bool clearValue = false,
    bool? valid,
    String? invalidReason,
    bool clearInvalidReason = false,
  }) => RunRecord(
    session: session,
    round: round,
    orderPos: orderPos,
    reader: reader,
    readerVersion: readerVersion,
    book: book,
    scenario: scenario,
    metric: metric,
    value: clearValue ? null : (value ?? this.value),
    unit: unit,
    runId: runId,
    valid: valid ?? this.valid,
    invalidReason: clearInvalidReason
        ? null
        : (invalidReason ?? this.invalidReason),
    cpuTempStart: cpuTempStart,
    cpuTempEnd: cpuTempEnd,
    battTempStart: battTempStart,
    battLevel: battLevel,
    charging: charging,
    timestamp: timestamp,
  );
}
