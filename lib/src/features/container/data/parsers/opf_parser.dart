import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/diagnostics/work_counter.dart';
import '../../../../core/errors/galley_exception.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../../../core/xml/xml_exception.dart';
import '../../../../core/xml/xml_parser.dart';
import '../../domain/models/epub_metadata.dart';
import '../../domain/models/manifest.dart';
import '../../domain/models/opf_document.dart';
import '../../domain/models/rendition.dart';
import '../../domain/models/spine.dart';
import '../../../../core/path/epub_path.dart';
import 'opf_metadata_parser.dart';
import 'opf_xml.dart';
import 'tolerant_xml.dart';

/// Interpreta o OPF em [xml], localizado em [opfPath] dentro do zip.
///
/// XML inválido é lido de novo pelo modo tolerante ([parseTolerantXml]),
/// com `document.recovered` (warning) na linha do erro; se nem assim houver
/// raiz `package` com `manifest` e `spine`, lança
/// [MissingPackageDocumentException]. Raiz diferente de `package` também
/// lança. Todo o resto é recuperável e vira [Diagnostic] em [sink].
OpfDocument parseOpf(
  String xml, {
  required String opfPath,
  required DiagnosticSink sink,
  WorkCounter? debugWork,
}) {
  XmlElement package;
  try {
    package = parseXml(xml).rootElement;
  } on XmlException catch (e) {
    package = _recoverPackage(xml, e, opfPath, sink);
  }
  if (!isOpfElement(package, 'package')) {
    throw MissingPackageDocumentException(
      'The OPF root is <${package.name.local}>, expected <package>.',
    );
  }

  final version = parseEpubVersion(package, sink);
  final metadataElement = package.childElements
      .where((e) => isOpfElement(e, 'metadata'))
      .firstOrNull;
  final metadata = parseOpfMetadata(
    // Lista comum, e não a `const` do construtor: com os dois tipos, o AOT
    // deixa de fixar a chamada, e toda leitura de XML custava +0,3%.
    metadataElement ?? XmlElement(XmlName('metadata'), attributes: []),
    version: version,
    uniqueIdentifierId: package.getAttribute('unique-identifier'),
    packageLanguage: xmlLang(package),
    opfPath: opfPath,
    sink: sink,
    debugWork: debugWork,
  );

  void warn(String code, String message) => sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: code,
      message: message,
      location: opfPath,
    ),
  );

  // Manifest.
  final manifest = <String, ManifestItem>{};
  final manifestElement = package.childElements
      .where((e) => isOpfElement(e, 'manifest'))
      .firstOrNull;
  for (final e in manifestElement?.childElements ?? const <XmlElement>[]) {
    if (!isOpfElement(e, 'item')) continue;
    final id = e.getAttribute('id')?.trim();
    final href = e.getAttribute('href');
    final mediaType = e.getAttribute('media-type')?.trim();
    if (id == null ||
        id.isEmpty ||
        href == null ||
        href.trim().isEmpty ||
        mediaType == null ||
        mediaType.isEmpty) {
      warn(
        DiagnosticCodes.opfManifestItemInvalid,
        'Manifest item without id, href or media-type; ignored.',
      );
      continue;
    }
    final resolved = resolveHref(opfPath, href.trim());
    if (resolved == null) {
      warn(
        DiagnosticCodes.opfManifestItemInvalid,
        'href "$href" of item "$id" cannot be resolved; ignored.',
      );
      continue;
    }
    if (manifest.containsKey(id)) {
      warn(
        DiagnosticCodes.opfDuplicateId,
        'Duplicate id "$id" in the manifest; the first one is used.',
      );
      continue;
    }
    manifest[id] = ManifestItem(
      id: id,
      path: resolved.path,
      mediaType: mediaType,
      properties: splitProperties(e.getAttribute('properties')),
      fallbackId: e.getAttribute('fallback')?.trim(),
    );
  }

  // Spine.
  final spineElement = package.childElements
      .where((e) => isOpfElement(e, 'spine'))
      .firstOrNull;
  final spineItems = <SpineItem>[];
  for (final e in spineElement?.childElements ?? const <XmlElement>[]) {
    if (!isOpfElement(e, 'itemref')) continue;
    final idref = e.getAttribute('idref')?.trim();
    final item = idref == null ? null : manifest[idref];
    if (item == null) {
      warn(
        DiagnosticCodes.opfSpineRefMissing,
        'itemref with idref "$idref" not found in the manifest; ignored.',
      );
      continue;
    }
    spineItems.add(
      SpineItem(
        item: item,
        linear: e.getAttribute('linear')?.trim().toLowerCase() != 'no',
        properties: splitProperties(e.getAttribute('properties')),
      ),
    );
  }
  if (spineItems.isEmpty) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.opfSpineEmpty,
        message: 'The spine has no readable item.',
        location: opfPath,
      ),
    );
  }
  final direction = switch (spineElement
      ?.getAttribute('page-progression-direction')
      ?.trim()) {
    'ltr' => PageProgressionDirection.ltr,
    'rtl' => PageProgressionDirection.rtl,
    _ => PageProgressionDirection.unspecified,
  };

  // Nav e NCX.
  final items = manifest.values;
  final navItem = items.where((i) => i.properties.contains('nav')).firstOrNull;
  final tocId = spineElement?.getAttribute('toc')?.trim();
  final ncxItem =
      (tocId == null ? null : manifest[tocId]) ??
      items.where((i) => i.mediaType == 'application/x-dtbncx+xml').firstOrNull;

  return OpfDocument(
    version: version,
    metadata: metadata,
    manifest: manifest,
    spine: EpubSpine(items: spineItems, direction: direction),
    rendition: _parseRendition(metadata, warn),
    guide: _parseGuide(package, opfPath),
    navItem: navItem,
    ncxItem: ncxItem,
  );
}

