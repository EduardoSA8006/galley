import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';
import 'reader_page.dart';

/// Fundo do tema padrão do Galley (`kDefaultPageBackground`).
const _fundo = Color(0xFFFFFFFF);

void main() => runBench(
  background: _fundo,
  reader: (launch) => GalleyReaderPage(launch: launch, background: _fundo),
);
