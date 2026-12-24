import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';

import '../../../../support/zip_builder.dart';

/// Fonte que conta leituras e pode falhar sob demanda.
class _SpySource implements ByteSource {
  _SpySource(this.inner, {this.failWith});

  final ByteSource inner;
  final Object? failWith;
  int reads = 0;
  bool failing = false;

  @override
  int get length => inner.length;

  @override
  Future<Uint8List> read(int offset, int length) {
    reads++;
    if (failing && failWith != null) throw failWith!;
    return inner.read(offset, length);
  }

  @override
  Future<void> close() => inner.close();
}

/// Posição (no zip) do cabeçalho do diretório central da entrada [index].
int _cdPos(Uint8List zip, int index) {
  final view = ByteData.sublistView(zip);
  var found = -1;
  for (var i = 0; i + 4 <= zip.length; i++) {
    if (view.getUint32(i, Endian.little) == 0x02014b50) {
      found++;
      if (found == index) return i;
    }
  }
  throw StateError('entrada $index não encontrada');
}

void _patch32(Uint8List zip, int index, int fieldOffset, int value) {
  ByteData.sublistView(zip)
      .setUint32(_cdPos(zip, index) + fieldOffset, value, Endian.little);
}

void _patch16(Uint8List zip, int index, int fieldOffset, int value) {
  ByteData.sublistView(zip)
      .setUint16(_cdPos(zip, index) + fieldOffset, value, Endian.little);
}

/// Fonte que conta os bytes lidos.
class CountingSpy implements ByteSource {
  CountingSpy(this.inner);

  final ByteSource inner;
  int bytesRead = 0;

  @override
  int get length => inner.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final data = await inner.read(offset, length);
    bytesRead += data.length;
    return data;
  }

  @override
  Future<void> close() => inner.close();
}

Future<ZipArchive> _open(
  ByteSource source, {
  ZipLimits limits = const ZipLimits(),
  DiagnosticSink sink = const NullDiagnosticSink(),
}) => ZipArchive.open(source, limits: limits, sink: sink);

final _text = utf8.encode('olá mundo ' * 50);

