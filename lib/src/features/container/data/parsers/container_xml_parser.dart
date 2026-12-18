import 'package:xml/xml.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/xml/linear_html5_entities.dart';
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
  final List<String> paths;
  try {
    // Entidades HTML5, como o nav, a capa e os documentos: o `package:xml`
    // monta um parser por mapeamento (e por isolate), e um só mapeamento poupa
    // essa montagem na abertura a frio. Em XML válido, a saída é a mesma.
    paths = _rootfiles(
      XmlDocument.parse(xml, entityMapping: linearHtml5Entities),
    );
  } on XmlException catch (e) {
    final recovered = parseTolerantXml(xml, leaves: const {'rootfile'});
    final found = recovered == null ? const <String>[] : _rootfiles(recovered);
    if (found.isEmpty) {
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.error,
          code: DiagnosticCodes.containerXmlInvalid,
          message: 'container.xml malformado: ${e.message}',
          location: _containerPath,
        ),
      );
      return const [];
    }
    sink.report(recoveredDiagnostic(e, _containerPath));
    return _reportRenditions(found, sink);
  }
  return _reportRenditions(paths, sink);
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
        message: 'O container declara ${paths.length} rootfiles.',
        location: _containerPath,
      ),
    );
  }
  return paths;
}
