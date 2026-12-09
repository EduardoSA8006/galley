// `cd tool/site && dart run site --commit <sha> --out <dir> [--repo <dir>]`.
import 'dart:io';

import 'package:site/site.dart';

Future<void> main(List<String> args) async {
  exitCode = await runSite(args, out: stdout, err: stderr);
}
