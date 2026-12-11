// Impressão do conteúdo de uma edição do EPUB (formato `galley-cf1`).
//
// Entrada do hash FNV-1a 64, nesta ordem (inteiros em little-endian):
//   1. `galley-cf1` em ASCII (10 bytes) + 0x00;
//   2. CRC-32 (u32) + tamanho descomprimido (u64) da entrada do OPF no
//      diretório central do zip (a entrada de onde o OPF foi lido);
//   3. número de itens do manifest (u32); depois, para cada item na ordem do
//      manifest (sem tirar repetidos, sem ordenar, sem o texto do caminho):
//      0x01 + CRC-32 (u32) + tamanho descomprimido (u64) se a entrada existe,
//      ou só 0x00 se falta no zip.
// Saída: 16 dígitos hex minúsculos.
//
// Só entram metadados do diretório central: nenhum byte do OPF nem dos itens
// passa pelo hash. Os caminhos e a ordem continuam cobertos pelo OPF:
// renomear um item ou reordenar o manifest muda os bytes do OPF e, com eles,
// o CRC-32 dele. A identidade do OPF fica no nível do CRC-32 + tamanho, a
// mesma dos itens. A ordem e a contagem dos itens são as dos itens que o
// parser do OPF aceita (`OpfDocument.manifest`): id repetido mantém o
// primeiro, e href que não resolve é descartado.
//
// O formato é estável: impressões gravadas pelos apps dependem dele. Mudar
// qualquer coisa aqui exige um campo novo (`galley-cf2`), nunca editar este.

import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/hash/fnv1a.dart';
import 'zip_entry.dart';

final Uint8List _header = Uint8List.fromList([
  ...ascii.encode('galley-cf1'),
  0,
]);

/// Calcula a impressão `galley-cf1` a partir da entrada [opfEntry] do OPF e
/// das entradas do diretório central achadas por [entryOf] para cada caminho
/// de [manifestPaths], na ordem do manifest. Não descomprime nada e não lê o
/// texto dos caminhos: [entryOf] é chamado uma vez por item, na ordem,
/// repetidos inclusive.
String computeContentFingerprint({
  required ZipEntry opfEntry,
  required Iterable<String> manifestPaths,
  required ZipEntry? Function(String path) entryOf,
}) {
  final hash = Fnv1a64()
    ..addBytes(_header)
    ..addUint32(opfEntry.crc32)
    ..addUint64(opfEntry.uncompressedSize)
    ..addUint32(manifestPaths.length);
  for (final path in manifestPaths) {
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
