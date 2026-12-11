// `cd tool/release && dart run release check|notes ...` (ver `lib/src/cli.dart`).
import 'dart:io';

import 'package:release/release.dart';

Future<void> main(List<String> args) async {
  exitCode = await runRelease(args, out: stdout, err: stderr);
}
