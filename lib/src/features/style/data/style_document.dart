import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../../core/diagnostics/diagnostic.dart';
import '../../../core/diagnostics/diagnostic_codes.dart';
import '../../../core/diagnostics/diagnostic_sink.dart';
import '../../../core/diagnostics/limited_diagnostic_sink.dart';
import '../../../core/errors/galley_exception.dart';
import '../../document/domain/names.dart';
import '../../document/domain/parsed_document.dart';
import '../domain/cascade.dart';
import '../domain/css_value.dart';
import '../domain/matched_document.dart';
import '../domain/reader_preferences.dart';
import '../domain/restyle.dart';
import '../domain/rule_index.dart';
import '../domain/selector_matcher.dart';
import '../domain/style_environment.dart';
import '../domain/styled_document.dart';
import '../domain/stylesheet.dart';
import 'book_style_context.dart';
import 'css_syntax.dart';
import 'css_tokenizer.dart';
import 'default_stylesheet.dart';
import 'property_parser.dart';

/// Quantos textos de `style=` distintos o último [matchDocument] leu.
@visibleForTesting
int styleAttributeParses = 0;

/// Casamentos completos (`SelectorMatcher.fullMatchAttempts`) do último
/// [matchDocument].
@visibleForTesting
int lastFullMatchAttempts = 0;

/// Casa as folhas do livro com o [document] no [environment] e monta a
/// cascata da editora (passos 1–3 da spec §8.1): o [MatchedDocument]
/// guardado, sobre o qual o SP4 calcula os estilos.
///
/// As folhas vêm de [context] (cache por livro) para o `<head>` do
/// documento; as condições `media` do `<link>`/`@import`, os `@media` das
/// regras e os do `@page` são avaliados aqui e registrados para
/// [MatchedDocument.isValidFor]. `style=` é lido uma vez por texto distinto,
/// relativo ao documento.
///
/// Os diagnósticos de `style=` vão para [sink] limitados por código no
/// documento ([LimitedDiagnosticSink]), com o resumo no fim; os das folhas
/// (inclusive `<style>`) já saem limitados por livro pelo [context]. A
/// folha padrão é [defaultStyleSheet], ou [userAgentSheet] nos testes.
///
/// [hiddenNodes] (elementos crescentes; em produção,
/// `linkPass(...).hiddenNotes`) saem do fluxo: vão para
/// [MatchedDocument.hiddenNodes], e o `restyle` lhes dá `display: none`.
///
/// Só [GalleyException] escapa: um defeito interno (exceção inesperada)
/// vira o casamento só com a folha padrão, com
/// [MatchedDocument.internalError] e `css.internalError` (ver
/// [guardMatch]); os [hiddenNodes] continuam valendo nele.
MatchedDocument matchDocument(
  BookStyleContext context,
  ParsedDocument document,
  StyleEnvironment environment, {
  DiagnosticSink? sink,
  Int32List? hiddenNodes,
  @visibleForTesting StyleSheet? userAgentSheet,
}) => guardMatch(
  document,
  () => _matchDocument(
    context,
    document,
    environment,
    sink: sink,
    hiddenNodes: hiddenNodes,
    userAgentSheet: userAgentSheet,
  ),
  environment: environment,
  sink: sink,
  hiddenNodes: hiddenNodes,
  userAgentSheet: userAgentSheet,
);

/// Estilo completo do [document]: [matchDocument] seguido de `restyle` com
/// [preferences] (spec §8.10). Os diagnósticos de ambos vão para [sink].
/// Para trocar só as preferências, guarde o [MatchedDocument] e chame
/// `restyle` direto.
StyledDocument styleDocument(
  BookStyleContext context,
  ParsedDocument document,
  StyleEnvironment environment,
  ReaderPreferences preferences, {
  DiagnosticSink? sink,
}) => restyle(
  matchDocument(context, document, environment, sink: sink),
  preferences,
  sink: sink,
);

/// O catch-all de [matchDocument]: roda [body] e transforma qualquer
/// exceção que não seja [GalleyException] no casamento de [document] só
/// com a folha padrão ([userAgentSheet] ou [defaultStyleSheet]) em
/// [environment], com [MatchedDocument.internalError] = tipo da exceção,
/// os [hiddenNodes] e `css.internalError` (error) em [sink]. Separado só
/// para os testes exercitarem esse caminho, que o casamento real não
/// alcança sem um bug.
@visibleForTesting
MatchedDocument guardMatch(
  ParsedDocument document,
  MatchedDocument Function() body, {
  required StyleEnvironment environment,
  DiagnosticSink? sink,
  Int32List? hiddenNodes,
  StyleSheet? userAgentSheet,
}) {
  try {
    return body();
  } on GalleyException {
    rethrow;
  } on Object catch (e) {
    final type = '${e.runtimeType}';
    (sink ?? const NullDiagnosticSink()).report(
      Diagnostic(
        severity: DiagnosticSeverity.error,
        code: DiagnosticCodes.cssInternalError,
        message:
            'erro inesperado no casamento de estilos ($type); '
            'usada só a folha padrão',
        location: document.path,
      ),
    );
    return userAgentMatch(
      path: document.path,
      documentLang: document.head.lang,
      userAgentSheet: userAgentSheet ?? defaultStyleSheet,
      tree: document.tree,
      environment: environment,
      internalError: type,
      hiddenNodes: hiddenNodes,
    );
  }
}

