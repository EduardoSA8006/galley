import 'package:xml/xml.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/xml/linear_html5_entities.dart';
import '../../domain/models/navigation.dart';
import '../../../../core/path/epub_path.dart';
import 'tolerant_xml_package.dart';

const String _opsNamespace = 'http://www.idpf.org/2007/ops';

/// Profundidade máxima de aninhamento aceita em navegação.
const int maxNavDepth = 64;

final RegExp _blank = RegExp(r'[ \t\r\n\f]+');

/// Colapsa espaços ASCII (preserva `&nbsp;`) e apara as pontas.
String collapseNavText(String s) => s.replaceAll(_blank, ' ').trim();

/// Converte um [href] em `(path, fragment)` ou `null` (externo/inválido).
ResolvedHref? resolveNavHref(String basePath, String? href) {
  if (href == null || href.trim().isEmpty) return null;
  return resolveHref(basePath, href.trim());
}

/// Lê o documento de navegação EPUB 3.
///
/// XML inválido é lido de novo pelo modo tolerante, com `document.recovered`
/// (warning) na linha do erro; se nem assim houver entrada no sumário,
/// `null` (+ `nav.invalid`), e quem chama cai no NCX.
EpubNavigation? parseNavDocument(
  String xhtml, {
  required String navPath,
  required DiagnosticSink sink,
}) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xhtml, entityMapping: linearHtml5Entities);
  } on XmlException catch (e) {
    return _recoverNav(xhtml, e, navPath, sink);
  }
  return _readNav(doc, navPath, sink);
}

/// [xhtml] malformado, pelo modo tolerante; `null` (+ `nav.invalid`) sem
/// sumário.
EpubNavigation? _recoverNav(
  String xhtml,
  XmlException e,
  String navPath,
  DiagnosticSink sink,
) {
  final recovered = parseTolerantXml(
    xhtml,
    leaves: htmlVoidElements,
    siblings: const {'li'},
  );
  if (recovered != null) {
    // Diagnósticos da leitura (nav.tooDeep) só valem se ela for aceita.
    final collected = CollectingDiagnosticSink();
    final nav = _readNav(recovered, navPath, collected);
    if (nav.toc.isNotEmpty) {
      sink.report(recoveredDiagnostic(e, navPath));
      collected.diagnostics.forEach(sink.report);
      return nav;
    }
  }
  sink.report(
    Diagnostic(
      severity: DiagnosticSeverity.warning,
      code: DiagnosticCodes.navInvalid,
      message: 'Malformed navigation document: ${e.message}',
      location: navPath,
    ),
  );
  return null;
}

EpubNavigation _readNav(XmlDocument doc, String navPath, DiagnosticSink sink) {
  var tooDeepReported = false;
  void reportTooDeep() {
    if (tooDeepReported) return;
    tooDeepReported = true;
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.navTooDeep,
        message:
            'Navigation nested deeper than $maxNavDepth levels; truncated.',
        location: navPath,
      ),
    );
  }

  // `hidden` em `ol`/`li` esconde a subárvore inteira, como no HTML; por isso
  // a marca desce pelos filhos. O `hidden` do próprio `nav` não conta (ver
  // `NavPoint.hidden`).
  List<NavPoint> readList(XmlElement ol, int depth, bool hiddenAbove) {
    if (depth > maxNavDepth) {
      reportTooDeep();
      return const [];
    }
    // O `ol` raiz vale como o próprio `nav`: esconder a lista inteira do
    // fluxo não marca as entradas.
    final hidden = hiddenAbove || (depth > 1 && _isHidden(ol));
    final points = <NavPoint>[];
    for (final li in ol.childElements) {
      if (li.name.local != 'li') continue;
      final point = _readItem(li, navPath, depth, hidden, readList);
      if (point != null) points.add(point);
    }
    return points;
  }

  List<NavPoint> readNav(XmlElement? nav) {
    if (nav == null) return const [];
    for (final ol in nav.descendantElements) {
      if (ol.name.local == 'ol') return readList(ol, 1, false);
    }
    return const [];
  }

  XmlElement? toc, pageList, landmarks;
  for (final nav in doc.descendantElements) {
    if (nav.name.local != 'nav') continue;
    final types = _types(nav);
    final role = nav.getAttribute('role');
    if (toc == null && (types.contains('toc') || role == 'doc-toc')) {
      toc = nav;
    } else if (pageList == null &&
        (types.contains('page-list') || role == 'doc-pagelist')) {
      pageList = nav;
    } else if (landmarks == null && types.contains('landmarks')) {
      landmarks = nav;
    }
  }

  return EpubNavigation(
    toc: readNav(toc),
    pageList: readNav(pageList),
    landmarks: readNav(landmarks),
  );
}

NavPoint? _readItem(
  XmlElement li,
  String navPath,
  int depth,
  bool hiddenAbove,
  List<NavPoint> Function(XmlElement ol, int depth, bool hiddenAbove) readList,
) {
  final hiddenItem = hiddenAbove || _isHidden(li);
  XmlElement? label;
  final children = <NavPoint>[];
  for (final c in li.childElements) {
    final n = c.name.local;
    if (label == null && (n == 'a' || n == 'span')) {
      label = c;
    } else if (n == 'ol') {
      children.addAll(readList(c, depth + 1, hiddenItem));
    }
  }

  var text = label == null ? '' : collapseNavText(label.innerText);
  if (text.isEmpty && label != null) {
    text = collapseNavText(label.getAttribute('title') ?? '');
  }

  String? path, fragment, type;
  if (label != null && label.name.local == 'a') {
    final resolved = resolveNavHref(navPath, label.getAttribute('href'));
    path = resolved?.path;
    fragment = resolved?.fragment;
    final types = _typeTokens(label);
    type = types.isEmpty ? null : types.first;
  }

  if (text.isEmpty && path == null && children.isEmpty) return null;
  return NavPoint(
    label: text,
    path: path,
    fragment: fragment,
    type: type,
    // `hidden` só no rótulo esconde a entrada, não o `ol` irmão dos filhos.
    hidden: hiddenItem || (label != null && _isHidden(label)),
    children: children,
  );
}

/// Atributo booleano do HTML: presente (com qualquer valor) é verdadeiro.
bool _isHidden(XmlElement e) =>
    e.attributes.any((a) => a.name.local == 'hidden' && a.name.prefix == null);

List<String> _typeTokens(XmlElement e) {
  for (final a in e.attributes) {
    if (a.name.local != 'type') continue;
    if (a.name.namespaceUri == _opsNamespace || a.name.prefix == 'epub') {
      return a.value.split(_blank).where((t) => t.isNotEmpty).toList();
    }
  }
  return const [];
}

Set<String> _types(XmlElement e) => _typeTokens(e).toSet();