void main() {
  group('readDetached', () {
    test('limites de tamanho e de razão, antes de ler os dados', () async {
      // A razão só é conferida nas entradas grandes.
      const size = 4 << 20;
      final bytes = (ZipBuilder()..addFile('a', Uint8List(size))).build();
      for (final limits in const [
        ZipLimits(maxEntrySize: size - 1),
        ZipLimits(maxCompressionRatio: 2),
      ]) {
        final spy = _SpySource(MemoryByteSource(bytes));
        final zip = await _open(spy, limits: limits);
        final entry = zip.entry('a')!;
        final before = spy.reads;
        await expectLater(
          zip.readDetached(entry),
          throwsA(isA<ArchiveLimitExceededException>()),
        );
        expect(spy.reads, before);
      }
    });

    // Abaixo e acima do tamanho que vai para o isolate.
    for (final size in [1000, 600 * 1024]) {
      for (final deflate in [true, false]) {
        test('$size bytes, ${deflate ? 'deflate' : 'armazenado'}: os mesmos '
            'de read(), em memória própria', () async {
          final data = List.generate(size, (i) => (i * 31 + i ~/ 7) & 0xFF);
          final zip = (ZipBuilder()..addFile('a', data, deflate: deflate))
              .build();
          final archive = await ZipArchive.open(MemoryByteSource(zip));
          final bytes = await archive.readDetached(archive.entry('a')!);
          expect(bytes, data);
          expect(bytes.buffer.lengthInBytes, lessThan(size + 64));
          expect(identical(bytes.buffer, zip.buffer), isFalse);
          await archive.close();
          await expectLater(
            () => archive.readDetached(archive.entry('a')!),
            throwsA(isA<BookClosedException>()),
          );
        });

        test('$size bytes, ${deflate ? 'deflate' : 'armazenado'}: CRC '
            'errado e dados corrompidos como em read()', () async {
          final zip =
              (ZipBuilder()
                    ..addFile('a', List.filled(size, 7), deflate: deflate))
                  .build();
          final wrong = Uint8List.fromList(zip);
          _patch32(wrong, 0, 16, 1);
          final sink = CollectingDiagnosticSink();
          final archive = await ZipArchive.open(
            MemoryByteSource(wrong),
            sink: sink,
          );
          expect(
            await archive.readDetached(archive.entry('a')!),
            hasLength(size),
          );
          expect(sink.diagnostics.single.code, DiagnosticCodes.zipCrcMismatch);
          if (!deflate) return;
          final short = Uint8List.fromList(zip);
          _patch32(short, 0, 24, size - 1);
          final bad = await ZipArchive.open(MemoryByteSource(short));
          await expectLater(
            () => bad.readDetached(bad.entry('a')!),
            throwsA(isA<CorruptArchiveException>()),
          );
        });
      }
    }
  });

  group('conteúdo', () {
    for (final deflate in [false, true]) {
      test('lê entrada ${deflate ? 'deflate' : 'stored'}', () async {
        final zip = await _open(
          MemoryByteSource(
            (ZipBuilder()
                  ..addFile('x', [9])
                  ..addFile('a.txt', _text, deflate: deflate))
                .build(),
          ),
        );
        expect(await zip.read(zip.entry('a.txt')!), _text);
        expect(await zip.read(zip.entry('x')!), [9]);
      });
    }

    test('lê entrada com data descriptor', () async {
      final zip = await _open(
        MemoryByteSource(
          (ZipBuilder()..addFile('a', _text, dataDescriptor: true)).build(),
        ),
      );
      expect(await zip.read(zip.entry('a')!), _text);
    });

    test('lê entrada em ZIP64', () async {
      final zip = await _open(
        MemoryByteSource(
          (ZipBuilder()
                ..addFile('a', _text)
                ..addFile('b', _text, deflate: false))
              .build(zip64: true),
        ),
      );
      expect(await zip.read(zip.entry('a')!), _text);
      expect(await zip.read(zip.entry('b')!), _text);
    });

    test('lê conteúdo vazio', () async {
      final zip = await _open(
        MemoryByteSource(
          (ZipBuilder()
                ..addFile('e1', const [])
                ..addFile('e2', const [], deflate: false))
              .build(),
        ),
      );
      expect(await zip.read(zip.entry('e1')!), isEmpty);
      expect(await zip.read(zip.entry('e2')!), isEmpty);
    });
  });

  group('integridade', () {
    test('CRC divergente devolve os bytes e reporta zip.crcMismatch', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      _patch32(bytes, 0, 16, 0xDEADBEEF);
      final sink = CollectingDiagnosticSink();
      final zip = await _open(MemoryByteSource(bytes), sink: sink);
      expect(await zip.read(zip.entry('a')!), _text);
      expect(sink.diagnostics, hasLength(1));
      expect(sink.diagnostics.single.code, DiagnosticCodes.zipCrcMismatch);
      expect(sink.diagnostics.single.code, 'zip.crcMismatch');
      expect(sink.diagnostics.single.location, 'a');
    });

    test('CRC correto não gera diagnóstico', () async {
      final sink = CollectingDiagnosticSink();
      final zip = await _open(
        MemoryByteSource((ZipBuilder()..addFile('a', _text)).build()),
        sink: sink,
      );
      await zip.read(zip.entry('a')!);
      expect(sink.diagnostics, isEmpty);
    });

    test('deflate corrompido lança CorruptArchiveException', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      final zip = await _open(MemoryByteSource(bytes));
      final e = zip.entry('a')!;
      final start = e.localHeaderOffset + 30 + 1;
      for (var i = 0; i < e.compressedSize; i++) {
        bytes[start + i] = 0xFF;
      }
      await expectLater(zip.read(e), throwsA(isA<CorruptArchiveException>()));
    });

    test('tamanho descomprimido divergente é corrupção', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      _patch32(bytes, 0, 24, _text.length + 1);
      final zip = await _open(MemoryByteSource(bytes));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('método desconhecido lança CorruptArchiveException', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      _patch16(bytes, 0, 10, 12);
      final zip = await _open(MemoryByteSource(bytes));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('assinatura de cabeçalho local inválida é corrupção', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      bytes[0] = 0;
      final zip = await _open(MemoryByteSource(bytes));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('dados além do fim da fonte são corrupção', () async {
      final bytes = (ZipBuilder()..addFile('a', _text, deflate: false)).build();
      _patch32(bytes, 0, 20, 100000);
      _patch32(bytes, 0, 24, 100000);
      final zip = await _open(MemoryByteSource(bytes));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('nome/extra do cabeçalho local além da fonte é corrupção', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      final view = ByteData.sublistView(bytes);
      view.setUint16(28, 0xFFFF, Endian.little);
      view.setUint16(26, 0xFFFF, Endian.little);
      final zip = await _open(MemoryByteSource(bytes));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('falha de E/S da fonte vira CorruptArchiveException', () async {
      final spy = _SpySource(
        MemoryByteSource((ZipBuilder()..addFile('a', _text)).build()),
        failWith: const FormatException('disco'),
      );
      final zip = await _open(spy);
      spy.failing = true;
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('RangeError da fonte vira CorruptArchiveException', () async {
      final spy = _SpySource(
        MemoryByteSource((ZipBuilder()..addFile('a', _text)).build()),
        failWith: RangeError('fora'),
      );
      final zip = await _open(spy);
      spy.failing = true;
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
    });
  });

  group('segurança', () {
    test('entrada cifrada lança DrmProtectedException', () async {
      final zip = await _open(
        MemoryByteSource(
          (ZipBuilder()..addFile('a', _text, encrypted: true)).build(),
        ),
      );
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(
          isA<DrmProtectedException>().having(
            (e) => e.algorithms,
            'algorithms',
            ['zip-encryption'],
          ),
        ),
      );
    });

    test('razão de compressão acima do limite é recusada', () async {
      final bytes = (ZipBuilder()..addFile('a', Uint8List(1024))).build();
      _patch32(bytes, 0, 20, 1024);
      _patch32(bytes, 0, 24, 2 * 1024 * 1024);
      final spy = _SpySource(MemoryByteSource(bytes));
      final zip = await _open(
        spy,
        limits: const ZipLimits(maxCompressionRatio: 100),
      );
      final before = spy.reads;
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      expect(spy.reads, before, reason: 'limite checado antes de ler dados');
    });

    test('tamanho acima de maxEntrySize é recusado', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      final spy = _SpySource(MemoryByteSource(bytes));
      final zip = await _open(spy, limits: const ZipLimits(maxEntrySize: 10));
      final before = spy.reads;
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      expect(spy.reads, before);
    });

    test('razão alta abaixo do limiar de verificação é aceita', () async {
      final data = Uint8List(100 * 1024);
      final zip = await _open(
        MemoryByteSource((ZipBuilder()..addFile('a', data)).build()),
        limits: const ZipLimits(maxCompressionRatio: 2),
      );
      expect(await zip.read(zip.entry('a')!), data);
    });
  });

  group('ciclo de vida', () {
    test('read após close lança BookClosedException', () async {
      final zip = await _open(
        MemoryByteSource((ZipBuilder()..addFile('a', _text)).build()),
      );
      final e = zip.entry('a')!;
      await zip.close();
      await expectLater(zip.read(e), throwsA(isA<BookClosedException>()));
    });

    test(
      'stored com compressedSize != uncompressedSize recusa sem ler dados',
      () async {
        final bytes = (ZipBuilder()..addFile('a', _text, deflate: false))
            .build();
        _patch32(bytes, 0, 20, _text.length + 7);
        final spy = _SpySource(MemoryByteSource(bytes));
        final zip = await _open(spy);
        final reads = spy.reads;
        await expectLater(
          zip.read(zip.entries.first),
          throwsA(isA<CorruptArchiveException>()),
        );
        expect(spy.reads, reads);
      },
    );

    test('compressedSize acima de maxEntrySize recusa antes de ler', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      _patch32(bytes, 0, 20, 5000);
      final zip = await _open(
        MemoryByteSource(bytes),
        limits: const ZipLimits(maxEntrySize: 4000),
      );
      await expectLater(
        zip.read(zip.entries.first),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
    });

    test('close é idempotente e fecha a fonte uma única vez', () async {
      var closes = 0;
      final source = _CountingClose(
        MemoryByteSource((ZipBuilder()..addFile('a', _text)).build()),
        () => closes++,
      );
      final zip = await _open(source);
      await zip.close();
      await zip.close();
      expect(closes, 1);
    });
  });

  group('readPrefix', () {
    // Incompressível e longo: o deflate tem vários blocos.
    final big = Uint8List.fromList([
      for (var i = 0; i < 300 * 1024; i++) (i * 2654435761 >> 13) & 0xFF,
    ]);

    for (final deflate in [false, true]) {
      final kind = deflate ? 'deflate' : 'stored';
      test('$kind: devolve exatamente os N primeiros bytes, lendo menos que '
          'a entrada', () async {
        final spy = CountingSpy(
          MemoryByteSource(
            (ZipBuilder()..addFile('a', big, deflate: deflate)).build(),
          ),
        );
        final zip = await _open(spy);
        final before = spy.bytesRead;
        for (final n in [0, 1, 1000, 64 * 1024, 64 * 1024 + 1]) {
          expect(
            await zip.readPrefix(zip.entry('a')!, n),
            big.sublist(0, n),
            reason: '$kind n=$n',
          );
        }
        expect(spy.bytesRead - before, lessThan(5 * 130 * 1024));
      });

      test('$kind: entrada menor que N é lida inteira (com o CRC)', () async {
        final bytes = (ZipBuilder()..addFile('a', _text, deflate: deflate))
            .build();
        _patch32(bytes, 0, 16, 0xDEADBEEF);
        final sink = CollectingDiagnosticSink();
        final zip = await _open(MemoryByteSource(bytes), sink: sink);
        expect(await zip.readPrefix(zip.entry('a')!, 1 << 20), _text);
        expect(await zip.readPrefix(zip.entry('a')!, _text.length), _text);
        // A leitura inteira confere o CRC (o controle do caso parcial).
        expect(
          sink.diagnostics.map((d) => d.code),
          everyElement(DiagnosticCodes.zipCrcMismatch),
        );
        expect(sink.diagnostics, hasLength(2));
      });
    }

    test('prefixo não confere o CRC (cobre a entrada inteira)', () async {
      final bytes = (ZipBuilder()..addFile('a', big)).build();
      _patch32(bytes, 0, 16, 0xDEADBEEF);
      final sink = CollectingDiagnosticSink();
      final zip = await _open(MemoryByteSource(bytes), sink: sink);
      expect(await zip.readPrefix(zip.entry('a')!, 100), big.sublist(0, 100));
      expect(sink.diagnostics, isEmpty);
    });

    test('deflate corrompido além do prefixo não lança; dentro dele, '
        'lança CorruptArchiveException', () async {
      final bytes = (ZipBuilder()..addFile('a', big)).build();
      final zip0 = await _open(MemoryByteSource(bytes));
      final entry = zip0.entry('a')!;
      final cd = _cdPos(bytes, 0);
      final local = ByteData.sublistView(bytes)
          .getUint32(cd + 42, Endian.little);
      final name = ByteData.sublistView(bytes)
          .getUint16(local + 26, Endian.little);
      final extra = ByteData.sublistView(bytes)
          .getUint16(local + 28, Endian.little);
      final data = local + 30 + name + extra;
      // Lixo no fim do comprimido: o prefixo do começo não chega lá.
      for (var i = entry.compressedSize - 2000; i < entry.compressedSize; i++) {
        bytes[data + i] = 0xFF;
      }
      final zip = await _open(MemoryByteSource(bytes));
      expect(await zip.readPrefix(zip.entry('a')!, 1000), big.sublist(0, 1000));
      await expectLater(
        zip.read(zip.entry('a')!),
        throwsA(isA<CorruptArchiveException>()),
      );
      // Corrompido no começo: o prefixo também é corrupção.
      final early = (ZipBuilder()..addFile('a', big)).build();
      for (var i = 0; i < 64; i++) {
        early[data + i] = 0xFF;
      }
      final z2 = await _open(MemoryByteSource(early));
      await expectLater(
        z2.readPrefix(z2.entry('a')!, 1000),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('tamanho declarado maior que o conteúdo: prefixo além do fim é '
        'corrupção; dentro dele, devolve', () async {
      final bytes = (ZipBuilder()..addFile('a', _text)).build();
      _patch32(bytes, 0, 24, _text.length + 5000);
      final zip = await _open(MemoryByteSource(bytes));
      expect(await zip.readPrefix(zip.entry('a')!, 10), _text.sublist(0, 10));
      await expectLater(
        zip.readPrefix(zip.entry('a')!, _text.length + 10),
        throwsA(isA<CorruptArchiveException>()),
      );
    });

    test('zip-bomb: a saída para no prefixo e os limites valem pelo '
        'tamanho declarado', () async {
      // 8 MiB de zeros (razão de compressão acima de 1000).
      final zeros = Uint8List(8 << 20);
      final ok = await _open(
        MemoryByteSource((ZipBuilder()..addFile('z', zeros)).build()),
        limits: const ZipLimits(maxCompressionRatio: 1 << 20),
      );
      expect(await ok.readPrefix(ok.entry('z')!, 4096), Uint8List(4096));
      final strict = await _open(
        MemoryByteSource((ZipBuilder()..addFile('z', zeros)).build()),
        limits: const ZipLimits(maxCompressionRatio: 100),
      );
      await expectLater(
        strict.readPrefix(strict.entry('z')!, 16),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      final small = await _open(
        MemoryByteSource((ZipBuilder()..addFile('z', zeros)).build()),
        limits: const ZipLimits(maxEntrySize: 1 << 20),
      );
      await expectLater(
        small.readPrefix(small.entry('z')!, 16),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
    });

    test('cabeçalho local inválido é corrupção, como no read', () async {
      final good = (ZipBuilder()..addFile('a', _text)).build();
      final local = (await _open(MemoryByteSource(good)))
          .entry('a')!
          .localHeaderOffset;
      for (final (field, value) in [(0, 0), (26, 0xFFFF), (28, 0xFFFF)]) {
        final bytes = Uint8List.fromList(good);
        ByteData.sublistView(bytes)
            .setUint16(local + field, value, Endian.little);
        final zip = await _open(MemoryByteSource(bytes));
        final entry = zip.entry('a')!;
        for (final read in [
          () => zip.read(entry),
          () => zip.readPrefix(entry, 10),
        ]) {
          await expectLater(
            read(),
            throwsA(isA<CorruptArchiveException>()),
            reason: 'campo $field',
          );
        }
      }
    });

    test('cifrada, método desconhecido e depois do close', () async {
      final enc = await _open(
        MemoryByteSource(
          (ZipBuilder()..addFile('a', big, encrypted: true)).build(),
        ),
      );
      await expectLater(
        enc.readPrefix(enc.entry('a')!, 10),
        throwsA(isA<DrmProtectedException>()),
      );
      final bytes = (ZipBuilder()..addFile('a', big)).build();
      _patch16(bytes, 0, 10, 12);
      final unknown = await _open(MemoryByteSource(bytes));
      await expectLater(
        unknown.readPrefix(unknown.entry('a')!, 10),
        throwsA(isA<CorruptArchiveException>()),
      );
      final closed = await _open(
        MemoryByteSource((ZipBuilder()..addFile('a', big)).build()),
      );
      final entry = closed.entry('a')!;
      await closed.close();
      await expectLater(
        closed.readPrefix(entry, 10),
        throwsA(isA<BookClosedException>()),
      );
    });
  });
}

class _CountingClose implements ByteSource {
  _CountingClose(this.inner, this.onClose);

  final ByteSource inner;
  final void Function() onClose;

  @override
  int get length => inner.length;

  @override
  Future<Uint8List> read(int offset, int length) => inner.read(offset, length);

  @override
  Future<void> close() async {
    onClose();
    await inner.close();
  }
}
