import 'package:meta/meta.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../../../../core/diagnostics/diagnostic_codes.dart';
import '../../../../core/diagnostics/diagnostic_sink.dart';
import '../../../../core/path/epub_path.dart';
import '../../../../core/xml/xml_dom.dart';
import '../../../../core/xml/xml_exception.dart';
import '../../../../core/xml/xml_parser.dart';

const String _location = 'META-INF/encryption.xml';

/// Recurso do container cifrado ou ofuscado, conforme `encryption.xml`.
@immutable
final class EncryptedResource {
  /// Cria um recurso cifrado.
  const EncryptedResource({required this.path, required this.algorithm});

  /// Caminho do recurso na raiz do container (decodificado).
  final String path;

  /// URI do algoritmo de cifra/ofuscação.
  final String algorithm;

  @override
  bool operator ==(Object other) =>
      other is EncryptedResource &&
      other.path == path &&
      other.algorithm == algorithm;

  @override
  int get hashCode => Object.hash(path, algorithm);

  @override
  String toString() => 'EncryptedResource($path, $algorithm)';
}

/// Lê `META-INF/encryption.xml` e devolve os recursos cifrados na ordem do
/// documento.
///
/// Os elementos são casados pelo nome local, ignorando namespace. XML
/// inválido gera `encryption.invalid` e lista vazia; entradas sem `Algorithm`
/// ou `URI` são ignoradas com o mesmo diagnóstico (warning).
List<EncryptedResource> parseEncryptionXml(String xml, DiagnosticSink sink) {
  final XmlDocument doc;
  try {
    doc = parseXml(xml);
  } on XmlException catch (e) {
    _report(sink, 'Malformed encryption.xml: ${e.message}');
    return const [];
  }
  final methods = _firstInside(doc, 'EncryptionMethod');
  final references = _firstInside(doc, 'CipherReference');
  final result = <EncryptedResource>[];
  for (final data in doc.descendantElements.where(
    (e) => e.name.local == 'EncryptedData',
  )) {
    final algorithm = methods[data]?.getAttribute('Algorithm');
    final uri = references[data]?.getAttribute('URI');
    if (algorithm == null || algorithm.isEmpty || uri == null || uri.isEmpty) {
      _report(sink, 'EncryptedData without Algorithm or URI; ignored.');
      continue;
    }
    final resolved = resolveHref(_location, '/$uri');
    if (resolved == null || resolved.path.isEmpty) {
      _report(sink, 'Invalid CipherReference URI: $uri');
      continue;
    }
    result.add(EncryptedResource(path: resolved.path, algorithm: algorithm));
  }
  return List.unmodifiable(result);
}

/// Para cada elemento, o primeiro de nome local [local] dentro dele.
///
/// Linear também com `EncryptedData` aninhado: quem já tem o primeiro tem
/// todos os ancestrais resolvidos, e a subida para nele.
Map<XmlElement, XmlElement> _firstInside(XmlDocument doc, String local) {
  final first = <XmlElement, XmlElement>{};
  for (final e in doc.descendantElements) {
    if (e.name.local != local) continue;
    var outer = e.parentElement;
    while (outer != null && !first.containsKey(outer)) {
      first[outer] = e;
      outer = outer.parentElement;
    }
  }
  return first;
}

void _report(DiagnosticSink sink, String message) => sink.report(
  Diagnostic(
    severity: DiagnosticSeverity.warning,
    code: DiagnosticCodes.encryptionInvalid,
    message: message,
    location: _location,
  ),
);