MatchedDocument _matchDocument(
  BookStyleContext context,
  ParsedDocument document,
  StyleEnvironment environment, {
  required DiagnosticSink? sink,
  required Int32List? hiddenNodes,
  required StyleSheet? userAgentSheet,
}) {
  final target = sink ?? const NullDiagnosticSink();
  final path = document.path;
  final tree = document.tree;
  // As folhas (inclusive `<style>`) já são limitadas por livro no contexto;
  // um segundo limite aqui descartaria o aviso do livro e somaria errado.
  final entries = context.sheetsFor(
    document.head,
    documentPath: path,
    sink: target,
  );
  // Limite por documento só para `style=`.
  final limited = LimitedDiagnosticSink(target);

  final media = MediaChecks(environment);
  final rules = <IndexedRule>[];
  final fontFaces = <FontFaceRule>[];
  final fontSheets = Set<StyleSheet>.identity();
  CssLengthSpec? top, right, bottom, left;
  var anyMargin = false;

  void addSheet(StyleSheet sheet, {required bool userAgent}) {
    for (final rule in sheet.rules) {
      if (media.all(rule.conditions)) {
        rules.add(IndexedRule(rule, userAgent: userAgent));
      }
    }
    for (final (margins, conditions) in sheet.pages) {
      if (!media.all(conditions)) continue;
      if (margins.top != null) top = margins.top;
      if (margins.right != null) right = margins.right;
      if (margins.bottom != null) bottom = margins.bottom;
      if (margins.left != null) left = margins.left;
      anyMargin = anyMargin || margins != const PageMargins();
    }
    if (fontSheets.add(sheet)) fontFaces.addAll(sheet.fontFaces);
  }

  final agentSheet = userAgentSheet ?? defaultStyleSheet;
  // Sem `@media`, as regras da folha padrão já estão num índice guardado,
  // que vira a base do índice do capítulo; as `@page` e `@font-face` dela
  // entram como em addSheet.
  final agentIndex = userAgentRuleIndex(agentSheet);
  if (agentIndex == null) {
    addSheet(agentSheet, userAgent: true);
  } else {
    for (final (margins, conditions) in agentSheet.pages) {
      if (!media.all(conditions)) continue;
      if (margins.top != null) top = margins.top;
      if (margins.right != null) right = margins.right;
      if (margins.bottom != null) bottom = margins.bottom;
      if (margins.left != null) left = margins.left;
      anyMargin = anyMargin || margins != const PageMargins();
    }
    if (fontSheets.add(agentSheet)) fontFaces.addAll(agentSheet.fontFaces);
  }
  for (final entry in entries) {
    if (media.all(entry.conditions)) addSheet(entry.sheet, userAgent: false);
  }

  final ruleIndex = RuleIndex(rules, base: agentIndex);
  final matcher = SelectorMatcher(tree, documentLang: document.head.lang);
  final styleName = tree.names.lookup(Namespaces.none, 'style');
  final inlineCache = <String, List<Declaration>>{};
  styleAttributeParses = 0;

  List<Declaration>? inlineStyle(int element) {
    if (styleName == null) return null;
    final text = tree.attributeById(element, styleName);
    if (text == null) return null;
    return inlineCache[text] ??= _parseStyleAttribute(text, path, limited);
  }

  final result = cascadeDocument(
    path: path,
    documentLang: document.head.lang,
    userAgentSheet: agentSheet,
    tree: tree,
    index: ruleIndex.bind(tree),
    rules: ruleIndex.rules,
    matcher: matcher,
    inlineStyle: inlineStyle,
    fontFaces: fontFaces,
    pageMargins: anyMargin
        ? PageMargins(top: top, right: right, bottom: bottom, left: left)
        : null,
    media: media,
    hiddenNodes: hiddenNodes,
  );
  // Só alimenta o contador de teste acima; não é usado no resultado.
  // ignore: invalid_use_of_visible_for_testing_member
  lastFullMatchAttempts = matcher.fullMatchAttempts;
  limited.flush();
  return result;
}

/// Lê o texto de um `style=` como lista de declarações (com `url()`
/// relativo ao documento em [path]).
List<Declaration> _parseStyleAttribute(
  String text,
  String path,
  DiagnosticSink sink,
) {
  styleAttributeParses++;
  final raw = parseCssDeclarations(text, location: path, sink: sink);
  final out = <Declaration>[];
  String? source;
  for (final d in raw) {
    switch (parseProperty(d.name, d.value, sheetPath: path)) {
      case ParsedLonghands(:final values):
        for (final (id, value) in values) {
          out.add(Declaration(id, value, important: d.important));
        }
      case UnsupportedProperty():
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.cssUnsupportedProperty,
            message: 'propriedade não suportada em style=: ${d.name}',
            location: path,
          ),
        );
      case InvalidValue():
        source ??= preprocessCss(text);
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.cssInvalidValue,
            message:
                'valor inválido em style= para ${d.name}: '
                '${source.substring(d.valueStart, d.valueEnd)}',
            location: path,
          ),
        );
      case IgnoredProperty():
        break;
    }
  }
  return List.unmodifiable(out);
}
