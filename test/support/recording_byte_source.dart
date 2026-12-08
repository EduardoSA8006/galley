import 'dart:typed_data';

import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';

/// [ByteSource] que repassa as leituras a [_inner] e guarda cada
/// `(offset, length)` pedido, além de se foi fechada (apenas uso em testes).
final class RecordingByteSource implements ByteSource {
  /// Envolve [_inner].
  RecordingByteSource(this._inner);

  final ByteSource _inner;
  final List<(int, int)> _reads = [];
  bool _closed = false;

  /// Leituras pedidas, na ordem, como `(offset, length)`.
  List<(int, int)> get reads => List.unmodifiable(_reads);

  /// Se [close] foi chamado.
  bool get closed => _closed;

  @override
  int get length => _inner.length;

  @override
  Future<Uint8List> read(int offset, int length) {
    _reads.add((offset, length));
    return _inner.read(offset, length);
  }

  @override
  Future<void> close() {
    _closed = true;
    return _inner.close();
  }
}

/// Nomes das entradas de [epub] cujo intervalo local (do cabeçalho local até
/// o início da próxima entrada, ou do diretório central) contém algum
/// `offset` que [source] leu depois de ler o diretório central.
///
/// Abre o zip à parte, sobre os mesmos bytes, para obter os
/// `localHeaderOffset`.
Future<List<String>> entriesRead(
  Uint8List epub,
  RecordingByteSource source,
) async {
  final archive = await ZipArchive.open(MemoryByteSource(epub));
  final entries = [...archive.entries]
    ..sort((a, b) => a.localHeaderOffset.compareTo(b.localHeaderOffset));
  final directoryStart = _centralDirectoryOffset(epub);
  // Leituras do EOCD e do diretório central ficam no fim do arquivo; as de
  // conteúdo caem antes do diretório.
  final offsets = [
    for (final (offset, _) in source.reads)
      if (offset < directoryStart) offset,
  ];
  final names = <String>[];
  for (var i = 0; i < entries.length; i++) {
    final start = entries[i].localHeaderOffset;
    final end = i + 1 < entries.length
        ? entries[i + 1].localHeaderOffset
        : directoryStart;
    if (offsets.any((o) => o >= start && o < end)) names.add(entries[i].name);
  }
  await archive.close();
  return names;
}

int _centralDirectoryOffset(Uint8List zip) {
  final data = ByteData.sublistView(zip);
  for (var i = zip.length - 22; i >= 0; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      return data.getUint32(i + 16, Endian.little);
    }
  }
  throw StateError('EOCD não encontrado');
}
