/// Gravação que nunca deixa metade do arquivo.
library;

import 'dart:io';

/// Grava [text] em [target] por um arquivo temporário e uma troca de nome.
void writeAtomic(File target, String text) {
  target.parent.createSync(recursive: true);
  File('${target.path}.parcial')
    ..writeAsStringSync(text, flush: true)
    ..renameSync(target.path);
}
