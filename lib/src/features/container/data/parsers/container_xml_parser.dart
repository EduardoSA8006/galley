import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../../../core/xml/xml_exception.dart';
import '../../../../core/xml/xml_parser.dart';
import 'tolerant_xml.dart';

const String _opfMediaType = 'application/oebps-package+xml';

/// Lê `META-INF/container.xml` e devolve o `full-path` de cada `rootfile` com
/// media-type de pacote OPF, na ordem do documento.
///
/// XML inválido é lido de novo pelo modo tolerante, com `document.recovered`
/// (warning) na linha do erro; se nem assim houver rootfile, gera
/// `container.xmlInvalid` e lista vazia. Mais de um rootfile gera
/// `container.multipleRenditions` (info).
List<String> parseContainerXml(String xml, DiagnosticSink sink) {
  final XmlDocument doc;
  try {
    doc = parseXml(xml);
  } on XmlException catch (e) {
    final recovered = parseTolerantXml(xml, leaves: const {'rootfile'});
    final found = recovered == null ? const <String>[] : _rootfiles(recovered);
    if (found.isEmpty) {
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.containerXmlInvalid,
          message: 'Malformed container.xml: ${e.message}',
          location: _containerPath,
        ),
      );
      return const [];
    }
    sink.report(recoveredDiagnostic(e, _containerPath));
    return _reportRenditions(found, sink);
  }
  return _reportRenditions(_rootfiles(doc), sink);
}

const String _containerPath = 'META-INF/container.xml';

/// O `full-path` de cada `rootfile` de pacote OPF de [doc], em ordem.
List<String> _rootfiles(XmlDocument doc) => [
  for (final e in doc.findAllElements('rootfile'))
    if (e.getAttribute('media-type') == _opfMediaType &&
        (e.getAttribute('full-path') ?? '').isNotEmpty)
      e.getAttribute('full-path')!,
];

/// Devolve [paths], com `container.multipleRenditions` se houver mais de um.
List<String> _reportRenditions(List<String> paths, DiagnosticSink sink) {
  if (paths.length > 1) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.containerMultipleRenditions,
        message: 'The container declares ${paths.length} rootfiles.',
        location: _containerPath,
      ),
    );
  }
  return paths;
}
