import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/hash/fnv1a.dart';
import 'package:galley/src/features/container/data/zip/content_fingerprint.dart';
import 'package:galley/src/features/container/data/zip/zip_entry.dart';

ZipEntry entry(String name, int crc, int size) => ZipEntry(
  name: name,
  method: 8,
  // Diferente do tamanho descomprimido: usar o campo errado quebra os testes.
  compressedSize: size ~/ 2 + 1,
  uncompressedSize: size,
  crc32: crc,
  localHeaderOffset: 0,
  isEncrypted: false,
);

// Calculado por script Python independente (FNV-1a 64 sobre os 41 bytes do
// caso mínimo, escritos à mão no primeiro teste).
const _golden = 'dc51a45bab446654';

// Segundo golden, do mesmo script Python independente: OPF com CRC
// 0x12345678 e 777 bytes; manifest, nesta ordem, `texto.xhtml` ausente,
// `Imagens/ação.jpg` presente (CRC 0xDEADBEEF, 5000000000 bytes, acima de
// 2^32) e `b.xhtml` presente (CRC 7, 42 bytes).
const _goldenNonAscii = '98bed6be214287fe';

final _opf = entry('OEBPS/content.opf', 0xAABBCCDD, 10);

String fp({
  ZipEntry? opf,
  required List<String> paths,
  required Map<String, ZipEntry> entries,
}) => computeContentFingerprint(
  opfEntry: opf ?? _opf,
  manifestPaths: paths,
  entryOf: (p) => entries[p],
);

void main() {
  final base = {
    'a': entry('a', 0x11111111, 10),
    'b': entry('b', 0x22222222, 20),
  };
  String baseFp() => fp(paths: ['a', 'b'], entries: base);

  test('golden: bytes do galley-cf1 escritos à mão (caso mínimo)', () {
    // OPF com CRC 0xAABBCCDD e 10 bytes; 'a' presente (CRC 0x01020304,
    // tamanho 5); 'b' ausente.
    final bytes = <int>[
      ...ascii.encode('galley-cf1'), 0x00, // cabeçalho, 11 bytes
      0xDD, 0xCC, 0xBB, 0xAA, // CRC-32 do OPF (u32 LE)
      10, 0, 0, 0, 0, 0, 0, 0, // tamanho do OPF (u64 LE)
      2, 0, 0, 0, // 2 itens no manifest (u32 LE)
      0x01, 0x04, 0x03, 0x02, 0x01, 5, 0, 0, 0, 0, 0, 0, 0, // 'a'
      0x00, // 'b' ausente
    ];
    expect(bytes.length, 11 + 12 + 4 + 13 + 1);
    expect(fnv1a64Hex(bytes), _golden);
    expect(
      fp(paths: ['a', 'b'], entries: {'a': entry('a', 0x01020304, 5)}),
      _golden,
    );
  });

  test('golden 2: nome não ASCII, item ausente e tamanho acima de 2^32', () {
    expect(
      fp(
        opf: entry('content.opf', 0x12345678, 777),
        paths: ['texto.xhtml', 'Imagens/ação.jpg', 'b.xhtml'],
        entries: {
          'Imagens/ação.jpg': entry('Imagens/ação.jpg', 0xDEADBEEF, 5000000000),
          'b.xhtml': entry('b.xhtml', 7, 42),
        },
      ),
      _goldenNonAscii,
    );
  });

  test('formato galley-cf1: igual ao hash da entrada montada no teste', () {
    final present = {
      'b.xhtml': entry('b.xhtml', 0xDEADBEEF, 123456789012),
      'Imagens/ação.jpg': entry('Imagens/ação.jpg', 7, 42),
    };
    final paths = ['b.xhtml', 'Imagens/ação.jpg', 'falta.css', 'b.xhtml'];
    final h = Fnv1a64()
      ..addBytes(ascii.encode('galley-cf1'))
      ..addByte(0)
      ..addUint32(_opf.crc32)
      ..addUint64(_opf.uncompressedSize)
      ..addUint32(paths.length);
    for (final p in paths) {
      final e = present[p];
      if (e == null) {
        h.addByte(0);
      } else {
        h
          ..addByte(1)
          ..addUint32(e.crc32)
          ..addUint64(e.uncompressedSize);
      }
    }
    expect(fp(paths: paths, entries: present), h.toHex());
  });

  test('16 hex minúsculos', () {
    expect(baseFp(), matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('itens na ordem do manifest: trocar a ordem muda', () {
    // No livro, trocar a ordem também muda o OPF (e o CRC dele).
    expect(fp(paths: ['b', 'a'], entries: base), isNot(baseFp()));
  });

  test('caminho repetido entra cada vez, na ordem', () {
    expect(fp(paths: ['a', 'a', 'b'], entries: base), isNot(baseFp()));
    expect(
      fp(paths: ['a', 'a', 'b'], entries: base),
      isNot(fp(paths: ['a', 'b', 'b'], entries: base)),
    );
  });

  test('o texto do caminho não entra: só a entrada achada', () {
    // Renomear um item muda o OPF; com o mesmo OPF, o nome não conta.
    final e = {...base, 'c': base['a']!}..remove('a');
    expect(fp(paths: ['c', 'b'], entries: e), baseFp());
  });

  group('mudam a impressão', () {
    test('CRC do OPF', () {
      expect(
        fp(
          opf: entry('OEBPS/content.opf', 0xAABBCCDE, 10),
          paths: ['a', 'b'],
          entries: base,
        ),
        isNot(baseFp()),
      );
    });
    test('tamanho do OPF', () {
      expect(
        fp(
          opf: entry('OEBPS/content.opf', 0xAABBCCDD, 11),
          paths: ['a', 'b'],
          entries: base,
        ),
        isNot(baseFp()),
      );
    });
    test('CRC de um item', () {
      final e = {...base, 'a': entry('a', 0x11111112, 10)};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('tamanho de um item', () {
      final e = {...base, 'a': entry('a', 0x11111111, 11)};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('item presente passa a ausente', () {
      final e = {'a': base['a']!};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('um caminho a mais', () {
      expect(fp(paths: ['a', 'b', 'c'], entries: base), isNot(baseFp()));
    });
  });

  test('nome e compressão da entrada do OPF não contam', () {
    final other = ZipEntry(
      name: 'outro/pacote.opf',
      method: 0,
      compressedSize: 10,
      uncompressedSize: 10,
      crc32: 0xAABBCCDD,
      localHeaderOffset: 999,
      isEncrypted: false,
    );
    expect(fp(opf: other, paths: ['a', 'b'], entries: base), baseFp());
  });

  test('entryOf é chamado uma vez por item, na ordem do manifest', () {
    final calls = <String>[];
    computeContentFingerprint(
      opfEntry: _opf,
      manifestPaths: ['b', 'a', 'b'],
      entryOf: (p) {
        calls.add(p);
        return base[p];
      },
    );
    expect(calls, ['b', 'a', 'b']);
  });

  test('sem itens: só cabeçalho, OPF e contagem zero', () {
    final h = Fnv1a64()
      ..addBytes(ascii.encode('galley-cf1'))
      ..addByte(0)
      ..addUint32(_opf.crc32)
      ..addUint64(_opf.uncompressedSize)
      ..addUint32(0);
    expect(fp(paths: [], entries: {}), h.toHex());
  });
}
