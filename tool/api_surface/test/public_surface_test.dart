// Superfície da API pública (SP6 §5, §8.2): analisa `lib/galley.dart` com o
// `analyzer` e confere que
//
// - todo `export` tem `show`;
// - os símbolos da API estão lá e nenhum tipo interno (paginador, conteúdo de
//   página, medidor, motor, ...) é exportado;
// - nenhum elemento exportado é anotado `@internal`/`@visibleForTesting`;
// - todo tipo que aparece numa assinatura pública (construtores, campos,
//   getters, métodos, parâmetros, supertipos) é exportado ou vem de `dart:`,
//   `package:flutter` (e o `package:listen`, que ele reexporta) ou
//   `package:meta`. Membros anotados `@internal` ou
//   `@visibleForTesting` não são API e ficam de fora da conferência.
//
// Resolve pelo `package_config.json` do pacote raiz (exige `flutter pub get`
// na raiz antes); roda só no job `flutter-fixo` do CI.
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Símbolos que a API pública tem de exportar (spec §8.2).
const _required = <String>{
  // Container (SP1)
  'EpubBook', 'EpubMetadata', 'EpubNavigation', 'NavPoint', 'EpubSpine',
  'SpineItem', 'ManifestItem', 'ZipLimits',
  // Metadados
  'EpubVersion', 'EpubTitle', 'EpubTitleType', 'EpubAlternateScript',
  'EpubContributor', 'EpubIdentifier', 'EpubIdentifierScheme', 'EpubDate',
  'EpubDatePrecision', 'EpubSeries', 'EpubRawSeries', 'EpubCollectionType',
  'EpubSeriesSource', 'EpubSubject', 'EpubMetaEntry', 'EpubMetaKind',
  // Capa
  'EpubCover', 'EpubCoverSource', 'EpubCoverConfidence', 'EpubCoverImage',
  // Leitura barata
  'EpubInfo',
  // Diagnósticos
  'Diagnostic', 'DiagnosticSeverity', 'DiagnosticSink',
  'CollectingDiagnosticSink', 'NullDiagnosticSink', 'DiagnosticCodes',
  // Erros
  'GalleyException', 'NotAnEpubException', 'CorruptArchiveException',
  'ArchiveLimitExceededException', 'MissingPackageDocumentException',
  'DrmProtectedException', 'ResourceNotFoundException',
  'BookClosedException', 'WorkerFailedException', 'InvalidPositionException',
  'BookFileUnavailableException',
  // Leitor
  'GalleyController', 'GalleyReader', 'GalleyLayout', 'ReaderState',
  'ReaderStatus', 'ReaderIdle', 'ReaderOpening', 'ReaderReady',
  'ReaderFailed', 'ReaderEvent', 'PageChanged', 'ReaderInteraction',
  'PositionSettled', 'BookEndReached',
  'PageChangeOrigin', 'InteractionKind', 'ReaderChapter', 'PageTransition',
  'PageTransitions', 'PageTurnDirection', 'EdgeTapZones',
  'GalleyImageDecoder', 'PageOverlay', 'PageGeometry',
  // Seleção, marcações, notas e links (7a)
  'ReaderSelection', 'Highlight', 'HighlightStyle', 'ReaderNote',
  'NoteDetection', 'HighlightTapped', 'NoteTapped', 'InternalLinkTapped',
  'ExternalLinkTapped', 'GalleyNoteView',
  // Ampliar (0.3.0)
  'ImageActivated', 'ReaderImage', 'ActivationTarget',
  'TableActivated', 'ReaderTable', 'GalleyTableView',
  // Toque longo em link (0.3.0)
  'LongPressTarget', 'LinkLongPressed', 'ReaderLink', 'ExternalLink',
  'InternalLink', 'NoteLink',
  // Busca e fala (7b)
  'SearchOptions', 'SearchProgress', 'SearchSummary', 'SpeechOptions',
  'SearchHit', 'Sentence', 'SentenceReader', 'GalleySearch',
  // Layout
  'ReadingMode', 'PageInsets', 'DocumentPosition',
  // Âncoras de texto
  'TextQuote', 'TextAnchor', 'AnchorStatus', 'AnchorResolution',
  // Estilo
  'ReaderPreferences', 'ReaderPreferenceField', 'Preference',
  'PreferencePolicy', 'ReaderTheme', 'ReaderTextAlign',
};

