import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import 'style_fixture.dart' show checkedMatch, checkedStyle;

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

/// Ambiente de estilo dos testes de layout: página 448 × 624.
const StyleEnvironment kLayoutTestEnvironment = StyleEnvironment(
  pageWidth: 448,
  pageHeight: 624,
);

/// Capítulo de teste: o documento lido e o estilo calculado.
final class TestChapter {
  /// Cria o capítulo.
  TestChapter(this.document, this.styled);

  /// O documento (SP3).
  final ParsedDocument document;

  /// O estilo (SP4).
  final StyledDocument styled;

  /// Árvore de caixas do capítulo; diagnósticos em [sink].
  BoxTree boxes({DiagnosticSink sink = const NullDiagnosticSink()}) =>
      buildBoxTree(document, styled, sink: sink);
}

/// Capítulo com [body] dentro de `<body>` e a folha [css] num `<style>`,
/// com a folha padrão real, na página 448 × 624 e com as preferências
/// [prefs]. [path] é o caminho do documento; [mediaType] `text/html` usa o
/// modo tolerante do SP3. Falha o teste em erro interno do estilo.
TestChapter chapter(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  ReaderPreferences prefs = ReaderPreferences.none,
  String path = 'OEBPS/text/ch.xhtml',
  String mediaType = 'application/xhtml+xml',
}) => chapterSource(
  '<html xmlns="http://www.w3.org/1999/xhtml" '
  'xmlns:epub="http://www.idpf.org/2007/ops"><head>'
  '<style>$css</style></head><body>$body</body></html>',
  prefs: prefs,
  path: path,
  mediaType: mediaType,
);

/// Como [chapter], com o documento [source] inteiro.
TestChapter chapterSource(
  String source, {
  ReaderPreferences prefs = ReaderPreferences.none,
  String path = 'OEBPS/text/ch.xhtml',
  String mediaType = 'application/xhtml+xml',
}) {
  final document = parseDocumentBytes(
    Uint8List.fromList(utf8.encode(source)),
    path: path,
    mediaType: mediaType,
  );
  final context = BookStyleContext(resolve: (_) => null, bookKey: 'livro');
  final matched = checkedMatch(
    matchDocument(context, document, kLayoutTestEnvironment),
  );
  return TestChapter(document, checkedStyle(restyle(matched, prefs)));
}

/// Só o estilo de [chapter] (folha padrão real, página 448 × 624).
StyledDocument styledChapter(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  ReaderPreferences prefs = ReaderPreferences.none,
}) => chapter(body, css: css, prefs: prefs).styled;

/// Caixas de conteúdo em linha de [c], em ordem de documento (iterativo).
List<InlineContentBox> inlineBoxes(TestChapter c) {
  final out = <InlineContentBox>[];
  final stack = <LayoutBox>[c.boxes().root];
  while (stack.isNotEmpty) {
    final box = stack.removeLast();
    final kids = <LayoutBox>[];
    switch (box) {
      case InlineContentBox():
        out.add(box);
      case BlockBox(:final children):
        kids.addAll(children);
      case FloatBox(:final content):
        kids.add(content);
      case TableBox(:final rows):
        kids.addAll(rows);
      case TableRowBox(:final cells):
        kids.addAll(cells);
      case ImageBox():
        break;
    }
    stack.addAll(kids.reversed);
  }
  return out;
}

/// Parágrafo de layout do [index]-ésimo conteúdo em linha de [body].
InlineParagraph paragraphOf(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  ReaderPreferences prefs = ReaderPreferences.none,
  FontContext fonts = const FontContext(),
  String? bookLanguage,
  HyphenationContext? hyphenation,
  DiagnosticSink sink = const NullDiagnosticSink(),
  int index = 0,
  AtomicSize? atomicSize,
  double viewportWidth = 448,
  double containingWidth = kTestContentWidth,
}) {
  final c = chapter(body, css: css, prefs: prefs);
  return buildInlineParagraph(
    inlineBoxes(c)[index],
    c.styled,
    c.document.tree,
    containingWidth: containingWidth,
    viewportWidth: viewportWidth,
    viewportHeight: 624,
    fonts: fonts,
    measurer: FakeTextMeasurer(),
    bookLanguage: bookLanguage,
    hyphenation:
        hyphenation ?? HyphenationContext(HyphenationCatalog.forLanguage),
    sink: sink,
    atomicSize: atomicSize,
  );
}
