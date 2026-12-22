import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

final class _FakeLoader implements FontLoader {
  _FakeLoader({this.accept = true, this.throws = false});
  final bool accept;
  final bool throws;
  final List<(String, int)> calls = [];

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    calls.add((internalFamily, bytes.length));
    if (throws) throw StateError('falha');
    return accept;
  }
}

final class _CustomLoader implements FontLoader {
  _CustomLoader(this._fn);
  final Future<bool> Function(String, Uint8List) _fn;

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) =>
      _fn(internalFamily, bytes);
}

Uint8List head(String tag) =>
    Uint8List.fromList([...tag.codeUnits, 0, 1, 2, 3]);

FontFaceRule face(String family, List<FontSource> sources) => FontFaceRule(
  family: family,
  internalFamily: 'b0:$family',
  sources: sources,
);

void main() {
  late _FakeLoader loader;
  late CollectingDiagnosticSink sink;
  late List<String> reads;
  late Map<String, Uint8List> files;
  late FontRegistry registry;

  setUp(() {
    loader = _FakeLoader();
    sink = CollectingDiagnosticSink();
    reads = [];
    files = {};
    registry = FontRegistry(loader, (path) async {
      reads.add(path);
      return files[path];
    }, sink: sink);
  });

  int unusable() => sink.diagnostics
      .where((d) => d.code == DiagnosticCodes.layoutFontUnusable)
      .length;

  test('pula woff2 e carrega o otf com cabeçalho OTTO uma vez', () async {
    files['a.otf'] = head('OTTO');
    final f = face('Body', const [
      FontUrlSource('a.woff2', 'woff2'),
      FontUrlSource('a.otf', 'opentype'),
    ]);
    await registry.ensure([f], {'b0:Body'});
    await registry.ensure([f], {'b0:Body'});
    expect(reads, ['a.otf']);
    expect(loader.calls, [('b0:Body', 8)]);
    expect(unusable(), 0);
  });

  test('só woff: nada carrega e 1 fontUnusable', () async {
    final f = face('Body', const [FontUrlSource('a.woff', 'woff')]);
    await registry.ensure([f], {'b0:Body'});
    expect(loader.calls, isEmpty);
    expect(reads, isEmpty);
    expect(unusable(), 1);
  });

  test('format truetype com bytes wOFF é rejeitado', () async {
    files['a.ttf'] = head('wOFF');
    final f = face('Body', const [FontUrlSource('a.ttf', 'truetype')]);
    await registry.ensure([f], {'b0:Body'});
    expect(loader.calls, isEmpty);
    expect(unusable(), 1);
  });

  test('face não usada não é lida', () async {
    files['a.ttf'] = head('true');
    final f = face('Body', const [FontUrlSource('a.ttf', null)]);
    await registry.ensure([f], {'b0:Outra'});
    expect(reads, isEmpty);
    expect(loader.calls, isEmpty);
    expect(unusable(), 0);
  });

  test('dois capítulos com a mesma face: 1 carregamento', () async {
    files['a.ttf'] = Uint8List.fromList([0, 1, 0, 0, 9]);
    final f = face('Body', const [FontUrlSource('a.ttf', 'truetype')]);
    await registry.ensure([f], {'b0:Body'});
    await registry.ensure([f], {'b0:Body', 'x'});
    expect(loader.calls.length, 1);
    expect(reads.length, 1);
  });

  test('duas faces da mesma família e caminho: 1 carregamento', () async {
    files['v.ttf'] = head('true');
    final a = face('Body', const [FontUrlSource('v.ttf', null)]);
    final b = FontFaceRule(
      family: 'Body',
      internalFamily: 'b0:Body',
      weightMin: 700,
      weightMax: 700,
      sources: const [FontUrlSource('v.ttf', null)],
    );
    await registry.ensure([a, b], {'b0:Body'});
    expect(loader.calls.length, 1);
  });

  test('local() é ignorada', () async {
    final f = face('Body', const [FontLocalSource('Arial')]);
    await registry.ensure([f], {'b0:Body'});
    expect(loader.calls, isEmpty);
    expect(unusable(), 1);
  });

  test('fontUnusable uma vez por família', () async {
    final a = face('Body', const [FontUrlSource('a.woff', 'woff')]);
    final b = FontFaceRule(
      family: 'Body',
      internalFamily: 'b0:Body',
      weightMin: 700,
      weightMax: 700,
      sources: const [FontUrlSource('b.woff', 'woff')],
    );
    await registry.ensure([a, b], {'b0:Body'});
    await registry.ensure([a, b], {'b0:Body'});
    expect(unusable(), 1);
  });

  test('bytes truncados, ausentes ou lixo não lançam', () async {
    files['t.ttf'] = Uint8List.fromList([0, 1]);
    files['j.ttf'] = Uint8List.fromList(List.filled(64, 0xFF));
    final f = face('Body', const [
      FontUrlSource('missing.ttf', null),
      FontUrlSource('t.ttf', null),
      FontUrlSource('j.ttf', null),
    ]);
    await registry.ensure([f], {'b0:Body'});
    expect(loader.calls, isEmpty);
    expect(unusable(), 1);
  });

  test('leitor ou carregador que lançam não escapam', () async {
    final throwingLoader = _FakeLoader(throws: true);
    final r = FontRegistry(throwingLoader, (path) async {
      if (path == 'x.ttf') throw StateError('io');
      return head('OTTO');
    }, sink: sink);
    final f = face('Body', const [
      FontUrlSource('x.ttf', null),
      FontUrlSource('y.otf', null),
    ]);
    await r.ensure([f], {'b0:Body'});
    // Um diagnóstico por caminho com erro (x.ttf, y.otf) e um da família.
    expect(unusable(), 3);
    expect(sink.diagnostics.map((d) => d.location), contains('x.ttf'));
  });

  test('carregador que recusa vira fontUnusable', () async {
    files['a.otf'] = head('OTTO');
    final r = FontRegistry(
      _FakeLoader(accept: false),
      (p) async => files[p],
      sink: sink,
    );
    await r.ensure(
      [
        face('Body', const [FontUrlSource('a.otf', null)]),
      ],
      {'b0:Body'},
    );
    expect(unusable(), 1);
  });

  group('erros e tetos', () {
    test('livro fechado propaga e a face não é memorizada', () async {
      var closed = true;
      files['a.otf'] = head('OTTO');
      final r = FontRegistry(loader, (path) async {
        if (closed) throw const BookClosedException();
        return files[path];
      }, sink: sink);
      final f = face('Body', const [FontUrlSource('a.otf', null)]);
      await expectLater(
        r.ensure([f], {'b0:Body'}),
        throwsA(isA<BookClosedException>()),
      );
      expect(unusable(), 0);
      closed = false;
      await r.ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
    });

    test('erro de leitura na 1ª fonte: usa a 2ª e cita o caminho', () async {
      files['b.otf'] = head('OTTO');
      final r = FontRegistry(loader, (path) async {
        if (path == 'a.otf') throw StateError('io');
        return files[path];
      }, sink: sink);
      await r.ensure(
        [
          face('Body', const [
            FontUrlSource('a.otf', null),
            FontUrlSource('b.otf', null),
          ]),
        ],
        {'b0:Body'},
      );
      expect(loader.calls.length, 1);
      expect(sink.diagnostics.where((d) => d.location == 'a.otf').length, 1);
    });

    test('loader que lança na 1ª fonte e aceita a 2ª', () async {
      files['a.otf'] = head('OTTO');
      files['b.otf'] = head('ttcf');
      var n = 0;
      final r = FontRegistry(
        _CustomLoader((fam, bytes) async {
          if (n++ == 0) throw StateError('x');
          return true;
        }),
        (p) async => files[p],
        sink: sink,
      );
      await r.ensure(
        [
          face('Body', const [
            FontUrlSource('a.otf', null),
            FontUrlSource('b.otf', null),
          ]),
        ],
        {'b0:Body'},
      );
      expect(n, 2);
    });

    test('loader que recusa tenta a próxima fonte', () async {
      files['a.otf'] = head('OTTO');
      files['b.otf'] = head('ttcf');
      final seen = <int>[];
      final r = FontRegistry(
        _CustomLoader((fam, bytes) async {
          seen.add(bytes[0]);
          return seen.length > 1;
        }),
        (p) async => files[p],
        sink: sink,
      );
      await r.ensure(
        [
          face('Body', const [
            FontUrlSource('a.otf', null),
            FontUrlSource('b.otf', null),
          ]),
        ],
        {'b0:Body'},
      );
      expect(seen.length, 2);
      expect(unusable(), 0);
    });

    test('erro transitório não memoriza: nova tentativa funciona', () async {
      var fail = true;
      files['a.otf'] = head('OTTO');
      final r = FontRegistry(loader, (path) async {
        if (fail) throw StateError('io');
        return files[path];
      }, sink: sink);
      final f = face('Body', const [FontUrlSource('a.otf', null)]);
      await r.ensure([f], {'b0:Body'});
      expect(loader.calls, isEmpty);
      fail = false;
      await r.ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
    });

    test(
      'arquivo de fonte acima de 32 MiB é rejeitado com diagnóstico',
      () async {
        final big = Uint8List(FontRegistry.maxFontBytes + 1);
        big.setRange(0, 4, 'OTTO'.codeUnits);
        files['big.otf'] = big;
        await registry.ensure(
          [
            face('Body', const [FontUrlSource('big.otf', null)]),
          ],
          {'b0:Body'},
        );
        expect(loader.calls, isEmpty);
        expect(sink.diagnostics.any((d) => d.location == 'big.otf'), isTrue);
      },
    );

    test('teto de 512 faces por livro, com um diagnóstico', () async {
      final faces = [
        for (var i = 0; i < FontRegistry.maxFaces + 5; i++)
          face('F$i', [FontUrlSource('f$i.otf', null)]),
      ];
      for (final f in faces) {
        files[(f.sources.single as FontUrlSource).path] = head('OTTO');
      }
      final used = {for (final f in faces) f.internalFamily};
      await registry.ensure(faces, used);
      expect(loader.calls.length, FontRegistry.maxFaces);
      expect(unusable(), 1);
    });
  });

  group('cache por processo (família, digest)', () {
    late FontLoadCache cache;
    Future<String?> digest(String path) async => 'h-$path';

    FontRegistry make(FontLoader l, {bool withDigest = true}) => FontRegistry(
      l,
      (path) async {
        reads.add(path);
        return files[path];
      },
      sink: sink,
      cache: cache,
      digest: withDigest ? digest : null,
    );

    setUp(() => cache = FontLoadCache());

    test('mesmo livro em dois registros: load 1 vez e 0 reads no 2º', () async {
      files['a.otf'] = head('OTTO');
      final f = face('Body', const [FontUrlSource('a.otf', null)]);
      await make(loader).ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
      expect(reads, ['a.otf']);
      reads.clear();
      await make(loader).ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
      expect(reads, isEmpty);
      expect(cache.contains('b0:Body', 'h-a.otf'), isTrue);
    });

    test('mesma família, digests diferentes: 2 cargas', () async {
      files['r.otf'] = head('OTTO');
      files['b.otf'] = head('OTTO');
      final r = make(loader);
      await r.ensure(
        [
          face('Body', const [FontUrlSource('r.otf', null)]),
          face('Body', const [FontUrlSource('b.otf', null)]),
        ],
        {'b0:Body'},
      );
      expect(loader.calls.length, 2);
    });

    test('carga recusada não entra no cache', () async {
      files['a.otf'] = head('OTTO');
      final f = face('Body', const [FontUrlSource('a.otf', null)]);
      await make(_FakeLoader(accept: false)).ensure([f], {'b0:Body'});
      expect(cache.contains('b0:Body', 'h-a.otf'), isFalse);
      await make(loader).ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
    });

    test('digest nulo: lê e carrega, sem cachear', () async {
      files['a.otf'] = head('OTTO');
      final f = face('Body', const [FontUrlSource('a.otf', null)]);
      final r = FontRegistry(
        loader,
        (p) async => files[p],
        cache: cache,
        digest: (p) async => null,
      );
      await r.ensure([f], {'b0:Body'});
      expect(loader.calls.length, 1);
    });

    test('digest do worker com tamanho acima de 32 MiB (`<crc32>-<bytes>`): '
        'a fonte é rejeitada sem ser lida', () async {
      files['big.otf'] = head('OTTO');
      files['ok.otf'] = head('OTTO');
      final sizes = {
        'big.otf': FontRegistry.maxFontBytes + 1,
        'ok.otf': FontRegistry.maxFontBytes,
      };
      final r = FontRegistry(
        loader,
        (path) async {
          reads.add(path);
          return files[path];
        },
        sink: sink,
        cache: cache,
        digest: (p) async => '0badf00d-${sizes[p]}',
      );
      await r.ensure(
        [
          face('Big', const [FontUrlSource('big.otf', null)]),
          face('Ok', const [FontUrlSource('ok.otf', null)]),
        ],
        {'b0:Big', 'b0:Ok'},
      );
      // Controle: a de 32 MiB exatos é lida e carregada.
      expect(reads, ['ok.otf']);
      expect(loader.calls, [('b0:Ok', 8)]);
      expect(
        sink.diagnostics.where(
          (d) => d.location == 'big.otf' && d.message.contains('32 MiB'),
        ),
        hasLength(1),
      );
    });

    test('cache sem digest é erro de programação', () {
      expect(
        () => FontRegistry(loader, (p) async => null, cache: cache),
        throwsA(isA<AssertionError>()),
      );
    });

    test('FontLoadCache.process é um singleton', () {
      expect(identical(FontLoadCache.process, FontLoadCache.process), isTrue);
    });
  });

  group('sniffFont', () {
    test('cabeçalhos conhecidos', () {
      expect(
        sniffFont(Uint8List.fromList([0, 1, 0, 0])),
        FontBytesKind.trueType,
      );
      expect(sniffFont(head('true')), FontBytesKind.trueType);
      expect(sniffFont(head('OTTO')), FontBytesKind.openType);
      expect(sniffFont(head('ttcf')), FontBytesKind.collection);
      expect(sniffFont(head('wOFF')), FontBytesKind.woff);
      expect(sniffFont(head('wOF2')), FontBytesKind.woff2);
    });
    test('curto ou desconhecido', () {
      expect(sniffFont(Uint8List.fromList([0, 1, 0])), FontBytesKind.unknown);
      expect(sniffFont(Uint8List(0)), FontBytesKind.unknown);
      expect(sniffFont(head('abcd')), FontBytesKind.unknown);
    });
  });

  test('isUsableFormat', () {
    for (final ok in [
      null,
      'truetype',
      'opentype',
      'truetype-variations',
      'opentype-variations',
      'collection',
      'TrueType',
    ]) {
      expect(isUsableFormat(ok), isTrue, reason: '$ok');
    }
    for (final no in ['woff', 'woff2', 'embedded-opentype', 'svg', 'foo']) {
      expect(isUsableFormat(no), isFalse, reason: no);
    }
  });
}
