import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Largura da área de conteúdo da página padrão dos testes de layout
/// (448 × 624 com margens 24).
const double kTestContentWidth = 400;

/// Altura da área de conteúdo da página padrão dos testes de layout.
const double kTestContentHeight = 576;

/// Estilo de corpo dos testes: 16 px, `line-height: normal` — no medidor
/// falso, 8 px por caractere e linha de 19,2 px.
const TextStyleSpec kTestBodyStyle = TextStyleSpec(
  fontFamilies: ['serif'],
  fontSize: 16,
);

/// `n × 10` palavras `aaaa` separadas por espaço: exatamente `n` linhas de
/// 50 caracteres na largura [kTestContentWidth] com o corpo de 16 px.
String wordsForLines(int n) => List.filled(n * 10, 'aaaa').join(' ');

/// Parágrafo de um só estilo ([style], padrão [kTestBodyStyle]) sobre
/// [text].
ParagraphSpec plainParagraph(
  String text, {
  TextStyleSpec style = kTestBodyStyle,
  List<PlaceholderSpec> placeholders = const [],
  TextDirectionSpec direction = TextDirectionSpec.ltr,
  TextAlignSpec align = TextAlignSpec.start,
}) => ParagraphSpec(
  text: text,
  runs: [TextRunSpec(0, text.length, style)],
  placeholders: placeholders,
  direction: direction,
  align: align,
  baseStyle: style,
);
