// Guarda de dartdoc público (spec §7.6): o dartdoc de todo símbolo alcançável
// por `package:galley/galley.dart` fica em inglês e sem referências internas
// (SP, Task, spec, ruling, ...).
//
// A conferência é por área (D2, D7): cada fatia da tradução tem o seu arquivo
// de teste, que nasce com `skip:` e a fatia tira. A heurística (`docProblem`)
// é a mesma para todas; o teste do README da raiz (Task 14) leva uma cópia
// local do padrão de jargão (A5).
//
// A resolução de `lib/galley.dart` repete a do `public_surface_test.dart`
// (A6): pelo `package_config.json` do pacote raiz, que exige `flutter pub get`
// na raiz antes.
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

/// Caminho, relativo à raiz, da biblioteca pública; o comentário de
/// biblioteca dela pertence à área `core_style`.
const kLibraryFile = 'lib/galley.dart';

/// Áreas da tradução (D7), por prefixo de caminho relativo à raiz. Um arquivo
/// pertence à área do prefixo mais longo que casa (ver [areaOf]).
const Map<String, List<String>> kDocAreas = {
  'container': ['lib/src/features/container/'],
  'reader': ['lib/src/features/reader/'],
  'reading': [
    'lib/src/features/reading/',
    'lib/src/features/reader/presentation/note/',
    'lib/src/features/reader/presentation/search/',
    'lib/src/features/reader/presentation/speech/',
    'lib/src/features/reader/domain/search_hit.dart',
  ],
  'core_style': [
    'lib/src/core/',
    'lib/src/features/layout/',
    'lib/src/features/style/',
    'lib/src/features/reader/presentation/page/galley_page.dart',
    kLibraryFile,
  ],
};

/// Trechos aceitos mesmo casando a heurística de português; são retirados do
/// comentário só antes dessa conferência (as referências internas são
/// conferidas antes, sobre o texto inteiro). Cada entrada leva um comentário
/// com a justificativa.
const Set<String> kPortugueseAllowlist = {
  // Exemplo de busca que dobra acentos ("acao" acha "ação"): a palavra
  // portuguesa é o dado do exemplo.
  'ação',
};

/// Referências internas com caixa fixa (D3): bordas de palavra evitam "2D".
/// `SP\d` e `D\d+` sem caixa pegariam "sp3"/"d3" de outros contextos.
final _internalCased = RegExp(r'\bSP\d|\b7a/7b\b|\bD\d+\b');

/// Referências internas sem caixa ("Spec", "task 3"): bordas de palavra
/// evitam "specified".
final _internalAnyCase = RegExp(
  r'\bTask \d|\bspec\b|\bruling\b|PENDENCIAS|§\s?\d|fix round|readlivra'
  r'|subprojeto|\.superpowers|\bdocs/',
  caseSensitive: false,
);