/// Raiz do OPF malformado [xml] lida pelo modo tolerante. Sem raiz
/// `package` com `manifest` e `spine`, lança
/// [MissingPackageDocumentException] com a falha [failure] do estrito.
XmlElement _recoverPackage(
  String xml,
  XmlException failure,
  String opfPath,
  DiagnosticSink sink,
) {
  final package = parseTolerantXml(xml, leaves: _opfLeaves)?.rootElement;
  bool has(String local) =>
      package!.childElements.any((e) => isOpfElement(e, local));
  if (package == null ||
      !isOpfElement(package, 'package') ||
      !has('manifest') ||
      !has('spine')) {
    throw MissingPackageDocumentException('The OPF is not valid XML: $failure');
  }
  sink.report(recoveredDiagnostic(failure, opfPath));
  return package;
}

/// Elementos do OPF sem filhos: um `<item …>` sem `/>` não engole os
/// irmãos seguintes.
const Set<String> _opfLeaves = {'item', 'itemref', 'reference', 'meta', 'link'};

/// Referências do `<guide>` com `type` e `href` resolvível; a capa é
/// decidida depois, pelo `CoverResolver`.
List<GuideReference> _parseGuide(XmlElement package, String opfPath) {
  final guide = package.childElements
      .where((e) => isOpfElement(e, 'guide'))
      .firstOrNull;
  return [
    for (final ref in guide?.childElements ?? const <XmlElement>[])
      if (isOpfElement(ref, 'reference'))
        ?_guideReference(
          ref.getAttribute('type'),
          ref.getAttribute('href'),
          opfPath,
        ),
  ];
}

GuideReference? _guideReference(String? type, String? href, String opfPath) {
  final t = type?.trim().toLowerCase();
  final h = href?.trim();
  if (t == null || t.isEmpty || h == null || h.isEmpty) return null;
  final resolved = resolveHref(opfPath, h);
  if (resolved == null || resolved.path.isEmpty) return null;
  return (type: t, path: resolved.path);
}

EpubRendition _parseRendition(
  EpubMetadata metadata,
  void Function(String code, String message) warn,
) {
  T pick<T>(String key, T fallback, Map<String, T> values) {
    final raw = metadata.metaValue(key)?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    final v = values[raw];
    if (v == null) {
      warn(
        DiagnosticCodes.opfRenditionValueInvalid,
        'Invalid value "$raw" for $key; using the default.',
      );
      return fallback;
    }
    return v;
  }

  return EpubRendition(
    layout: pick('rendition:layout', RenditionLayout.reflowable, {
      'reflowable': RenditionLayout.reflowable,
      'pre-paginated': RenditionLayout.prePaginated,
    }),
    orientation: pick('rendition:orientation', RenditionOrientation.auto, {
      'auto': RenditionOrientation.auto,
      'portrait': RenditionOrientation.portrait,
      'landscape': RenditionOrientation.landscape,
    }),
    spread: pick('rendition:spread', RenditionSpread.auto, {
      'auto': RenditionSpread.auto,
      'none': RenditionSpread.none,
      'landscape': RenditionSpread.landscape,
      'both': RenditionSpread.both,
      'portrait': RenditionSpread.both,
    }),
  );
}
