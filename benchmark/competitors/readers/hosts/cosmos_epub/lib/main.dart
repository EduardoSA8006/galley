import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';
import 'reader_page.dart';

const _fundo = Color(0xFFFFFFFF);

void main() => runBench(
  background: _fundo,
  reader: (launch) => CosmosEpubReaderPage(launch: launch, background: _fundo),
);