/// Palavras portuguesas inteiras. O `\b` do RegExp do Dart só reconhece
/// letras ASCII (deixaria passar "é", "está", "você"), então a borda é por
/// lookaround Unicode (A15). Ficam de fora palavras que colidem com inglês:
/// `do`, `no`, `as`, `os` ("OS"), `em` (unidade CSS), `a` e `e`.
final _portugueseWords = RegExp(
  r'(?<!\p{L})(?:não|é|são|está|estão|também|então|você|uma|pelo|pela'
  r'|quando|cada|para|com|sem|que|ou'
  r'|um|uns|umas|de|da|das|dos|ao|aos|na|nas|nos|se|seu|sua|seus|suas|mais'
  r'|como|mas|pelos|pelas|ele|ela|isso|este|esta|esse|essa|nenhum|nenhuma'
  r'|vale|sobre|entre|depois|antes|sempre|nunca|ainda)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

/// Marcas portuguesas dentro de palavra: terminações e letras acentuadas que
/// o inglês técnico quase nunca usa (exceções vão para
/// [kPortugueseAllowlist]).
final _portugueseMarks = RegExp(
  'ção|ções|ões|[ãõáàâéêíóôúçÃÕÁÀÂÉÊÍÓÔÚÇ]',
  caseSensitive: false,
  unicode: true,
);

/// Blocos cercados (```), trechos entre crases (numa linha só: uma crase
/// solta não apaga o resto do comentário) e URLs: não contam (D3).
final _fenced = RegExp(r'```.*?```', dotAll: true);
final _inlineCode = RegExp('`[^`\n]*`');
final _url = RegExp(r'https?://\S+');

/// Devolve `null` se [comment] está limpo; senão, o motivo
/// (`internal reference: …` ou `portuguese: …`).
String? docProblem(String comment) {
  var text = comment
      .replaceAll(_fenced, ' ')
      .replaceAll(_inlineCode, ' ')
      .replaceAll(_url, ' ');
  final internal =
      _internalCased.firstMatch(text) ?? _internalAnyCase.firstMatch(text);
  if (internal != null) return 'internal reference: ${internal[0]}';
  for (final allowed in kPortugueseAllowlist) {
    text = text.replaceAll(allowed, ' ');
  }
  final word =
      _portugueseWords.firstMatch(text) ?? _portugueseMarks.firstMatch(text);
  if (word != null) return 'portuguese: ${word[0]}';
  return null;
}

/// Área de [file] (caminho relativo à raiz) pelo prefixo mais longo que casa;
/// `null` se nenhum casa.
String? areaOf(String file) {
  String? area;
  var length = -1;
  for (final MapEntry(key: name, value: prefixes) in kDocAreas.entries) {
    for (final prefix in prefixes) {
      if (file.startsWith(prefix) && prefix.length > length) {
        area = name;
        length = prefix.length;
      }
    }
  }
  return area;
}

class _Surface {
  _Surface(this.root, this.library, this.exported);

  final String root;
  final LibraryElement library;
  final Map<String, Element> exported;

  String fileOf(Element e) => p.posix.joinAll(
    p.split(
      p.relative(e.firstFragment.libraryFragment!.source.fullName, from: root),
    ),
  );
}

Future<_Surface>? _surface;

Future<_Surface> _resolve() => _surface ??= () async {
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
    throw StateError(
      'não resolveu lib/galley.dart ($result); rode `flutter pub get`',
    );
  }
  final library = result.element;
  return _Surface(root, library, {
    for (final e in library.exportNamespace.definedNames2.values)
      if (e.name != null) e.name!: e,
  });
}();

/// Nome exportado por `lib/galley.dart` → arquivo que o declara (caminho
/// relativo à raiz, com `/`).
Future<Map<String, String>> exportedSourceFiles() async {
  final s = await _resolve();
  return {
    for (final MapEntry(key: name, value: e) in s.exported.entries)
      name: s.fileOf(e),
  };
}

/// Membros públicos declarados em [e]: construtores, campos, getters,
/// setters, métodos e valores de enum (que são campos).
Iterable<Element> _members(Element e) sync* {
  if (e is InterfaceElement) yield* e.constructors;
  if (e is InstanceElement) {
    yield* e.fields;
    yield* e.getters;
    yield* e.setters;
    yield* e.methods;
  }
}

/// Problemas de dartdoc da [area], como `'<elemento> (<arquivo>): <motivo>'`:
/// cada elemento exportado da área, os membros públicos declarados nele e,
/// na `core_style`, o comentário de biblioteca de `lib/galley.dart`. Só entram
/// os que têm `documentationComment`.
Future<List<String>> publicDocProblems(String area) async {
  if (!kDocAreas.containsKey(area)) throw ArgumentError.value(area, 'area');
  final s = await _resolve();
  final problems = <String>{};

  void check(String name, String file, String? comment) {
    if (comment == null) return;
    final problem = docProblem(comment);
    if (problem != null) problems.add('$name ($file): $problem');
  }

  if (areaOf(kLibraryFile) == area) {
    // O fragmento da biblioteca não carrega o comentário; o elemento, sim.
    check('library', kLibraryFile, s.library.documentationComment);
  }
  final elements = s.exported.values.toList()
    ..sort((a, b) => a.name!.compareTo(b.name!));
  for (final e in elements) {
    final file = s.fileOf(e);
    if (areaOf(file) != area) continue;
    check(e.name!, file, e.documentationComment);
    for (final m in _members(e)) {
      if (!m.isPublic) continue;
      // Construtor: `Classe.new` ou `Classe.nomeado` (o `displayName` dele já
      // traz a classe); setter: o nome sem `=`.
      final member = m is ConstructorElement
          ? (m.name ?? 'new')
          : m.displayName;
      check('${e.name}.$member', file, m.documentationComment);
    }
  }
  return problems.toList();
}
