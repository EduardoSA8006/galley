/// Procura dado pessoal antes de um PR: a checagem do teste mais o serial de
/// cada aparelho ligado, nos arquivos do repositório e nos commits de
/// `origin/main..HEAD`. Mostra só onde está, nunca o valor.
library;

import 'dart:convert';
import 'dart:io';

import 'package:galley_device_meter/src/core/personal_data.dart';

void main() {
  final found = <String>[
    for (final f in packageFiles())
      for (final what in personalDataIn(readForScan(f))) '${f.path}: $what',
  ];

  final serials = _serials();
  if (serials.isNotEmpty) {
    final root = _git(['rev-parse', '--show-toplevel']).trim();
    for (final path in const LineSplitter().convert(
      _git(['-C', root, 'ls-files', '-co', '--exclude-standard']),
    )) {
      final f = File('$root/$path');
      if (!f.existsSync()) continue;
      final text = readForScan(f);
      if (serials.any(text.contains)) found.add('$path: serial ligado');
    }
  }
  for (final commit in const LineSplitter().convert(
    _git(['rev-list', 'origin/main..HEAD']),
  )) {
    final text = _git(['show', '--format=%B', commit]);
    if (serials.any(text.contains)) {
      found.add('commit ${commit.substring(0, 12)}: serial ligado');
    }
  }

  if (found.isEmpty) {
    stdout.writeln('nada encontrado');
  } else {
    found.forEach(stdout.writeln);
    exitCode = 1;
  }
}

List<String> _serials() {
  try {
    final r = Process.runSync('adb', ['devices']);
    if (r.exitCode == 0) return connectedSerials(r.stdout as String);
  } on ProcessException {
    // Sem adb: cai no aviso.
  }
  stderr.writeln('aviso: sem `adb`, os aparelhos ligados não foram conferidos');
  return const [];
}

String _git(List<String> args) {
  final r = Process.runSync(
    'git',
    args,
    stdoutEncoding: const Utf8Codec(allowMalformed: true),
  );
  if (r.exitCode != 0) {
    stderr.writeln('git ${args.first} falhou: ${r.stderr}');
    exit(2);
  }
  return r.stdout as String;
}
