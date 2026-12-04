import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// Visão mínima do pacote OPF de um EPUB (só o que a edição de benchmark
/// precisa).
final class EpubPackage {
  EpubPackage._(this.opfPath, this.opfBytes, this.document, this.spine);

  /// Caminho do OPF dentro do zip.
  final String opfPath;
  final List<int> opfBytes;
  final XmlDocument document;
  final XmlElement spine;

  static EpubPackage open(Archive archive) {
    final container = archive.findFile('META-INF/container.xml');
    if (container == null) {
      throw const FormatException('EPUB sem META-INF/container.xml');
    }
    final containerDoc = XmlDocument.parse(
      utf8.decode(container.readBytes()!, allowMalformed: true),
    );
    final path = containerDoc
        .findAllElements('rootfile')
        .map((e) => e.getAttribute('full-path'))
        .whereType<String>()
        .firstOrNull;
    if (path == null) {
      throw const FormatException('container.xml sem rootfile');
    }
    final opf = archive.findFile(path);
    if (opf == null) throw FormatException('OPF ausente: $path');
    final bytes = opf.readBytes()!;
    final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    final spine = doc.findAllElements('spine').firstOrNull;
    if (spine == null) throw FormatException('OPF sem spine: $path');
    return EpubPackage._(path, bytes, doc, spine);
  }

  /// `idref` do primeiro `itemref` linear do spine, ou `null`.
  String? get firstLinearIdref {
    for (final ref in spine.findElements('itemref')) {
      if ((ref.getAttribute('linear') ?? 'yes').toLowerCase() == 'no') continue;
      return ref.getAttribute('idref');
    }
    return null;
  }

  /// Itens do manifesto: caminho no zip, tipo de mídia e `properties`.
  List<({String id, String path, String mediaType, Set<String> properties})>
  get manifestItems => [
    for (final item in document.findAllElements('item'))
      if (item.getAttribute('href') != null)
        (
          id: item.getAttribute('id') ?? '',
          path: resolveHref(opfPath, item.getAttribute('href')!),
          mediaType: item.getAttribute('media-type') ?? '',
          properties: (item.getAttribute('properties') ?? '')
              .split(RegExp(r'\s+'))
              .where((e) => e.isNotEmpty)
              .toSet(),
        ),
  ];

  /// Caminho no zip do item do manifesto [id], ou `null`.
  String? zipPathOf(String id) {
    for (final item in document.findAllElements('item')) {
      if (item.getAttribute('id') != id) continue;
      final href = item.getAttribute('href');
      if (href == null) return null;
      return resolveHref(opfPath, href);
    }
    return null;
  }
}

/// Caminho no zip de [href] (sem fragmento nem consulta) visto de dentro do
/// arquivo [fromPath].
String resolveHref(String fromPath, String href) {
  final clean = Uri.decodeFull(href.split('#').first.split('?').first);
  final dir = p.posix.dirname(fromPath);
  return p.posix.normalize(dir == '.' ? clean : p.posix.join(dir, clean));
}
