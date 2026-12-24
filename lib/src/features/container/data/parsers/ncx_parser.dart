import 'package:xml/xml.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/xml/linear_html5_entities.dart';
import '../../domain/models/navigation.dart';
import 'nav_parser.dart';
import 'tolerant_xml_package.dart';

/// Lê um NCX (EPUB 2).
///
/// XML inválido é lido de novo pelo modo tolerante, com `document.recovered`
/// (warning) na linha do erro; se nem assim houver entrada no sumário,
/// `null` (+ `ncx.invalid`).
EpubNavigation? parseNcx(
  String xml, {
  required String ncxPath,
  required DiagnosticSink sink,
}) {
  final XmlDocument doc;
  try {
    // Entidades HTML5, como o nav, a capa e os documentos: o `package:xml`
    // monta um parser por mapeamento (e por isolate), e um só mapeamento poupa
    // essa montagem na abertura a frio. Em XML válido, a saída é a mesma.
    doc = XmlDocument.parse(xml, entityMapping: linearHtml5Entities);
  } on XmlException catch (e) {
    return _recoverNcx(xml, e, ncxPath, sink);
  }
  return _readNcx(doc, ncxPath, sink);
}

/// [xml] malformado, pelo modo tolerante; `null` (+ `ncx.invalid`) sem
/// sumário.
EpubNavigation? _recoverNcx(
  String xml,
  XmlException e,
  String ncxPath,
  DiagnosticSink sink,
) {
  final recovered = parseTolerantXml(xml, leaves: const {'content', 'text'});
  if (recovered != null) {
    // Diagnósticos da leitura (nav.tooDeep) só valem se ela for aceita.
    final collected = CollectingDiagnosticSink();
    final nav = _readNcx(recovered, ncxPath, collected);
    if (nav.toc.isNotEmpty) {
      sink.report(recoveredDiagnostic(e, ncxPath));
      collected.diagnostics.forEach(sink.report);
      return nav;
    }
  }
  sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.ncxInvalid,
      message: 'Malformed NCX: ${e.message}',
      location: ncxPath,
    ),
  );
  return null;
}

EpubNavigation _readNcx(XmlDocument doc, String ncxPath, DiagnosticSink sink) {
  var tooDeepReported = false;

  NavPoint? readPoint(XmlElement e, int depth) {
    final children = <NavPoint>[];
    if (depth >= maxNavDepth) {
      if (!tooDeepReported) {
        tooDeepReported = true;
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: DiagnosticCodes.navTooDeep,
            message:
                'Navigation nested deeper than $maxNavDepth levels; truncated.',
            location: ncxPath,
          ),
        );
      }
    } else {
      children.addAll(_readLevel(e, 'navPoint', depth + 1, readPoint));
    }
    final label = _label(e);
    final resolved = resolveNavHref(
      ncxPath,
      _child(e, 'content')?.getAttribute('src'),
    );
    if (label.isEmpty && resolved == null && children.isEmpty) return null;
    return NavPoint(
      label: label,
      path: resolved?.path,
      fragment: resolved?.fragment,
      children: children,
    );
  }

  final root = doc.rootElement;
  final navMap = _child(root, 'navMap');
  final pageList = _child(root, 'pageList');
  return EpubNavigation(
    toc: navMap == null
        ? const []
        : _readLevel(navMap, 'navPoint', 1, readPoint),
    pageList: pageList == null
        ? const []
        : _readLevel(pageList, 'pageTarget', 1, readPoint),
  );
}

List<NavPoint> _readLevel(
  XmlElement parent,
  String name,
  int depth,
  NavPoint? Function(XmlElement e, int depth) read,
) {
  final entries = <(int?, NavPoint)>[];
  for (final e in parent.childElements) {
    if (e.name.local != name) continue;
    final p = read(e, depth);
    if (p == null) continue;
    entries.add((int.tryParse(e.getAttribute('playOrder') ?? ''), p));
  }
  if (entries.length > 1 && entries.every((e) => e.$1 != null)) {
    // sort estável: desempata pela ordem do documento.
    final indexed = [for (var i = 0; i < entries.length; i++) (i, entries[i])];
    indexed.sort((a, b) {
      final c = a.$2.$1!.compareTo(b.$2.$1!);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final i in indexed) i.$2.$2];
  }
  return [for (final e in entries) e.$2];
}

XmlElement? _child(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

String _label(XmlElement e) {
  final navLabel = _child(e, 'navLabel');
  final text = navLabel == null ? null : _child(navLabel, 'text');
  return text == null ? '' : collapseNavText(text.innerText);
}
