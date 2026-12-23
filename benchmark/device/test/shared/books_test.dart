import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley_device_meter/src/shared/books.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late Directory cache;
  final bytes = utf8.encode('livro de teste');
  final book = MeterBook(
    id: 'small',
    corpusId: 'livro-teste',
    sha256: sha256.convert(bytes).toString(),
    url: Uri.parse('https://exemplo.invalid/livro.epub'),
    spineIndex: 1,
    prefix: 'livro',
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('medidor-livros');
    cache = Directory(p.join(tmp.path, 'cache'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<List<int>> neverDownload(Uri _) => fail('não devia baixar');

  File corpusFile(List<int> content) =>
      File(p.join(tmp.path, 'corpus', 'dl', 'livro-teste.epub'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(content);

  test('baixa quando não há cópia, e a segunda vez sai do cache', () async {
    final urls = <Uri>[];
    final first = await fetchBook(
      book,
      cache: cache,
      download: (u) async {
        urls.add(u);
        return bytes;
      },
    );
    expect(urls, [book.url]);
    expect(first.readAsBytesSync(), bytes);

    final second = await fetchBook(book, cache: cache, download: neverDownload);
    expect(second.path, first.path);
  });

  test('copia do cache do corpus quando o sha256 bate', () async {
    corpusFile(bytes);
    final f = await fetchBook(
      book,
      cache: cache,
      corpusCache: Directory(p.join(tmp.path, 'corpus')),
      download: neverDownload,
    );
    expect(f.readAsBytesSync(), bytes);
    expect(p.isWithin(cache.path, f.path), isTrue);
  });

  test('cópia do corpus diferente é ignorada: baixa', () async {
    corpusFile(utf8.encode('outro'));
    final f = await fetchBook(
      book,
      cache: cache,
      corpusCache: Directory(p.join(tmp.path, 'corpus')),
      download: (_) async => bytes,
    );
    expect(f.readAsBytesSync(), bytes);
  });

  test('arquivo do cache corrompido é baixado de novo', () async {
    final f = await fetchBook(book, cache: cache, download: (_) async => bytes);
    f.writeAsStringSync('estragado');
    final again = await fetchBook(
      book,
      cache: cache,
      download: (_) async => bytes,
    );
    expect(again.readAsBytesSync(), bytes);
  });

  test('sha256 errado lança com o id e não deixa arquivo', () async {
    await expectLater(
      fetchBook(book, cache: cache, download: (_) async => [1, 2, 3]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('small'),
        ),
      ),
    );
    expect(
      cache.existsSync() ? cache.listSync(recursive: true) : const <Object>[],
      isEmpty,
    );
  });

  test('os livros batem com o manifesto do corpus', () {
    final manifest = jsonDecode(
      File('../../corpus/manifest.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final byId = {
      for (final b
          in (manifest['books']! as List<Object?>).cast<Map<String, Object?>>())
        b['id']: b,
    };
    expect([for (final b in meterBooks) b.id], ['small', 'large']);
    for (final b in meterBooks) {
      final entry = byId[b.corpusId]!;
      expect(b.sha256, entry['sha256'], reason: b.id);
      expect('${b.url}', entry['mirrorUrl'], reason: b.id);
      expect(entry['license'], contains('Domínio público'), reason: b.id);
      expect(b.prefix, hasLength(40), reason: b.id);
    }
  });
}