/// Tipos internos que não podem ser exportados.
const _forbidden = <String>{
  'BookPaginator',
  'PageContent',
  'PaintItem',
  'MeasuredParagraph',
  'TextMeasurer',
  'PageSnapshot',
  'PagePictureCache',
  'ChapterSource',
  'ChapterSourceFactory',
  'LayoutConfig',
  'ReaderEngine',
  'ReaderSession',
  'PageStore',
  'ChapterColors',
  'PageKey',
  'GalleyPage',
  'RenderGalleyPage',
  'GalleyPagedView',
  'GalleyScrollView',
  'LayoutScheduler',
  'layoutConfigOf',
  'debugGalleyController',
  'readerEngineOf',
  'readerPaginatorOf',
  'pageGeometryOf',
};

/// O que o `foundation.dart` reexporta do `package:listen`, onde estes tipos
/// moram desde o 3.50. Só eles: o resto do pacote não chega ao app.
const _listenExports = {
  'ChangeNotifier',
  'Listenable',
  'ValueListenable',
  'ValueNotifier',
};

/// Tipos de fora do pacote que podem aparecer na API.
bool _allowedExternal(Uri uri, String? name) =>
    uri.scheme == 'dart' ||
    (uri.scheme == 'package' &&
        switch (uri.pathSegments.first) {
          'flutter' || 'meta' => true,
          'listen' => _listenExports.contains(name),
          _ => false,
        });

bool _hidden(Element e) {
  final m = e.metadata;
  return m.hasInternal || m.hasVisibleForTesting;
}

