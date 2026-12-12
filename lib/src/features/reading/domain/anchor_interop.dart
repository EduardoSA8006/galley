/// Conversão de `TextAnchor` de e para o Locator do Readium. Dart puro.
///
/// É um `part` de `text_anchor.dart` para ficar fora do arquivo da âncora
/// sem criar um import circular.
part of 'text_anchor.dart';

Map<String, Object?> _toReadiumLocator(
  TextAnchor anchor, {
  required String type,
  String? title,
  double? totalProgression,
}) {
  if (type.isEmpty) {
    throw ArgumentError.value(type, 'type', 'must not be empty');
  }
  final href = anchor.href;
  if (href == null) {
    throw StateError('a âncora não tem href; não há Locator sem ele');
  }
  if (totalProgression != null &&
      !(totalProgression.isFinite &&
          totalProgression >= 0 &&
          totalProgression <= 1)) {
    throw ArgumentError.value(
      totalProgression,
      'totalProgression',
      'must be in [0, 1]',
    );
  }
  final quote = anchor.quote;
  final locations = <String, Object?>{
    'progression': ?anchor.progression,
    'totalProgression': ?totalProgression,
  };
  return {
    'href': href,
    'type': type,
    'title': ?title,
    if (locations.isNotEmpty) 'locations': locations,
    'text': {
      if (quote.prefix.isNotEmpty) 'before': quote.prefix,
      'highlight': quote.exact,
      if (quote.suffix.isNotEmpty) 'after': quote.suffix,
    },
  };
}

TextAnchor _fromReadiumLocator(Object? json) {
  if (json is! Map) {
    throw const InvalidPositionException('Locator não é um objeto');
  }
  final rawHref = json['href'];
  if (rawHref is! String) {
    throw InvalidPositionException('campo "href" inválido: $rawHref');
  }
  final hash = rawHref.indexOf('#');
  final href = hash < 0 ? rawHref : rawHref.substring(0, hash);
  if (href.isEmpty) {
    throw InvalidPositionException('campo "href" vazio: "$rawHref"');
  }
  final text = json['text'];
  if (text is! Map) {
    throw const InvalidPositionException('campo "text" inválido');
  }
  String? str(String key) {
    final v = text[key];
    if (v != null && v is! String) {
      throw InvalidPositionException('campo "text.$key" inválido: $v');
    }
    return v as String?;
  }

  final highlight = str('highlight');
  if (highlight == null || highlight.isEmpty) {
    throw const InvalidPositionException('campo "text.highlight" ausente');
  }
  final before = str('before');
  final after = str('after');
  final locations = json['locations'];
  if (locations != null && locations is! Map) {
    throw InvalidPositionException('campo "locations" inválido: $locations');
  }
  final raw = (locations as Map?)?['progression'];
  if (raw != null && raw is! num) {
    throw InvalidPositionException('campo "progression" inválido: $raw');
  }
  try {
    return TextAnchor.fromQuote(
      TextQuote(highlight, prefix: before ?? '', suffix: after ?? ''),
      href: href,
      progression: (raw as num?)?.toDouble(),
    );
  } on ArgumentError catch (e) {
    throw InvalidPositionException('Locator inconsistente: ${e.message}');
  }
}
