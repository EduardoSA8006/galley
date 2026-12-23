// ignore_for_file: implementation_imports

import 'dart:io';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/container/data/parsers/container_xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/encryption_parser.dart';
import 'package:galley/src/features/container/data/parsers/nav_parser.dart';
import 'package:galley/src/features/container/data/parsers/ncx_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';

/// Etapas da abertura, na ordem; cada uma inclui as anteriores.
const List<String> probeSteps = ['none', 'zip', 'container', 'opf', 'toc'];

/// Abre um livro só até uma etapa, uma vez por processo, para o
/// `cold_open --steps` contar o custo a frio de cada uma:
///
/// `cold_probe --step none|zip|container|opf|toc <livro.epub>`
///
/// Imprime `checksum=<int>`. Só chama funções que já existem na `main`, então
/// compila igual nos dois lados de uma comparação.
Future<void> main(List<String> args) async {
  if (args.length != 3 ||
      args[0] != '--step' ||
      !probeSteps.contains(args[1])) {
    stderr.writeln('uso: cold_probe --step ${probeSteps.join('|')} <livro>');
    exitCode = 64;
    return;
  }
  stdout.writeln('checksum=${await probe(args[1], args[2])}');
  await stdout.flush();
  exit(0);
}

/// Refaz a abertura do livro em [path] até [step], inclusive.
///
/// - `none`: nada (o custo do processo);
/// - `zip`: abre o arquivo e lê o diretório central;
/// - `container`: lê o mimetype, o `encryption.xml` (se houver) e o
///   `container.xml`;
/// - `opf`: lê o pacote;
/// - `toc`: lê o nav ou, sem ele, o NCX. A queda do nav vazio para o NCX, que
///   a abertura faz, fica de fora.
///
/// O resultado depende do que cada etapa leu, para o compilador não descartar
/// o trabalho.
Future<int> probe(String step, String path) async {
  final last = probeSteps.indexOf(step);
  if (last < 1) return 0;
  const sink = NullDiagnosticSink();
  final zip = await ZipArchive.open(await FileByteSource.open(path));
  try {
    var checksum = zip.entries.length;
    if (last < 2) return checksum;

    Future<String?> text(String? name) async {
      final entry = name == null ? null : zip.entry(name);
      return entry == null ? null : decodeText(await zip.read(entry));
    }

    checksum += (await text('mimetype'))?.length ?? 0;
    final encryption = await text('META-INF/encryption.xml');
    if (encryption != null) {
      checksum += parseEncryptionXml(encryption, sink).length;
    }
    final container = await text('META-INF/container.xml');
    final opfPath = parseContainerXml(container!, sink).first;
    checksum += opfPath.length;
    if (last < 3) return checksum;

    final opf = parseOpf((await text(opfPath))!, opfPath: opfPath, sink: sink);
    checksum += opf.manifest.length + opf.spine.items.length;
    if (last < 4) return checksum;

    final nav = await text(opf.navItem?.path);
    final ncx = nav == null ? await text(opf.ncxItem?.path) : null;
    final toc = nav != null
        ? parseNavDocument(nav, navPath: opf.navItem!.path, sink: sink)
        : ncx != null
        ? parseNcx(ncx, ncxPath: opf.ncxItem!.path, sink: sink)
        : null;
    return checksum + (toc?.toc.length ?? 0);
  } finally {
    await zip.close();
  }
}
