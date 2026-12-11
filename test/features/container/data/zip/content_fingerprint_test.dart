import 'dart:convert';
import 'dart:typed_data';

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

// Calculado por script Python independente (FNV-1a 64 sobre os bytes de D1).
const _golden = '2bc516e6bca1c0fa';

// Segundo golden, de outro script Python independente (caminho não ASCII e
// tamanho descomprimido acima de 2^32): `Imagens/ação.jpg` presente (crc
// 0xDEADBEEF, 5000000000 bytes) e `texto.xhtml` ausente, OPF `<package/>`.
const _goldenNonAscii = 'd0ac12c3a8371216';

final _opf = Uint8List.fromList(utf8.encode('<package/>'));

String fp({
  Uint8List? opf,
  required List<String> paths,
  required Map<String, ZipEntry> entries,
}) => computeContentFingerprint(
  opfBytes: opf ?? _opf,
  manifestPaths: paths,
  entryOf: (p) => entries[p],
);

void main() {
  final base = {
    'a': entry('a', 0x11111111, 10),
    'b': entry('b', 0x22222222, 20),
  };
  String baseFp() => fp(paths: ['a', 'b'], entries: base);

  test('golden: bytes de D1 escritos à mão (caso mínimo)', () {
    // OPF `<package/>`; 'a' presente (crc 0x01020304, tamanho 5); 'b' ausente.
    final bytes = <int>[
      ...ascii.encode('galley-cf1'), 0x00, // cabeçalho, 11 bytes
      10, 0, 0, 0, 0, 0, 0, 0, // tamanho do OPF (u64 LE)
      ...ascii.encode('<package/>'),
      2, 0, 0, 0, // 2 caminhos (u32 LE)
      1, 0, 0, 0, 0x61, // 'a'
      0x01, 0x04, 0x03, 0x02, 0x01, 5, 0, 0, 0, 0, 0, 0, 0,
      1, 0, 0, 0, 0x62, // 'b'
      0x00, // ausente
    ];
    expect(bytes.length, 11 + 8 + 10 + 4 + 5 + 13 + 5 + 1);
    expect(fnv1a64Hex(bytes), _golden);
    expect(
      fp(paths: ['a', 'b'], entries: {'a': entry('a', 0x01020304, 5)}),
      _golden,
    );
  });

  test('golden 2: caminho não ASCII e tamanho acima de 2^32', () {
    expect(
      fp(
        paths: ['texto.xhtml', 'Imagens/ação.jpg'],
        entries: {
          'Imagens/ação.jpg': entry('Imagens/ação.jpg', 0xDEADBEEF, 5000000000),
        },
      ),
      _goldenNonAscii,
    );
  });

  test('formato galley-cf1: igual ao hash da entrada montada no teste', () {
    final opf = _opf;
    final present = {
      'b.xhtml': entry('b.xhtml', 0xDEADBEEF, 123456789012),
      'Imagens/ação.jpg': entry('Imagens/ação.jpg', 7, 42),
    };
    final h = Fnv1a64()
      ..addBytes(ascii.encode('galley-cf1'))
      ..addByte(0)
      ..addUint64(opf.length)
      ..addBytes(opf)
      ..addUint32(3);
    for (final p in ['Imagens/ação.jpg', 'b.xhtml', 'falta.css']) {
      final b = utf8.encode(p);
      h
        ..addUint32(b.length)
        ..addBytes(b);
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
    expect(
      fp(paths: ['b.xhtml', 'Imagens/ação.jpg', 'falta.css'], entries: present),
      h.toHex(),
    );
  });

  test('16 hex minúsculos', () {
    expect(baseFp(), matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('ordem dos caminhos não importa', () {
    expect(fp(paths: ['b', 'a'], entries: base), baseFp());
  });

  test('caminho repetido entra uma vez', () {
    expect(fp(paths: ['a', 'a', 'b'], entries: base), baseFp());
  });

  group('mudam a impressão', () {
    test('1 byte do OPF', () {
      final opf = Uint8List.fromList(utf8.encode('<package />'));
      expect(fp(opf: opf, paths: ['a', 'b'], entries: base), isNot(baseFp()));
    });
    test('CRC de um item', () {
      final e = {...base, 'a': entry('a', 0x11111112, 10)};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('tamanho de um item', () {
      final e = {...base, 'a': entry('a', 0x11111111, 11)};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('nome de um item', () {
      final e = {...base, 'c': base['a']!}..remove('a');
      expect(fp(paths: ['c', 'b'], entries: e), isNot(baseFp()));
    });
    test('item presente passa a ausente', () {
      final e = {'a': base['a']!};
      expect(fp(paths: ['a', 'b'], entries: e), isNot(baseFp()));
    });
    test('um caminho a mais', () {
      expect(fp(paths: ['a', 'b', 'c'], entries: base), isNot(baseFp()));
    });
  });

  test('entryOf é chamado só com caminhos do manifest', () {
    final calls = <String>[];
    computeContentFingerprint(
      opfBytes: _opf,
      manifestPaths: ['b', 'a', 'b'],
      entryOf: (p) {
        calls.add(p);
        return base[p];
      },
    );
    expect(calls.toSet(), {'a', 'b'});
    expect(calls.length, 2);
  });

  test('sem caminhos: só cabeçalho, OPF e contagem zero', () {
    final h = Fnv1a64()
      ..addBytes(ascii.encode('galley-cf1'))
      ..addByte(0)
      ..addUint64(_opf.length)
      ..addBytes(_opf)
      ..addUint32(0);
    expect(fp(paths: [], entries: {}), h.toHex());
  });
}
