import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Família da Noto Serif de teste.
const String kSerif = 'Serif';

/// Família da Noto Sans Arabic de teste.
const String kArabic = 'ArabicF';

/// Família da Noto Sans CJK JP de teste.
const String kCjk = 'CJKF';

/// Lista de famílias dos testes com fontes reais: serifa com reserva
/// explícita para árabe e CJK (o fallback do sistema não é determinístico).
const List<String> kRealFamilies = [kSerif, kArabic, kCjk];

/// Arquivos (em `test/fixtures/fonts/`) de cada família.
const Map<String, String> kRealFontFiles = {
  kSerif: 'NotoSerif-Regular-subset.ttf',
  kArabic: 'NotoSansArabic-Regular-subset.ttf',
  kCjk: 'NotoSansCJKjp-Regular-subset.otf',
};

/// Bytes de um arquivo de `test/fixtures/fonts/`.
Uint8List fixtureFontBytes(String file) =>
    File('test/fixtures/fonts/$file').readAsBytesSync();

/// Registra as três fontes de teste no motor com o [FlutterFontLoader].
Future<void> loadRealFonts() async {
  final loader = FlutterFontLoader();
  for (final e in kRealFontFiles.entries) {
    if (!await loader.load(e.key, fixtureFontBytes(e.value))) {
      throw StateError('fonte de teste recusada: ${e.value}');
    }
  }
}

/// Estilo de corpo dos testes reais: [kRealFamilies], 18 px.
TextStyleSpec realStyle({
  List<String> families = kRealFamilies,
  double fontSize = 18,
  double? lineHeight,
  double wordSpacing = 0,
  double letterSpacing = 0,
  String? locale,
}) => TextStyleSpec(
  fontFamilies: families,
  fontSize: fontSize,
  lineHeight: lineHeight,
  wordSpacing: wordSpacing,
  letterSpacing: letterSpacing,
  locale: locale,
);

/// Parágrafo de um estilo só (padrão [realStyle]) sobre [text].
ParagraphSpec realParagraph(
  String text, {
  TextStyleSpec? style,
  List<PlaceholderSpec> placeholders = const [],
  TextDirectionSpec direction = TextDirectionSpec.ltr,
  TextAlignSpec align = TextAlignSpec.start,
}) {
  final s = style ?? realStyle();
  return ParagraphSpec(
    text: text,
    runs: [TextRunSpec(0, text.length, s)],
    placeholders: placeholders,
    direction: direction,
    align: align,
    baseStyle: s,
  );
}

/// [count] palavras pseudo-portuguesas determinísticas (gerador por
/// sílabas), separadas por espaço.
String pseudoWords(int count, {int seed = 7}) {
  const syllables = [
    'ra',
    'te',
    'mo',
    'ca',
    'li',
    'do',
    'su',
    'pe',
    'na',
    'vi',
    'ção',
    'tro',
    'men',
    'gra',
    'des',
    'lho',
    'ber',
    'tu',
    'fa',
    'quei',
  ];
  var state = seed;
  int next(int bound) {
    state = (state * 1103515245 + 12345) & 0x7FFFFFFF;
    return state % bound;
  }

  final out = StringBuffer();
  for (var w = 0; w < count; w++) {
    if (w > 0) out.write(' ');
    final n = 1 + next(4);
    for (var s = 0; s < n; s++) {
      out.write(syllables[next(syllables.length)]);
    }
    if (next(12) == 0) out.write(',');
  }
  return out.toString();
}
