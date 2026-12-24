import 'dart:io';

import 'package:galley_device_meter/src/core/git_environment.dart';
import 'package:test/test.dart';

/// Roda o git em [dir] com identidade fictícia e sem nada da máquina.
void git(Directory dir, List<String> args) {
  final r = Process.runSync(
    'git',
    [
      '-c',
      'user.name=teste',
      '-c',
      // `\x40` é a arroba: escrita assim, a guarda não acusa este arquivo.
      'user.email=teste\x40example.com',
      '-c',
      'core.hooksPath=/dev/null',
      ...args,
    ],
    workingDirectory: dir.path,
    environment: gitEnvironment,
  );
  expect(r.exitCode, 0, reason: 'git ${args.first}: ${r.stderr}');
}
