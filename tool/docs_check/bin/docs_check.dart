// `cd tool/docs_check && dart run docs_check [--repo <dir>] [--commit <sha>]
// [--write-manifest <arquivo>] [--remote [url]]`.
import 'dart:io';

import 'package:docs_check/docs_check.dart';

Future<void> main(List<String> args) async {
  exitCode = await runDocsCheck(args, out: stdout, err: stderr);
}
