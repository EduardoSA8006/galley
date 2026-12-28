import '../../../../core/text/white_space.dart';
import '../models/epub_identifier.dart';

/// Leitura normalizada de um `dc:identifier`.
///
/// - `scheme`: esquema deduzido (prefixo do valor, depois `opf:scheme`, depois
///   código ONIX).
/// - `normalized`: valor sem prefixo e com trim; ISBN só com dígitos (ISBN-10
///   convertido em ISBN-13); UUID em minúsculas.
/// - `isValidIsbn`: o valor é um ISBN com dígito verificador correto.
/// - `labeledIsbn`: o identificador se declarou ISBN (prefixo, `opf:scheme` ou
///   ONIX), valendo ou não.
typedef IdentifierView = ({
  EpubIdentifierScheme scheme,
  String normalized,
  bool isValidIsbn,
  bool labeledIsbn,
});

final RegExp _uuidForm = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
// Código puro (`15`) ou depois de um prefixo cujo primeiro segmento cita ONIX
// (`onix:codelist5:15`, D5).
final RegExp _onixCode = RegExp(r'^(?:[^:]*onix[^:]*:(?:[^:]*:)*)?(\d{2})$');
final RegExp _isbnPrefix = RegExp(r'^(?:urn:)?isbn:', caseSensitive: false);

/// ISBN-13 normalizado (13 dígitos, prefixo 978/979) de [raw], ou `null`.
///
/// Aceita ISBN-10 (convertido) e ISBN-13, com hifens ou espaços e com prefixo
/// `urn:isbn:`/`isbn:`. Exige dígito verificador correto.
String? isbn13From(String raw) {
  final digits = _isbnDigits(raw);
  if (digits == null) return null;
  return _toIsbn13(digits);
}

/// Só os caracteres do ISBN (dígitos e `X` final), ou `null` se sobrar lixo.
///
/// O mesmo que tirar `[\s-]` e exigir `^(?:\d{13}|\d{9}[\dXx])$`, num laço
/// só: todo identificador sem rótulo passa por aqui a cada leitura.
String? _isbnDigits(String raw) {
  final s = raw.trim().replaceFirst(_isbnPrefix, '');
  final kept = <int>[];
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x2D || isRegExpSpace(c)) continue;
    final isDigit = c >= 0x30 && c <= 0x39;
    final isCheckX = kept.length == 9 && (c == 0x58 || c == 0x78);
    if (!isDigit && !isCheckX || kept.length == 13) return null;
    kept.add(isCheckX ? 0x58 : c);
  }
  final valid = kept.length == 10 || (kept.length == 13 && kept[9] != 0x58);
  return valid ? String.fromCharCodes(kept) : null;
}

String? _toIsbn13(String digits) {
  if (digits.length == 10) {
    var sum = 0;
    for (var i = 0; i < 10; i++) {
      final c = digits[i];
      final d = c == 'X' ? 10 : int.parse(c);
      if (c == 'X' && i != 9) return null;
      sum += d * (10 - i);
    }
    if (sum % 11 != 0) return null;
    final body = '978${digits.substring(0, 9)}';
    return '$body${_isbn13Check(body)}';
  }
  if (!digits.startsWith('978') && !digits.startsWith('979')) return null;
  final body = digits.substring(0, 12);
  return digits.endsWith('${_isbn13Check(body)}') ? digits : null;
}

int _isbn13Check(String body12) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(body12[i]) * (i.isEven ? 1 : 3);
  }
  return (10 - sum % 10) % 10;
}

