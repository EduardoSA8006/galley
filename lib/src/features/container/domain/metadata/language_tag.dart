import 'package:meta/meta.dart';

import 'language_tables.dart';

// Idioma, extlang, script e região são lidos à mão, porque rodam em toda
// abertura de livro, e compilar um regex no primeiro uso custa mais que isso.
// Os regex abaixo só rodam em tags raras.
final RegExp _variantPattern = RegExp(r'^(?:[a-z0-9]{5,8}|[0-9][a-z0-9]{3})$');
final RegExp _singletonPattern = RegExp(r'^[0-9a-wy-z]$');
final RegExp _extensionSubtagPattern = RegExp(r'^[a-z0-9]{2,8}$');
final RegExp _privateSubtagPattern = RegExp(r'^[a-z0-9]{1,8}$');

/// Se [s] tem [length] letras de `a` a `z`.
bool _isLetters(String s, int length) {
  if (s.length != length) return false;
  for (var i = 0; i < length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x61 || c > 0x7A) return false;
  }
  return true;
}

/// Se [s] é uma região: duas letras ou três algarismos.
bool _isRegion(String s) {
  if (s.length != 3) return _isLetters(s, 2);
  for (var i = 0; i < 3; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x30 || c > 0x39) return false;
  }
  return true;
}

Set<String> _iso6391 = kIso639_1;
Map<String, String> _iso6392To1 = kIso639_2To1;

/// Troca as tabelas de idioma em teste; `null` volta às tabelas `const`.
@visibleForTesting
void debugSetLanguageTables({
  Set<String>? iso639_1,
  Map<String, String>? iso639_2To1,
}) {
  _iso6391 = iso639_1 ?? kIso639_1;
  _iso6392To1 = iso639_2To1 ?? kIso639_2To1;
}

/// Normaliza [raw] para uma tag BCP 47 (`pt_br` vira `pt-BR`, `eng` vira
/// `en`), ou devolve `null` quando a tag é inválida.
///
/// Segue a gramática `langtag` do RFC 5646 (idioma com extlang, script,
/// região, variantes, extensões e uso privado) e exige subtag primária
/// conhecida: duas letras em ISO 639-1 e três letras convertidas para duas
/// quando há equivalente. `und` e tags só de uso privado (`x-...`) são
/// inválidas.
String? normalizeLanguageTag(String raw) {
  final parts = raw.trim().replaceAll('_', '-').toLowerCase().split('-');
  var i = 0;

  final primary = parts[i++];
  if (!_isLetters(primary, 2) && !_isLetters(primary, 3)) return null;
  if (primary == 'und') return null;
  final String language;
  if (primary.length == 2) {
    if (!_iso6391.contains(primary)) return null;
    language = primary;
  } else {
    language = _iso6392To1[primary] ?? primary;
  }
  final out = <String>[language];

  var extlangs = 0;
  while (i < parts.length && extlangs < 3 && _isLetters(parts[i], 3)) {
    out.add(parts[i++]);
    extlangs++;
  }

  if (i < parts.length && _isLetters(parts[i], 4)) {
    final script = parts[i++];
    out.add(script[0].toUpperCase() + script.substring(1));
  }

  if (i < parts.length && _isRegion(parts[i])) {
    out.add(parts[i++].toUpperCase());
  }

  final variants = <String>{};
  while (i < parts.length && _variantPattern.hasMatch(parts[i])) {
    if (!variants.add(parts[i])) return null;
    out.add(parts[i++]);
  }

  final singletons = <String>{};
  while (i < parts.length &&
      parts[i] != 'x' &&
      _singletonPattern.hasMatch(parts[i])) {
    if (!singletons.add(parts[i])) return null;
    out.add(parts[i++]);
    var count = 0;
    while (i < parts.length && _extensionSubtagPattern.hasMatch(parts[i])) {
      out.add(parts[i++]);
      count++;
    }
    if (count == 0) return null;
  }

  if (i < parts.length && parts[i] == 'x') {
    out.add(parts[i++]);
    var count = 0;
    while (i < parts.length && _privateSubtagPattern.hasMatch(parts[i])) {
      out.add(parts[i++]);
      count++;
    }
    if (count == 0) return null;
  }

  return i == parts.length ? out.join('-') : null;
}

/// Lista de idiomas para a vista do livro: as tags válidas de
/// [rawLanguages], normalizadas e sem repetidos, em ordem.
///
/// Se nenhuma vale, usa [packageLanguage] (o `xml:lang` do `<package>`)
/// quando for válido; senão devolve lista vazia.
List<String> languagesView(List<String> rawLanguages, String? packageLanguage) {
  final seen = <String>{};
  for (final raw in rawLanguages) {
    final tag = normalizeLanguageTag(raw);
    if (tag != null) seen.add(tag);
  }
  if (seen.isNotEmpty) return seen.toList(growable: false);
  final fallback = packageLanguage == null
      ? null
      : normalizeLanguageTag(packageLanguage);
  return fallback == null ? const [] : [fallback];
}
