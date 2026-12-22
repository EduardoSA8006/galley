// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:galley_benchmark/src/corpus/handmade.dart';
import 'package:test/test.dart';

import '../../tool/cold_probe.dart';
import '../../tool/open_dump.dart';

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('open_dump_test'));
  tearDown(() => temp.deleteSync(recursive: true));

  Future<File> book(String id) async =>
      File('${temp.path}/livro.epub')
        ..writeAsBytesSync((await buildHandmadeCorpus())['hm/$id']!);

  test('dump: sumário e diagnósticos sem a mensagem', () async {
    final dump = await dumpBook(await book('malformed-no-mimetype'));
    final open = dump['open']! as Map<String, Object?>;
    expect(open['toc'], isNotEmpty);
    expect(open['diagnostics'], [
      'container.mimetypeMissing|warning|mimetype',
      'cover.none|info|OEBPS/content.opf',
    ]);
    expect(jsonEncode(dump), isNot(contains(temp.path)));
  });

  test('dump: a fonte ofuscada sai desofuscada', () async {
    for (final id in ['fonts-idpf', 'fonts-adobe']) {
      final file = await book(id);
      final open = (await dumpBook(file))['open']! as Map<String, Object?>;
      final fonts = open['fonts']! as Map<String, Object?>;
      final archive = await ZipArchive.open(
        MemoryByteSource(file.readAsBytesSync()),
      );
      final raw = await archive.read(archive.entry(fonts.keys.single)!);
      expect(fonts.values.single, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(fonts.values.single, isNot('${sha256.convert(raw)}'), reason: id);
    }
  });

  test('dump: do livro que não abre, só o tipo da exceção', () async {
    final file = File('${temp.path}/x.epub')..writeAsStringSync('nada');
    final dump = await dumpBook(file);
    expect(dump['open'], {'error': 'NotAnEpubException'});
    expect(dump['info'], {'error': 'NotAnEpubException'});
  });

  test('sonda: cada etapa lê mais que a anterior', () async {
    for (final id in ['epub2-ncx', 'typography']) {
      final path = (await book(id)).path;
      final sums = [for (final s in probeSteps) await probe(s, path)];
      expect(sums.first, 0);
      for (var i = 1; i < sums.length; i++) {
        expect(sums[i], greaterThan(sums[i - 1]), reason: '$id $i');
      }
    }
  });
}
