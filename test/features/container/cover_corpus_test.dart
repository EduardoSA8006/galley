// ignore_for_file: avoid_print
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/data/cover/cover_resolver.dart';
import 'package:galley/src/features/container/data/parsers/container_xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/epub_cover.dart';
import 'package:galley/src/features/container/domain/models/epub_info.dart';
import 'package:galley/src/features/container/domain/models/manifest.dart';
import 'package:galley/src/features/container/domain/models/opf_document.dart';

// Teste opcional do acervo de capas (spec §13). Fica fora do `flutter test`
// padrão de quem não tem os livros: sem as variáveis e sem `.corpus-cache/`
// os grupos são pulados. Nada do conteúdo dos livros vai para o repositório;
// a saída traz só agregados.

/// Diretório (recursivo) com os EPUBs do usuário.
const String _userEpubsVariable = 'GALLEY_USER_EPUBS';

/// Fragmentos de caminho, separados por vírgula, dos livros do acervo que não
/// têm nenhuma imagem (a capa deve ser `null`).
const String _noCoverVariable = 'GALLEY_USER_EPUBS_NO_COVER';

/// Liga o corpus público: o diretório com os EPUBs baixados (recursivo), ou
/// `1` para usar `.corpus-cache/` na raiz do repositório (fora do git).
/// Sem a variável o grupo é pulado, mesmo que o cache exista, para o
/// `flutter test` não depender do estado local.
const String _publicCorpusVariable = 'GALLEY_PUBLIC_CORPUS';

/// Diretório padrão do corpus público.
const String _defaultPublicCorpus = '.corpus-cache';

List<File> _epubsUnder(String path) =>
    Directory(path)
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.epub'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

void main() {
  final userDir = Platform.environment[_userEpubsVariable];
  final hasUserDir =
      userDir != null && userDir.isNotEmpty && Directory(userDir).existsSync();
  final publicValue = Platform.environment[_publicCorpusVariable] ?? '';
  final publicDir = publicValue == '1' ? _defaultPublicCorpus : publicValue;
  final hasPublicCorpus =
      publicDir.isNotEmpty && Directory(publicDir).existsSync();

  group(
    'acervo do usuário',
    skip: hasUserDir ? false : '$_userEpubsVariable ausente',
    () {
      test(
        'todas as capas nos livros que têm capa, null nos sem imagem',
        () async {
          final noCover = (Platform.environment[_noCoverVariable] ?? '')
              .split(',')
              .map((f) => f.trim())
              .where((f) => f.isNotEmpty)
              .toList();
          final books = _epubsUnder(userDir!);
          var expected = 0;
          var found = 0;
          final problems = <String>[];
          for (final file in books) {
            final shouldHaveNoCover = noCover.any(file.path.contains);
            final info = await EpubBook.readInfo(file.path, withCover: true);
            if (shouldHaveNoCover) {
              if (info.coverImage != null) problems.add('capa inesperada');
              continue;
            }
            expected++;
            if (info.coverImage != null) {
              found++;
            } else {
              problems.add(
                'sem capa: ${file.uri.pathSegments.last} '
                '(${info.cover?.source.name}/${info.cover?.confidence.name})',
              );
            }
          }
          print('capas: $found/$expected (${books.length} livros)');
          expect(problems, isEmpty);
          expect(found, expected);
        },
      );
    },
  );

  group(
    'corpus público',
    skip: hasPublicCorpus ? false : '$_publicCorpusVariable ausente',
    () {
      test('capa declarada não muda; heurística só em agregados', () async {
        final books = _epubsUnder(publicDir);
        var withCoverImage = 0;
        var withDeclared = 0;
        var declaredKept = 0;
        var same = 0;
        var different = 0;
        var nothing = 0;
        var unreadable = 0;
        final mismatches = <String>[];
        for (final file in books) {
          final bytes = await file.readAsBytes();
          final _Probe probe;
          final EpubInfo info;
          try {
            probe = await _probe(bytes);
            info = await EpubBook.readInfoFromBytes(bytes);
          } on Object {
            unreadable++;
            continue;
          }
          final item = probe.declaredCoverImage;
          if (item != null) {
            withCoverImage++;
            if (info.cover?.path == item.path &&
                info.cover?.confidence == EpubCoverConfidence.declared) {
              declaredKept++;
            } else {
              mismatches.add(file.uri.pathSegments.last);
            }
          }
          // Concordância: onde o livro declara capa (qualquer forma), o que a
          // heurística acharia sem a declaração.
          final declared = info.cover;
          if (declared == null ||
              declared.confidence != EpubCoverConfidence.declared) {
            continue;
          }
          withDeclared++;
          final heuristic = await probe
              .resolver(skipDeclared: true)
              .readCover();
          if (heuristic == null) {
            nothing++;
          } else if (heuristic.cover.path == declared.path) {
            same++;
          } else {
            different++;
          }
        }
        print(
          'corpus público: ${books.length} livros, $unreadable ilegíveis, '
          '$withCoverImage com cover-image de imagem; mantidas: '
          '$declaredKept/$withCoverImage',
        );
        print(
          'heurística (skipDeclared) em $withDeclared livros com capa '
          'declarada: mesma imagem $same, outra $different, nada $nothing',
        );
        expect(mismatches, isEmpty);
        expect(declaredKept, withCoverImage);
      });
    },
  );
}

/// OPF e zip de um livro, para montar o resolvedor como o `EpubBook` faz.
final class _Probe {
  _Probe(this.archive, this.opfPath, this.opf, this.declaredCoverImage);

  final ZipArchive archive;
  final String opfPath;
  final OpfDocument opf;

  /// Item `cover-image` de imagem, se o manifest tem.
  final ManifestItem? declaredCoverImage;

  CoverResolver resolver({required bool skipDeclared}) => CoverResolver(
    opf,
    opfPath: opfPath,
    entrySize: (p) =>
        (archive.entry(p) ?? archive.entryIgnoringCase(p))?.uncompressedSize,
    read: (p) async {
      final e = archive.entry(p) ?? archive.entryIgnoringCase(p);
      if (e == null) throw StateError('ausente: $p');
      return archive.read(e);
    },
    unreadable: (_) => false,
    sink: const NullDiagnosticSink(),
    skipDeclared: skipDeclared,
  );
}

Future<_Probe> _probe(List<int> bytes) async {
  final archive = await ZipArchive.open(
    MemoryByteSource(bytes is Uint8List ? bytes : Uint8List.fromList(bytes)),
  );
  const sink = NullDiagnosticSink();
  final container = archive.entry('META-INF/container.xml')!;
  final rootfile = parseContainerXml(
    decodeText(await archive.read(container)),
    sink,
  ).first;
  final entry = archive.entry(rootfile) ?? archive.entryIgnoringCase(rootfile)!;
  final opf = parseOpf(
    decodeText(await archive.read(entry)),
    opfPath: entry.name,
    sink: sink,
  );
  final declared = opf.manifest.values
      .where(
        (i) =>
            i.properties.contains('cover-image') &&
            i.mediaType.startsWith('image/'),
      )
      .firstOrNull;
  return _Probe(archive, entry.name, opf, declared);
}
