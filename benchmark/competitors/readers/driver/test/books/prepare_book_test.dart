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
      fixtureOpf()
          .replaceFirst('    <itemref idref="cover"/>\n', '')
          .replaceFirst(
            '    <item id="cover" href="cover.xhtml" '
                'media-type="application/xhtml+xml"/>\n',
            '',
          )
          .replaceFirst(
            '    <reference type="cover" title="Capa" href="cover.xhtml"/>\n',
            '',
          ),
    );
    // O documento da capa sai do zip; nada além do OPF, nav e NCX muda.
    const changed = {'OEBPS/content.opf', 'OEBPS/nav.xhtml', 'OEBPS/toc.ncx'};
    expect(
      after.keys.toSet(),
      before.keys.toSet()..remove('OEBPS/cover.xhtml'),
    );
    for (final name in after.keys.where((n) => !changed.contains(n))) {
      expect(after[name], before[name], reason: name);
    }
    expect(r.removed, {
      'document': 'OEBPS/cover.xhtml',
      'manifestItems': 1,
      'guideReferences': 1,
      'navEntries': {'OEBPS/nav.xhtml': 2, 'OEBPS/toc.ncx': 1},
    });
  });

  test('nav, NCX e guide deixam de apontar para a capa; o resto fica', () {
    final epub = buildEpub(coverBody: '<img src="img.png" alt=""/>');
    final after = entries(removeImageOnlyCover(epub).bytes);
    for (final name in [
      'OEBPS/nav.xhtml',
      'OEBPS/toc.ncx',
      'OEBPS/content.opf',
    ]) {
      expect(
        utf8.decode(after[name]!),
        isNot(contains('cover.xhtml')),
        reason: name,
      );
    }
    // Landmarks ficaria com <ol> vazio: o <nav> sai com a única entrada.
    final nav = utf8.decode(after['OEBPS/nav.xhtml']!);
    expect(nav, contains('<li><a href="c1.xhtml">Capítulo um</a></li>'));
    expect(nav, contains('<li><a href="c1.xhtml#s2">Seção</a></li>'));
    expect(nav, isNot(contains('<ol>\n    </ol>')));
    final ncx = utf8.decode(after['OEBPS/toc.ncx']!);
    expect(ncx, contains('<navPoint id="np2" playOrder="1">'));
    expect(ncx, contains('<navPoint id="np3" playOrder="2">'));
    expect(ncx, contains('<content src="c1.xhtml#s2"/>'));
    expect(ncx, isNot(contains('np1')));
    final opf = utf8.decode(after['OEBPS/content.opf']!);
    expect(opf, contains('<reference type="text"'));
    expect(opf, contains('href="s.css"'));
  });

  test('guide que ficaria vazio é removido', () {
    final opf = fixtureOpf().replaceFirst(
      '    <reference type="text" title="Texto" href="c1.xhtml"/>\n',
      '',
    );
    final r = removeImageOnlyCover(
      buildEpub(coverBody: '<img src="img.png"/>', opf: opf),
    );
    expect(
      utf8.decode(entries(r.bytes)['OEBPS/content.opf']!),
      isNot(contains('guide')),
    );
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
    final minified = opf
        .replaceFirst(
          '    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>\n',
          '',
        )
        .replaceFirst(
          '    <reference type="cover" title="Capa" href="cover.xhtml"/>\n',
          '',
        );
    final epub = buildEpub(coverBody: '<img src="img.png"/>', opf: opf);
    final r = removeImageOnlyCover(epub);
    expect(r.removedIdref, 'cover');
    expect(
      utf8.decode(entries(r.bytes)['OEBPS/content.opf']!),
      minified.replaceFirst('<itemref idref="cover"/>', ''),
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
    expect(files.length, entries(epub).length - 1);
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