/// Interpreta [value] (texto do `dc:identifier`) com o [rawScheme] (`opf:scheme`
/// ou código ONIX), se houver.
///
/// Ordem de decisão: prefixo do valor, `opf:scheme`, código ONIX. Um rótulo de
/// ISBN só vale com dígito verificador correto; senão `labeledIsbn` fica `true`,
/// `isValidIsbn` fica `false` e o esquema vem da forma do valor (UUID ou
/// `other`). Sem rótulo, 13 dígitos válidos com 978/979 contam como ISBN.
IdentifierView identifierView(String value, String? rawScheme) {
  final trimmed = value.trim();
  final lower = trimmed.toLowerCase();

  var scheme = EpubIdentifierScheme.other;
  var labeled = false;
  var body = trimmed;
  var known = true;

  if (lower.startsWith('urn:isbn:')) {
    scheme = EpubIdentifierScheme.isbn;
    labeled = true;
    body = trimmed.substring(9).trim();
  } else if (lower.startsWith('isbn:')) {
    scheme = EpubIdentifierScheme.isbn;
    labeled = true;
    body = trimmed.substring(5).trim();
  } else if (lower.startsWith('urn:uuid:')) {
    scheme = EpubIdentifierScheme.uuid;
    body = trimmed.substring(9).trim();
  } else if (lower.startsWith('doi:')) {
    scheme = EpubIdentifierScheme.doi;
    body = trimmed.substring(4).trim();
  } else if (lower.startsWith('http://') || lower.startsWith('https://')) {
    scheme = EpubIdentifierScheme.uri;
  } else {
    final fromLabel = _schemeFromLabel(rawScheme);
    if (fromLabel == null) {
      known = false;
    } else {
      scheme = fromLabel;
    }
    labeled = scheme == EpubIdentifierScheme.isbn;
  }

  if (scheme == EpubIdentifierScheme.isbn) {
    final isbn = isbn13From(body);
    if (isbn != null) {
      return (
        scheme: EpubIdentifierScheme.isbn,
        normalized: isbn,
        isValidIsbn: true,
        labeledIsbn: true,
      );
    }
    final deduced = _deduce(body);
    return (
      scheme: deduced.scheme,
      normalized: deduced.normalized,
      isValidIsbn: false,
      labeledIsbn: true,
    );
  }

  if (!known) {
    // Sem rótulo: 13 dígitos válidos viram ISBN; UUID pela forma; resto other.
    final digits = _isbnDigits(body);
    if (digits != null && digits.length == 13) {
      final isbn = _toIsbn13(digits);
      if (isbn != null) {
        return (
          scheme: EpubIdentifierScheme.isbn,
          normalized: isbn,
          isValidIsbn: true,
          labeledIsbn: false,
        );
      }
    }
    final deduced = _deduce(body);
    return (
      scheme: deduced.scheme,
      normalized: deduced.normalized,
      isValidIsbn: false,
      labeledIsbn: false,
    );
  }

  return (
    scheme: scheme,
    normalized: scheme == EpubIdentifierScheme.uuid ? body.toLowerCase() : body,
    isValidIsbn: false,
    // O prefixo do valor decide o esquema, mas um rótulo de ISBN ainda conta.
    labeledIsbn:
        labeled || _schemeFromLabel(rawScheme) == EpubIdentifierScheme.isbn,
  );
}

({EpubIdentifierScheme scheme, String normalized}) _deduce(String body) {
  final lower = body.toLowerCase();
  return _uuidForm.hasMatch(lower)
      ? (scheme: EpubIdentifierScheme.uuid, normalized: lower)
      : (scheme: EpubIdentifierScheme.other, normalized: body);
}

EpubIdentifierScheme? _schemeFromLabel(String? rawScheme) {
  final label = rawScheme?.trim().toLowerCase();
  if (label == null || label.isEmpty) return null;
  switch (label) {
    case 'isbn':
      return EpubIdentifierScheme.isbn;
    case 'uuid':
      return EpubIdentifierScheme.uuid;
    case 'uri':
    case 'url':
      return EpubIdentifierScheme.uri;
    case 'doi':
      return EpubIdentifierScheme.doi;
    case 'calibre':
      return EpubIdentifierScheme.calibre;
    case 'amazon':
    case 'mobi-asin':
    case 'asin':
      return EpubIdentifierScheme.amazon;
  }
  final code = _onixCode.firstMatch(label)?[1];
  return switch (code) {
    '02' || '15' => EpubIdentifierScheme.isbn,
    '06' => EpubIdentifierScheme.doi,
    _ => null,
  };
}
