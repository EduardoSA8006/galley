// Impressão do conteúdo de uma edição do EPUB (formato `galley-cf1`).
//
// Entrada do hash FNV-1a 64, nesta ordem:
//   1. `galley-cf1` em ASCII (10 bytes) + 0x00;
//   2. tamanho dos bytes do OPF (u64 LE) e os bytes do OPF crus;
//   3. número de caminhos distintos do manifest (u32 LE);
//   4. para cada caminho distinto, em ordem de `String.compareTo`: tamanho
//      UTF-8 (u32 LE) + bytes UTF-8 do caminho; depois 0x01 + CRC-32 (u32 LE)
//      + tamanho descomprimido (u64 LE) se a entrada existe, ou só 0x00 se
//      falta no zip.
// Saída: 16 dígitos hex minúsculos.
//
// O formato é estável: impressões gravadas pelos apps dependem dele. Mudar
// qualquer coisa aqui exige um campo novo (`galley-cf2`), nunca editar este.

import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/hash/fnv1a.dart';
import 'zip_entry.dart';

/// Calcula a impressão `galley-cf1` a partir dos [opfBytes] e das entradas do
/// diretório central achadas por [entryOf] para cada caminho de
/// [manifestPaths]. Não descomprime nada. Caminhos repetidos entram uma vez;
/// [entryOf] é chamado só com caminhos do manifest, uma vez por caminho.
String computeContentFingerprint({
  required Uint8List opfBytes,
  required Iterable<String> manifestPaths,
  required ZipEntry? Function(String path) entryOf,
}) {
  final paths = manifestPaths.toSet().toList()..sort();
  final hash = Fnv1a64()
    ..addBytes(ascii.encode('galley-cf1'))
    ..addByte(0)
    ..addUint64(opfBytes.length)
    ..addBytes(opfBytes)
    ..addUint32(paths.length);
  for (final path in paths) {
    final bytes = utf8.encode(path);
    hash
      ..addUint32(bytes.length)
      ..addBytes(bytes);
    final entry = entryOf(path);
    if (entry == null) {
      hash.addByte(0);
    } else {
      hash
        ..addByte(1)
        ..addUint32(entry.crc32)
        ..addUint64(entry.uncompressedSize);
    }
  }
  return hash.toHex();
}
