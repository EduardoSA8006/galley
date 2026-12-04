import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:galley_bench_readers/src/books/prepare_book.dart';
import 'package:galley_bench_readers/src/commands/prepare_books_command.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'epub_fixture.dart';

Map<String, List<int>> entries(List<int> epub) => {
  for (final f in ZipDecoder().decodeBytes(epub).files)
    if (f.isFile) f.name: f.readBytes()!,
};

void main() {
  test('capa só com <img> sai do spine e o resto fica igual', () {
    final epub = buildEpub(coverBody: '<img src="img.png" alt=""/>');
    final r = removeImageOnlyCover(epub);
    expect(r.removedIdref, 'cover');

    final before = entries(epub);
    final after = entries(r.bytes);
    expect(
      utf8.decode(after['OEBPS/content.opf']!),
      fixtureOpf().replaceFirst('    <itemref idref="cover"/>\n', ''),
    );
    expect(after.keys, before.keys);
    for (final name in before.keys.where((n) => n != 'OEBPS/content.opf')) {
      expect(after[name], before[name], reason: name);
    }
  });

  test('capa com texto e imagem não sai', () {
    final epub = buildEpub(coverBody: '<p>Capa</p><img src="img.png" alt=""/>');
    final r = removeImageOnlyCover(epub);
    expect(r.removedIdref, isNull);
    expect(r.bytes, epub);
  });

  test('capa SVG (<svg><image/></svg>) sai', () {
    final epub = buildEpub(
      coverBody:
          '<svg:svg viewBox="0 0 10 10"><svg:image width="10" height="10" '
          'xlink:href="img.png"/></svg:svg>',
    );
    expect(removeImageOnlyCover(epub).removedIdref, 'cover');
  });

  test('capa sem imagem nenhuma não sai', () {
    final epub = buildEpub(coverBody: '');
    expect(removeImageOnlyCover(epub).removedIdref, isNull);
  });

  test('itemref em linha única (OPF minificado) sai sem sobrar espaço', () {
    final opf = fixtureOpf().replaceAll(RegExp(r'\n\s*<itemref'), '<itemref');
    final epub = buildEpub(coverBody: '<img src="img.png"/>', opf: opf);
    final r = removeImageOnlyCover(epub);
    expect(r.removedIdref, 'cover');
    expect(
      utf8.decode(entries(r.bytes)['OEBPS/content.opf']!),
      opf.replaceFirst('<itemref idref="cover"/>', ''),
    );
  });

  test('determinístico, mimetype primeiro e sem compressão', () {
    final epub = buildEpub(coverBody: '<img src="img.png"/>');
    final a = removeImageOnlyCover(epub).bytes;
    final b = removeImageOnlyCover(epub).bytes;
    expect(sha256.convert(a), sha256.convert(b));
    final files = ZipDecoder().decodeBytes(a).files;
    expect(files.first.name, 'mimetype');
    // Método de compressão no cabeçalho local da primeira entrada (offset 8).
    expect(a[8] | (a[9] << 8), 0);
    expect(files.length, entries(epub).length);
  });

  group('prepare-books', () {
    late Directory tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('prepare_books'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<int?> runPrepare(List<String> extra) {
      final readers = Directory(p.join(tmp.path, 'readers'))
        ..createSync(recursive: true);
      final runner = CommandRunner<int>('t', 't')
        ..addCommand(
          PrepareBooksCommand(
            root: readers,
            books: const [BookSpec(id: 'small', corpusId: 'fx-small')],
          ),
        );
      return runner.run([
        'prepare-books',
        '--out',
        p.join(tmp.path, 'out'),
        '--cache-dir',
        p.join(tmp.path, 'cache'),
        '--corpus-manifest',
        p.join(tmp.path, 'corpus.json'),
        ...extra,
      ]);
    }

    void setUpFixture() {
      final epub = buildEpub(coverBody: '<img src="img.png"/>');
      final sha = sha256.convert(epub).toString();
      Directory(p.join(tmp.path, 'cache')).createSync();
      File(p.join(tmp.path, 'cache', '$sha.epub')).writeAsBytesSync(epub);
      File(p.join(tmp.path, 'corpus.json')).writeAsStringSync(
        jsonEncode({
          'version': 1,
          'books': [
            {
              'id': 'fx-small',
              'url': 'https://example.invalid/small.epub',
              'mirrorUrl': null,
              'sha256': sha,
              'size': epub.length,
              'license': 'CC0',
              'source': 'teste',
              'tags': <String>[],
              'mirrorable': false,
            },
          ],
        }),
      );
    }

    test(
      'grava <out>/small.epub e o manifesto com --update-manifest',
      () async {
        setUpFixture();
        expect(await runPrepare(['--update-manifest']), 0);
        final out = File(p.join(tmp.path, 'out', 'small.epub'));
        expect(out.existsSync(), isTrue);
        final manifest = jsonDecode(
          File(p.join(tmp.path, 'readers', 'books', 'manifest.json'))
              .readAsStringSync(),
        );
        final b = (manifest['books'] as List).single as Map;
        expect(b['id'], 'small');
        expect(b['removedIdref'], 'cover');
        expect(
          b['benchSha256'],
          sha256.convert(out.readAsBytesSync()).toString(),
        );
        expect(b['bytes'], out.lengthSync());

        // Sem --update-manifest, o hash gravado confere.
        expect(await runPrepare([]), 0);
      },
    );

    test('hash divergente sem --update-manifest sai com 1', () async {
      setUpFixture();
      expect(await runPrepare([]), 1);
    });
  });
}
