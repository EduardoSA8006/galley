// `trace_processor_shell` fixado (F16): download conferido por `sha256`,
// consultas de `perfetto/*.sql` com parâmetros e a leitura do CSV que ele
// imprime (spec §10.4, §10.7).

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../build/build_host.dart' show ProcessRunner;
import '../config/campaign_config.dart';
import '../paths.dart';

/// Consultas do harness, em `readers/perfetto/`.
const List<String> perfettoSqlFiles = [
  'layers.sql',
  'buffer_tx.sql',
  'input.sql',
  'markers.sql',
  'cpu.sql',
  'clock.sql',
  'input_inject.sql',
];

/// Nome do binário dentro do zip da release (`linux-amd64/…`).
const String _binaryName = 'trace_processor_shell';

/// Texto de `readers/perfetto/<name>`.
String loadPerfettoSql(String name) =>
    File(p.join(readersRoot().path, 'perfetto', name)).readAsStringSync();

/// Garante o `trace_processor_shell` da versão de [s] em [cache] (o `.tools/`
/// do harness, fora do git) e devolve o arquivo.
///
/// Se `cache/trace_processor_shell-<versão>` existe e o `sha256` bate com
/// `traceProcessorSha256`, usa. Senão baixa o zip de `traceProcessorUrl`
/// (`http(s)://` ou `file://`), confere `traceProcessorZipSha256`, extrai o
/// único `trace_processor_shell` do zip, confere `traceProcessorSha256` e
/// marca executável. Qualquer `sha256` divergente → [StateError], e nada
/// fica no cache.
Future<File> ensureTraceProcessor(ToolsSpec s, Directory cache) async {
  if (s.traceProcessorVersion.isEmpty ||
      s.traceProcessorUrl.isEmpty ||
      s.traceProcessorZipSha256.isEmpty ||
      s.traceProcessorSha256.isEmpty) {
    throw StateError('campaign.yaml: tools.traceProcessor* não preenchido');
  }
  final target = File(
    p.join(cache.path, '$_binaryName-${s.traceProcessorVersion}'),
  );
  if (target.existsSync()) {
    if (_sha(target.readAsBytesSync()) == s.traceProcessorSha256) {
      return target;
    }
    // Binário adulterado ou de outra versão: sai antes do download, para
    // não ficar no cache se o download falhar.
    target.deleteSync();
  }

  final zip = await _download(Uri.parse(s.traceProcessorUrl));
  final zipSha = _sha(zip);
  if (zipSha != s.traceProcessorZipSha256) {
    throw StateError(
      'sha256 do zip do trace_processor divergente: $zipSha '
      '(esperado ${s.traceProcessorZipSha256})',
    );
  }
  final entries = [
    for (final f in ZipDecoder().decodeBytes(zip).files)
      if (f.isFile && p.posix.basename(f.name) == _binaryName) f,
  ];
  if (entries.length != 1) {
    throw StateError(
      'zip do trace_processor: esperado um $_binaryName, '
      'achei ${entries.map((e) => e.name).toList()}',
    );
  }
  final bin = entries.single.readBytes()!;
  final binSha = _sha(bin);
  if (binSha != s.traceProcessorSha256) {
    throw StateError(
      'sha256 do $_binaryName (${entries.single.name}) divergente: $binSha '
      '(esperado ${s.traceProcessorSha256})',
    );
  }

  cache.createSync(recursive: true);
  final tmp = File('${target.path}.part');
  try {
    tmp.writeAsBytesSync(bin, flush: true);
    final chmod = await Process.run('chmod', ['755', tmp.path]);
    if (chmod.exitCode != 0) {
      throw StateError('chmod falhou: ${chmod.stderr}');
    }
    tmp.renameSync(target.path);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
  return target;
}

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Future<Uint8List> _download(Uri uri) async {
  if (uri.scheme == 'file') return File.fromUri(uri).readAsBytesSync();
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw StateError('origem do trace_processor não suportada: $uri');
  }
  final client = HttpClient();
  try {
    final res = await (await client.getUrl(uri)).close();
    if (res.statusCode != 200) {
      throw StateError('download de $uri: HTTP ${res.statusCode}');
    }
    final b = BytesBuilder(copy: false);
    await res.forEach(b.add);
    return b.takeBytes();
  } finally {
    client.close(force: true);
  }
}