void main() {
  late LibraryElement galley;
  late Map<String, Element> exported;

  setUpAll(() async {
    final root = p.normalize(
      p.absolute(p.join(Directory.current.path, '..', '..')),
    );
    final collection = AnalysisContextCollection(includedPaths: [root]);
    final path = p.join(root, 'lib', 'galley.dart');
    final context = collection.contextFor(path);
    final result = await context.currentSession.getLibraryByUri(
      Uri.file(path).toString(),
    );
    if (result is! LibraryElementResult) {
      fail('não resolveu lib/galley.dart ($result); rode `flutter pub get`');
    }
    galley = result.element;
    exported = {
      for (final e in galley.exportNamespace.definedNames2.values)
        if (e.name != null) e.name!: e,
    };
  });

  test('todo export tem show', () {
    final exports = galley.firstFragment.libraryExports;
    expect(exports, isNotEmpty);
    for (final e in exports) {
      final shows = e.combinators.whereType<ShowElementCombinator>();
      expect(
        shows.where((s) => s.shownNames.isNotEmpty),
        isNotEmpty,
        reason: 'export sem show: ${e.exportedLibrary?.uri}',
      );
      expect(
        e.combinators.whereType<HideElementCombinator>(),
        isEmpty,
        reason: 'export com hide: ${e.exportedLibrary?.uri}',
      );
    }
  });

  test('exporta os símbolos da API', () {
    expect(_required.difference(exported.keys.toSet()), isEmpty);
  });

  test('não exporta tipos internos', () {
    expect(_forbidden.intersection(exported.keys.toSet()), isEmpty);
  });

  test('nenhum elemento exportado é @internal nem @visibleForTesting', () {
    final bad = [
      for (final e in exported.values)
        if (_hidden(e)) e.name,
    ];
    expect(bad, isEmpty);
  });

  test('positionAt/rectsFor estáveis; PageOverlay/PageGeometry '
      'experimentais', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    for (final name in ['positionAt', 'rectsFor']) {
      final m = controller.methods.firstWhere((m) => m.name == name);
      expect(m.metadata.hasExperimental, isFalse, reason: name);
    }
    for (final name in ['PageOverlay', 'PageGeometry']) {
      expect(exported[name]!.metadata.hasExperimental, isTrue, reason: name);
    }
  });

  test('GalleyLayout.copyWith público e estável', () {
    final layout = exported['GalleyLayout']! as InterfaceElement;
    final m = layout.methods.firstWhere((m) => m.name == 'copyWith');
    expect(m.metadata.hasExperimental, isFalse);
  });

  test('marcações no controller (7a): highlights (get/set) e textBetween '
      'estáveis', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final getter = controller.getters.firstWhere((g) => g.name == 'highlights');
    final setter = controller.setters.firstWhere(
      (s) => s.name == 'highlights' || s.name == 'highlights=',
    );
    final text = controller.methods.firstWhere((m) => m.name == 'textBetween');
    for (final e in [getter, setter, text]) {
      expect(e.metadata.hasExperimental, isFalse, reason: e.name);
    }
  });

  test('seleção (7a): selection, select e clearSelection no controller e '
      'selectionColor/enableSelection no GalleyReader, estáveis', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final reader = exported['GalleyReader']! as InterfaceElement;
    final members = <Element>[
      controller.getters.firstWhere((g) => g.name == 'selection'),
      controller.methods.firstWhere((m) => m.name == 'select'),
      controller.methods.firstWhere((m) => m.name == 'clearSelection'),
      reader.fields.firstWhere((f) => f.name == 'selectionColor'),
      reader.fields.firstWhere((f) => f.name == 'enableSelection'),
    ];
    for (final e in members) {
      expect(e.metadata.hasExperimental, isFalse, reason: e.name);
    }
  });

  test('ZipLimits: maxContentDocumentSize (64 MiB) e maxDocumentNodes '
      '(4000000), int, nomeados e estáveis', () {
    final limits = exported['ZipLimits']! as InterfaceElement;
    final constructor = limits.constructors.single;
    for (final (name, value) in [
      ('maxContentDocumentSize', '64 * 1024 * 1024'),
      ('maxDocumentNodes', '4000000'),
    ]) {
      final f = limits.fields.firstWhere((f) => f.name == name);
      expect(f.type.getDisplayString(), 'int', reason: name);
      expect(f.isFinal, isTrue, reason: name);
      expect(f.metadata.hasExperimental, isFalse, reason: name);
      final p = constructor.formalParameters.firstWhere((p) => p.name == name);
      expect(p.isNamed, isTrue, reason: name);
      expect(p.defaultValueCode, value, reason: name);
    }
  });

  test('showTextPlaceholders no GalleyReader: bool, padrão true, estável', () {
    final reader = exported['GalleyReader']! as InterfaceElement;
    final f = reader.fields.firstWhere((f) => f.name == 'showTextPlaceholders');
    expect(f.type.getDisplayString(), 'bool');
    expect(f.metadata.hasExperimental, isFalse);
    final p = reader.constructors.first.formalParameters.firstWhere(
      (p) => p.name == 'showTextPlaceholders',
    );
    expect(p.isNamed, isTrue);
    expect(p.defaultValueCode, 'true');
  });

  test('atividade: reportInteraction(InteractionKind) → void, sem '
      '@experimental', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final m = controller.methods.firstWhere(
      (m) => m.name == 'reportInteraction',
    );
    expect(m.returnType.getDisplayString(), 'void');
    expect(m.formalParameters.map((p) => p.name), ['kind']);
    expect(m.formalParameters.single.isRequiredPositional, isTrue);
    expect(m.metadata.hasExperimental, isFalse);
  });

  test('fala (7b): sentencesFrom no controller; Sentence e SentenceReader '
      'sem construtor público', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final from = controller.methods.firstWhere(
      (m) => m.name == 'sentencesFrom',
    );
    expect(from.metadata.hasExperimental, isFalse);
    expect(from.returnType.getDisplayString(), 'Future<SentenceReader>');
    for (final name in ['Sentence', 'SentenceReader']) {
      final c = exported[name]! as InterfaceElement;
      expect(c.constructors.where((k) => k.isPublic), isEmpty, reason: name);
    }
    final reader = exported['SentenceReader']! as InterfaceElement;
    for (final name in ['next', 'dispose']) {
      expect(reader.methods.where((m) => m.name == name), hasLength(1));
    }
    // `debugScannedUnits` é só leitura: o app não escreve nele.
    expect(
      reader.getters.where((g) => g.name == 'debugScannedUnits'),
      hasLength(1),
    );
    expect(reader.setters.where((s) => s.isPublic), isEmpty);
    final sentence = exported['Sentence']! as InterfaceElement;
    expect(sentence.methods.where((m) => m.name == 'positionAt'), hasLength(1));
  });

  test('fala (7b): showSpoken e clearSpoken no controller', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final show = controller.methods.firstWhere((m) => m.name == 'showSpoken');
    expect(show.returnType.getDisplayString(), 'Future<void>');
    expect(
      [for (final p in show.formalParameters) p.name],
      ['start', 'end', 'follow'],
    );
    final follow = show.formalParameters.last;
    expect(follow.isNamed, isTrue);
    expect(follow.defaultValueCode, 'true');
    final clear = controller.methods.firstWhere((m) => m.name == 'clearSpoken');
    expect(clear.returnType.getDisplayString(), 'void');
    for (final e in [show, clear]) {
      expect(e.metadata.hasExperimental, isFalse, reason: e.name);
    }
  });

  test('busca (7b): search, showSearchHit e clearSearchHighlight no '
      'controller; GalleySearch sem construtor público', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final search = controller.methods.firstWhere((m) => m.name == 'search');
    expect(search.returnType.getDisplayString(), 'GalleySearch');
    final show = controller.methods.firstWhere(
      (m) => m.name == 'showSearchHit',
    );
    expect(show.returnType.getDisplayString(), 'Future<void>');
    final clear = controller.methods.firstWhere(
      (m) => m.name == 'clearSearchHighlight',
    );
    for (final e in [search, show, clear]) {
      expect(e.metadata.hasExperimental, isFalse, reason: e.name);
    }
    final s = exported['GalleySearch']! as InterfaceElement;
    expect(s.constructors.where((k) => k.isPublic), isEmpty);
    final getters = {for (final g in s.getters) g.name: g};
    expect(
      getters['results']!.returnType.getDisplayString(),
      'Stream<SearchHit>',
    );
    expect(
      getters['progress']!.returnType.getDisplayString(),
      'ValueListenable<SearchProgress>',
    );
    expect(
      getters['done']!.returnType.getDisplayString(),
      'Future<SearchSummary>',
    );
    expect(s.methods.where((m) => m.name == 'cancel'), hasLength(1));
  });

  test('âncoras (#18): anchorBetween e positionAfter no controller', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    final anchor = controller.methods.firstWhere(
      (m) => m.name == 'anchorBetween',
    );
    expect(anchor.returnType.getDisplayString(), 'Future<TextAnchor>');
    expect([for (final p in anchor.formalParameters) p.name], ['start', 'end']);
    final after = controller.methods.firstWhere(
      (m) => m.name == 'positionAfter',
    );
    expect(after.returnType.getDisplayString(), 'Future<DocumentPosition>');
    expect(
      [
        for (final p in after.formalParameters)
          '${p.type.getDisplayString()} ${p.name}',
      ],
      ['DocumentPosition start', 'int length'],
    );
    for (final e in [anchor, after]) {
      expect(e.metadata.hasExperimental, isFalse, reason: e.name);
      for (final p in e.formalParameters) {
        expect(p.isRequiredPositional, isTrue, reason: '${e.name} ${p.name}');
      }
    }
  });

  test('âncoras (#18): resolveAnchor e resolveAnchors no controller', () {
    final controller = exported['GalleyController']! as InterfaceElement;
    String signature(String name) {
      final m = controller.methods.firstWhere((m) => m.name == name);
      expect(m.metadata.hasExperimental, isFalse, reason: name);
      final params = [
        for (final p in m.formalParameters)
          '${p.isRequiredPositional ? '' : '?'}'
              '${p.type.getDisplayString()} ${p.name}',
      ];
      return '${m.returnType.getDisplayString()} $name(${params.join(', ')})';
    }

    expect(
      signature('resolveAnchor'),
      'Future<AnchorResolution> resolveAnchor(TextAnchor anchor)',
    );
    expect(
      signature('resolveAnchors'),
      'Stream<AnchorResolution> resolveAnchors(Iterable<TextAnchor> anchors)',
    );
  });

  test('âncoras (#18): conversões de interop são @experimental, o resto não', () {
    final anchor = exported['TextAnchor']! as InterfaceElement;
    expect(anchor.metadata.hasExperimental, isFalse);
    final to = anchor.methods.firstWhere((m) => m.name == 'toReadiumLocator');
    expect(to.metadata.hasExperimental, isTrue);
    expect(to.returnType.getDisplayString(), 'Map<String, Object?>');
    expect(
      [
        for (final p in to.formalParameters)
          '${p.isNamed ? 'named ' : ''}${p.type.getDisplayString()} ${p.name}',
      ],
      [
        'named String type',
        'named String? title',
        'named double? totalProgression',
      ],
    );
    final from = anchor.methods.firstWhere(
      (m) => m.name == 'fromReadiumLocator',
    );
    expect(from.isStatic, isTrue);
    expect(from.metadata.hasExperimental, isTrue);
    expect(from.returnType.getDisplayString(), 'TextAnchor');
    expect(
      [for (final p in from.formalParameters) '${p.type} ${p.name}'],
      ['Object? json'],
    );
    final toWeb = anchor.methods.firstWhere(
      (m) => m.name == 'toWebAnnotationTarget',
    );
    expect(toWeb.metadata.hasExperimental, isTrue);
    expect(toWeb.returnType.getDisplayString(), 'Map<String, Object?>');
    expect(
      [
        for (final p in toWeb.formalParameters)
          '${p.isNamed ? 'named ' : ''}${p.type.getDisplayString()} ${p.name}',
      ],
      ['named String source'],
    );
    final fromWeb = anchor.methods.firstWhere(
      (m) => m.name == 'fromWebAnnotationTarget',
    );
    expect(fromWeb.isStatic, isTrue);
    expect(fromWeb.metadata.hasExperimental, isTrue);
    expect(fromWeb.returnType.getDisplayString(), 'TextAnchor');
    expect(
      [for (final p in fromWeb.formalParameters) '${p.type} ${p.name}'],
      ['Object? json'],
    );
    for (final name in ['toJson', 'fromJson']) {
      final e = anchor.methods.firstWhere((m) => m.name == name);
      expect(e.metadata.hasExperimental, isFalse, reason: name);
    }
    for (final k in anchor.constructors.where((k) => k.isPublic)) {
      expect(k.metadata.hasExperimental, isFalse, reason: '${k.name}');
    }
  });

  test('ReaderTheme.searchHighlight e speechHighlight são int?', () {
    final theme = exported['ReaderTheme']! as InterfaceElement;
    for (final name in ['searchHighlight', 'speechHighlight']) {
      final f = theme.fields.firstWhere((f) => f.name == name);
      expect(f.type.getDisplayString(), 'int?', reason: name);
    }
  });

  test('nenhum tipo interno aparece numa assinatura pública', () {
    final exportedElements = exported.values.toSet();
    final problems = <String>[];

    bool known(Element? e) {
      if (e == null) return true;
      if (e is TypeParameterElement) return true;
      if (exportedElements.contains(e)) return true;
      final uri = e.library?.uri;
      return uri != null && _allowedExternal(uri, e.name);
    }

    void checkType(DartType? t, String where) {
      if (t == null) return;
      final alias = t.alias;
      if (alias != null && !known(alias.element)) {
        problems.add('$where: typedef ${alias.element.name} não exportado');
      }
      switch (t) {
        case InterfaceType():
          if (!known(t.element)) {
            problems.add('$where: ${t.element.name} não exportado');
          }
          for (final a in t.typeArguments) {
            checkType(a, where);
          }
        case FunctionType():
          checkType(t.returnType, where);
          for (final p in t.formalParameters) {
            checkType(p.type, where);
          }
          for (final tp in t.typeParameters) {
            checkType(tp.bound, where);
          }
        case RecordType():
          for (final f in [...t.positionalFields, ...t.namedFields]) {
            checkType(f.type, where);
          }
        case TypeParameterType():
          checkType(t.bound, where);
        default:
          break;
      }
    }

    void checkParams(List<FormalParameterElement> params, String where) {
      for (final prm in params) {
        checkType(prm.type, '$where(${prm.name})');
      }
    }

    void checkExecutable(ExecutableElement e, String where) {
      if (e.isPrivate || _hidden(e)) return;
      checkType(e.returnType, where);
      checkParams(e.formalParameters, where);
      for (final tp in e.typeParameters) {
        checkType(tp.bound, where);
      }
    }

    void checkInterface(InterfaceElement c) {
      final where = c.name ?? '?';
      for (final tp in c.typeParameters) {
        checkType(tp.bound, '$where<${tp.name}>');
      }
      checkType(c.supertype, '$where extends');
      for (final t in [...c.interfaces, ...c.mixins]) {
        checkType(t, '$where implements/with');
      }
      if (c is MixinElement) {
        for (final t in c.superclassConstraints) {
          checkType(t, '$where on');
        }
      }
      for (final m in c.constructors) {
        checkExecutable(m, '$where.${m.name}');
      }
      for (final m in c.methods) {
        checkExecutable(m, '$where.${m.name}');
      }
      for (final m in [...c.getters, ...c.setters]) {
        checkExecutable(m, '$where.${m.name}');
      }
      // Campos: os getters e setters acima cobrem os tipos deles.
    }

    for (final e in exported.values) {
      final where = e.name ?? '?';
      switch (e) {
        case InterfaceElement():
          checkInterface(e);
        case ExtensionElement():
          checkType(e.extendedType, '$where on');
          for (final m in [...e.methods, ...e.getters, ...e.setters]) {
            checkExecutable(m, '$where.${m.name}');
          }
        case TypeAliasElement():
          checkType(e.aliasedType, where);
        case ExecutableElement():
          checkExecutable(e, where);
        case TopLevelVariableElement():
          checkType(e.type, where);
        default:
          break;
      }
    }
    expect(problems, isEmpty);
  });
}
