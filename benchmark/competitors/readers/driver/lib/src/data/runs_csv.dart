import 'dart:io';

import '../config/campaign_config.dart';
import 'run_record.dart';

/// Cabeçalho do `runs.csv` (§13), na ordem dos campos do `RunRecord`.
const List<String> runsCsvHeader = [
  'session',
  'round',
  'order_pos',
  'reader',
  'reader_version',
  'book',
  'scenario',
  'metric',
  'value',
  'unit',
  'run_id',
  'valid',
  'invalid_reason',
  'cpu_temp_start',
  'cpu_temp_end',
  'batt_temp_start',
  'batt_level',
  'charging',
  'timestamp',
];

/// Acrescenta linhas ao `runs.csv`; cria o cabeçalho se o arquivo não existe
/// (ou está vazio). Nunca reescreve linhas.
void appendRuns(File f, List<RunRecord> rs) {
  final buf = StringBuffer();
  if (!f.existsSync() || f.lengthSync() == 0) {
    f.parent.createSync(recursive: true);
    buf.write('${runsCsvHeader.join(',')}\n');
  }
  for (final r in rs) {
    buf.write('${_encodeRow(_toFields(r))}\n');
  }
  f.writeAsStringSync(buf.toString(), mode: FileMode.append, flush: true);
}

/// Reescreve o arquivo inteiro (grava num temporário ao lado e renomeia).
/// Só o `analyze` usa.
void rewriteRuns(File f, List<RunRecord> rs) {
  f.parent.createSync(recursive: true);
  final buf = StringBuffer('${runsCsvHeader.join(',')}\n');
  for (final r in rs) {
    buf.write('${_encodeRow(_toFields(r))}\n');
  }
  final tmp = File('${f.path}.tmp');
  tmp.writeAsStringSync(buf.toString(), flush: true);
  tmp.renameSync(f.path);
}

/// Lê o `runs.csv`; arquivo inexistente = lista vazia.
List<RunRecord> readRuns(File f) {
  if (!f.existsSync()) return const [];
  final rows = _parseCsv(f.readAsStringSync());
  if (rows.isEmpty) return const [];
  final header = rows.first;
  if (header.length != runsCsvHeader.length ||
      !_sameList(header, runsCsvHeader)) {
    throw FormatException('${f.path}: cabeçalho inesperado: $header');
  }
  final out = <RunRecord>[];
  for (var i = 1; i < rows.length; i++) {
    final row = rows[i];
    if (row.length != runsCsvHeader.length) {
      throw FormatException(
        '${f.path}: linha ${i + 1} com ${row.length} campos '
        '(esperado ${runsCsvHeader.length})',
      );
    }
    out.add(_fromFields(row));
  }
  return out;
}

/// Quantidade de `runId` distintos válidos da célula.
int validRuns(
  List<RunRecord> rs, {
  required String reader,
  required String book,
  required Scenario scenario,
}) => {
  for (final r in rs)
    if (r.valid &&
        r.reader == reader &&
        r.book == book &&
        r.scenario == scenario)
      r.runId,
}.length;

/// Maior `round` daquele cenário; 0 se nenhum.
int lastRound(List<RunRecord> rs, Scenario scenario) {
  var max = 0;
  for (final r in rs) {
    if (r.scenario == scenario && r.round > max) max = r.round;
  }
  return max;
}

bool _sameList(List<String> a, List<String> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<String> _toFields(RunRecord r) => [
  '${r.session}',
  '${r.round}',
  '${r.orderPos}',
  r.reader,
  r.readerVersion,
  r.book,
  r.scenario.cliName,
  r.metric,
  r.value == null ? '' : '${r.value}',
  r.unit,
  r.runId,
  '${r.valid}',
  r.invalidReason ?? '',
  r.cpuTempStart == null ? '' : '${r.cpuTempStart}',
  r.cpuTempEnd == null ? '' : '${r.cpuTempEnd}',
  r.battTempStart == null ? '' : '${r.battTempStart}',
  r.battLevel == null ? '' : '${r.battLevel}',
  r.charging == null ? '' : '${r.charging}',
  r.timestamp.toUtc().toIso8601String(),
];

RunRecord _fromFields(List<String> f) {
  double? dbl(String s) => s.isEmpty ? null : double.parse(s);
  return RunRecord(
    session: int.parse(f[0]),
    round: int.parse(f[1]),
    orderPos: int.parse(f[2]),
    reader: f[3],
    readerVersion: f[4],
    book: f[5],
    scenario: Scenario.parse(f[6]),
    metric: f[7],
    value: dbl(f[8]),
    unit: f[9],
    runId: f[10],
    valid: f[11] == 'true',
    invalidReason: f[12].isEmpty ? null : f[12],
    cpuTempStart: dbl(f[13]),
    cpuTempEnd: dbl(f[14]),
    battTempStart: dbl(f[15]),
    battLevel: f[16].isEmpty ? null : int.parse(f[16]),
    charging: f[17].isEmpty ? null : f[17] == 'true',
    timestamp: DateTime.parse(f[18]),
  );
}

String _encodeRow(List<String> fields) => fields.map(_encodeField).join(',');

String _encodeField(String s) {
  if (s.contains(',') ||
      s.contains('"') ||
      s.contains('\n') ||
      s.contains('\r')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

/// Leitor de CSV (RFC 4180) com campos entre aspas, aspas duplicadas e
/// quebras de linha dentro de campo.
List<List<String>> _parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var fieldStarted = false;

  void endField() {
    row.add(field.toString());
    field.clear();
    fieldStarted = false;
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
      fieldStarted = true;
    } else if (c == ',') {
      endField();
    } else if (c == '\n') {
      endRow();
    } else if (c == '\r') {
      // ignora; o '\n' seguinte fecha a linha
    } else {
      field.write(c);
      fieldStarted = true;
    }
  }
  if (fieldStarted || field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}