/// Roda [sql] sobre [trace] e devolve o CSV do `stdout`.
///
/// Usa o subcomando `query` com `--no-agent --format csv` (rodando sob um
/// agente de código o `trace_processor_shell` trocaria para tabelas markdown
/// cortadas). O SQL vai por arquivo (`-f`): como argumento, um SQL que começa
/// com comentário `--` seria lido como opção. Saída ≠ 0 → [StateError] com o
/// `stderr`.
Future<String> query(
  File tp,
  File trace,
  String sql, {
  required ProcessRunner run,
}) async {
  final dir = Directory.systemTemp.createTempSync('bench_tp_query');
  try {
    final file = File(p.join(dir.path, 'query.sql'))..writeAsStringSync(sql);
    final r = await run(tp.path, [
      'query',
      '--quiet',
      '--no-agent',
      '--format',
      'csv',
      '-f',
      file.path,
      trace.path,
    ]);
    if (r.exitCode != 0) {
      throw StateError(
        'trace_processor_shell saiu com ${r.exitCode}: ${r.stderr}',
      );
    }
    return r.stdout as String;
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// Troca cada `$nome` de [sql] pelo valor em [params]: texto vira literal
/// SQL entre aspas simples (aspas dobradas), inteiro vira número, lista de
/// inteiros vira `a, b, c` (vazia → `-1`, que não casa com nenhum pid).
///
/// `$` seguido de algo que não é letra (ex.: o `$` de uma regex) fica como
/// está. Linhas só de comentário (`-- …`) saem antes da troca, então um
/// `$nome` citado num comentário não exige valor. Parâmetro sem valor →
/// [ArgumentError].
String renderSql(String sql, Map<String, Object> params) => sql
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('--'))
    .join('\n')
    .replaceAllMapped(RegExp(r'\$([A-Za-z][A-Za-z0-9_]*)'), (m) {
      final name = m.group(1)!;
      final v = params[name];
      return switch (v) {
        null => throw ArgumentError.value(name, 'params', 'sem valor'),
        final String s => "'${s.replaceAll("'", "''")}'",
        final int i => '$i',
        final List<int> l => l.isEmpty ? '-1' : l.join(', '),
        _ => throw ArgumentError.value(v, name, 'tipo não suportado'),
      };
    });

/// Linhas do CSV do `trace_processor_shell` (cabeçalho → valor).
///
/// O CSV dele não escapa aspas dentro do texto (`"a, "b""`): um campo entre
/// aspas termina na aspa seguida de vírgula ou de fim de linha. Limite: um
/// texto que contenha `",` é cortado ali (improvável em nomes de camada e
/// de fatia). `"[NULL]"` vira `null`. Sem cabeçalho ou linha com nº de campos diferente →
/// [FormatException].
List<Map<String, String?>> parseQueryCsv(String csv) {
  final lines = csv
      .split('\n')
      .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) throw const FormatException('CSV sem cabeçalho');
  final header = _fields(lines.first).map((f) => f ?? '').toList();
  return [
    for (final line in lines.skip(1))
      () {
        final fs = _fields(line);
        if (fs.length != header.length) {
          throw FormatException(
            'CSV: ${fs.length} campos, esperado ${header.length}',
            line,
          );
        }
        return {for (var i = 0; i < fs.length; i++) header[i]: fs[i]};
      }(),
  ];
}

List<String?> _fields(String line) {
  final out = <String?>[];
  var i = 0;
  while (true) {
    if (i < line.length && line[i] == '"') {
      // Fecha na aspa seguida de vírgula ou do fim da linha.
      var j = i + 1;
      while (true) {
        j = line.indexOf('"', j);
        if (j < 0) throw FormatException('CSV: aspas sem fechar', line);
        if (j + 1 == line.length || line[j + 1] == ',') break;
        j++;
      }
      final v = line.substring(i + 1, j);
      out.add(v == '[NULL]' ? null : v);
      i = j + 1;
    } else {
      final j = line.indexOf(',', i);
      final v = line.substring(i, j < 0 ? line.length : j);
      out.add(v == '[NULL]' ? null : v);
      i = j < 0 ? line.length : j;
    }
    if (i >= line.length) break;
    i++; // vírgula
    if (i == line.length) {
      out.add('');
      break;
    }
  }
  return out;
}

/// Coluna obrigatória de uma linha do [parseQueryCsv].
String requireColumn(Map<String, String?> row, String name) {
  if (!row.containsKey(name)) {
    throw FormatException('CSV: coluna "$name" ausente');
  }
  final v = row[name];
  if (v == null) throw FormatException('CSV: "$name" nulo');
  return v;
}

/// Coluna inteira obrigatória.
int requireInt(Map<String, String?> row, String name) {
  final v = requireColumn(row, name);
  return int.tryParse(v) ??
      (throw FormatException('CSV: "$name" não é inteiro', v));
}

/// Coluna numérica obrigatória.
double requireDouble(Map<String, String?> row, String name) {
  final v = requireColumn(row, name);
  return double.tryParse(v) ??
      (throw FormatException('CSV: "$name" não é número', v));
}

/// Confere que o cabeçalho de [csv] tem [columns] (vale também para CSV só
/// com o cabeçalho, sem linhas).
void requireHeader(String csv, List<String> columns) {
  final first = csv
      .split('\n')
      .firstWhere(
        (l) => l.trim().isNotEmpty,
        orElse: () => throw const FormatException('CSV sem cabeçalho'),
      );
  final header = _fields(first.trimRight());
  for (final c in columns) {
    if (!header.contains(c)) {
      throw FormatException('CSV: coluna "$c" ausente', first);
    }
  }
}
